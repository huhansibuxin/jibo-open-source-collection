/*
 * JBDuoBarView.m — iPhone Duo 三合一聚合视图管理器（SpringBoard 侧）
 *
 * 见 JBDuoBarView.h 的职责说明。本文件含三个类/模块：
 *   JBDuoDrawView —— 1.0.44 起直接在 drawRect: 里用 CoreGraphics 自绘的视图
 *                    （竞品 DuoBar 同款方案，替代旧 UIImageView+imageWithCGImage）；
 *   JBDuoBarView  —— 单个状态栏容器上的聚合视图（定位 + 隐藏 + 重绘）；
 *   JBDuoManager  —— 单例，管理所有容器的 bar、全局偏好与一个 1s 刷新定时器。
 *
 * 1.0.44 真机反馈修复：
 *   - 图标变小：旧 UIImageView 用 imageWithCGImage（UIImage.scale=1.0，位图却按
 *     screenScale 生成），且 JBDuoDraw 内部又乘了一次 DuoScale（双重缩放），
 *     真机环只剩约一半大。改为 drawRect 自绘：bounds 即绘制 rect、尺寸完全由 frame
 *     决定，无 intrinsicContentSize / Auto Layout 干扰；scale 只在 frame 应用一次。
 *   - 飞行模式原生飞机残留：除递归隐藏 glyph 外，新增对
 *     STUIStatusBarIndicatorAirplaneModeItem 的 imageForUpdate:/
 *     systemImageNameForUpdate: 手动 swizzle（本工程不用 %hook），Duo 启用时
 *     权威返回 nil，系统重建/刷新飞行 glyph 也不会再显示。
 *
 * 规范：主 dylib 禁 CFString 字面量与 block；本文件所有 NSString/SEL 运行时构造，
 *       NSTimer 用 target-action，递归用普通 ObjC 方法，swizzle 用 C 函数 IMP。
 */
#import "JBDuoBarView.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdio.h>
#import <stdarg.h>
#import <time.h>
#import <string.h>
#import <math.h>

/* 运行时选择器（与 JBTweak.m 的 JBSel 同规范，本文件独立；类名/日志均用 C 串） */
static SEL JBDSel(const char *name) {
    return sel_registerName(name);
}

/* 与 JBTweak.m 同一日志文件，加 [duo] 前缀便于真机排查 */
static void JBDuoLog(const char *format, ...) __attribute__((format(printf,1,2)));
static void JBDuoLog(const char *format, ...) {
    FILE *file = fopen("/var/mobile/Library/Logs/JiboBatteryIcon.log", "a");
    if (!file) return;
    time_t now = time(NULL);
    struct tm stamp;
    localtime_r(&now, &stamp);
    fprintf(file, "%04d-%02d-%02d %02d:%02d:%02d [duo] ",
            stamp.tm_year + 1900, stamp.tm_mon + 1, stamp.tm_mday,
            stamp.tm_hour, stamp.tm_min, stamp.tm_sec);
    va_list args; va_start(args, format);
    vfprintf(file, format, args);
    va_end(args);
    fputc('\n', file);
    fclose(file);
}

/* 关联对象 key：container -> 对应 bar；glyph -> 被我们隐藏前的原始 hidden(NSNumber BOOL)。 */
static const char JBDuoBarKey = 0;
static const char JBDuoHiddenKey = 0;

/* 判定一个视图类是否为原生电池/WiFi/信号/蜂窝/飞行模式 glyph（C 字符串匹配，
 * 不产生 CFString 字面量）。DuoBar 同款类名策略，1.0.44 放宽飞行相关命名。 */
static BOOL JBDuoIsGlyphClass(Class cls) {
    if (!cls) return NO;
    const char *name = class_getName(cls);
    if (!name) return NO;
    return (strstr(name, "Battery") != NULL) ||
           (strstr(name, "Wifi") != NULL) ||
           (strstr(name, "WiFi") != NULL) ||
           (strstr(name, "Cellular") != NULL) ||
           (strstr(name, "Signal") != NULL) ||
           (strstr(name, "Airplane") != NULL) ||   /* AirplaneMode/AirplaneView 等 */
           (strstr(name, "Plane") != NULL) ||       /* 兜底：AirplanePlane 等 */
           (strstr(name, "Flight") != NULL) ||
           (strstr(name, "AirMode") != NULL);
}

/* ------------------------------------------------------------------ */
/* 1.0.44：drawRect 自绘视图（替代 UIImageView + CGImage）             */
/* ------------------------------------------------------------------ */
@interface JBDuoDrawView : UIView
@property (nonatomic, assign) JBDuoPrefs duoPrefs;
@property (nonatomic, assign) JBDuoState duoState;
- (void)duoRefresh;
@end

@implementation JBDuoDrawView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        /* Duo 圆图不接收触摸（单击展开功能已删除），避免拦截状态栏手势 */
        self.userInteractionEnabled = NO;
        /* 纯手动 frame 布局，禁止系统按 intrinsicContentSize / 自动布局改写尺寸 */
        self.autoresizingMask = UIViewAutoresizingNone;
        /* frame/bounds 变化时按新尺寸重绘（默认 ScaleToFill 会拉伸旧位图，导致改尺寸不刷新） */
        self.contentMode = UIViewContentModeRedraw;
        CGFloat sc = [UIScreen mainScreen].scale;
        if (sc > 0.0 && isfinite((double)sc)) self.contentScaleFactor = sc;
        _duoPrefs = JBDuoDefaultPrefs();
    }
    return self;
}

- (void)duoRefresh {
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    JBDuoPrefs p = _duoPrefs;
    p.expanded = 0;   /* 视图层不使用展开态（该字段仅命令行自检器使用） */
    JBDuoState s = _duoState;
    /* 必须用完整 self.bounds 而非 drawRect 的脏 rect 参数：部分刷新时脏 rect 可能只是
     * 子区域，JBDuoDraw 会按传入 rect 等比居中，传脏 rect 会导致圆环错位/缩小。
     * 系统已按 contentScaleFactor 建好位图上下文，bounds 即 point 坐标。 */
    CGRect bounds = self.bounds;
    JBDuoDraw(ctx, bounds, &s, &p);
}

@end

/* ------------------------------------------------------------------ */
/* 飞行模式 item 权威 hook（手动 swizzle，不用 %hook / 不用 block）      */
/* ------------------------------------------------------------------ */
static BOOL JBDuoAirplaneEnabled = NO;
static BOOL JBDuoAirplaneHookDone = NO;
static IMP JBDuoOrigAirplaneImage = NULL;
static IMP JBDuoOrigAirplaneName = NULL;

static id JBDuoAirplaneImageReplacement(id self, SEL _cmd, id update) {
    (void)_cmd; (void)update;
    /* Duo 启用时让系统拿不到飞行 glyph 图片，从数据源杜绝双飞机 */
    if (JBDuoAirplaneEnabled) return nil;
    if (JBDuoOrigAirplaneImage)
        return ((id (*)(id, SEL, id))JBDuoOrigAirplaneImage)(self, _cmd, update);
    return nil;
}

static id JBDuoAirplaneNameReplacement(id self, SEL _cmd, id update) {
    (void)_cmd; (void)update;
    if (JBDuoAirplaneEnabled) return nil;
    if (JBDuoOrigAirplaneName)
        return ((id (*)(id, SEL, id))JBDuoOrigAirplaneName)(self, _cmd, update);
    return nil;
}

/* 安全替换实例方法：若方法继承自父类，先在本类 add 覆盖，避免 method_setImplementation
 * 误改父类 Method（否则会波及所有 indicator 子类，如电池/WiFi item）。outOrig 存原 IMP，
 * 关闭 Duo 时 replacement 转发回原实现。 */
static void JBDuoHookMethod(Class cls, SEL sel, IMP replacement, IMP *outOrig) {
    if (!cls || !sel || !replacement) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    BOOL added = class_addMethod(cls, sel, replacement, method_getTypeEncoding(m));
    if (added) {
        /* 本类原本没有该方法（继承自父类）：m 仍指向父类 Method，其 IMP 即原始实现 */
        if (outOrig) *outOrig = method_getImplementation(m);
    } else {
        /* 本类已有实现：直接替换并取回原 IMP */
        if (outOrig) *outOrig = method_setImplementation(m, replacement);
    }
}

/* 兼容 iOS15/16/17 各版本飞行 indicator item 类名；类未加载时由 managerTick 重试。 */
static void JBDuoInstallAirplaneHook(void) {
    if (JBDuoAirplaneHookDone) return;
    static const char *names[] = {
        "STUIStatusBarIndicatorAirplaneModeItem",
        "STUIStatusBarIndicatorAirplaneItem",
        "_UIStatusBarIndicatorAirplaneItem",
        "UIStatusBarIndicatorAirplaneItem"
    };
    Class cls = Nil;
    for (unsigned i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        Class c = objc_getClass(names[i]);
        if (c) { cls = c; break; }
    }
    if (!cls) return; /* 状态栏类尚未加载，稍后重试 */

    JBDuoHookMethod(cls, sel_registerName("imageForUpdate:"),
                    (IMP)JBDuoAirplaneImageReplacement, &JBDuoOrigAirplaneImage);
    JBDuoHookMethod(cls, sel_registerName("systemImageNameForUpdate:"),
                    (IMP)JBDuoAirplaneNameReplacement, &JBDuoOrigAirplaneName);
    JBDuoAirplaneHookDone = YES;
    JBDuoLog("duo airplane hook installed cls=%s img=%d name=%d",
             class_getName(cls), JBDuoOrigAirplaneImage != NULL, JBDuoOrigAirplaneName != NULL);
}

/* ------------------------------------------------------------------ */
/* 单个状态栏容器上的 Duo 聚合视图                                      */
/* ------------------------------------------------------------------ */
@interface JBDuoBarView : NSObject {
@private
    /* 1.0.43#39 attach 诊断：最近一次 walk 命中的原生 glyph 数与类名摘要 */
    NSUInteger _glyphHitCount;
    char _glyphNames[640];
    size_t _glyphNamesLen;
    /* 1.0.44 尺寸诊断节流：上次记录的 diameter */
    CGFloat _lastLoggedDiameter;
}

@property (nonatomic, strong) JBDuoDrawView *drawView;
@property (nonatomic, weak) UIView *container;
@property (nonatomic, weak) UIView *anchor;
@property (nonatomic, assign) CGRect unionFrame;
@property (nonatomic, assign) JBDuoPrefs prefs;
@property (nonatomic, assign) JBDuoState lastDrawn;
@property (nonatomic, assign) BOOL enabled;

- (instancetype)initWithContainer:(UIView *)container;
- (void)installDrawView;
- (void)attach;
- (void)layoutImage;
- (void)refreshImage;
- (void)tick;
- (void)restoreGlyphs;
- (void)teardown;

@end

@implementation JBDuoBarView

- (instancetype)initWithContainer:(UIView *)container {
    if ((self = [super init])) {
        _container = container;
        _unionFrame = CGRectNull;
        _prefs = JBDuoDefaultPrefs();
        _lastLoggedDiameter = -1.0;
    }
    return self;
}

- (void)installDrawView {
    if (self.drawView) return;
    JBDuoDrawView *view = [[JBDuoDrawView alloc] initWithFrame:CGRectZero];
    view.layer.zPosition = 1000;
    self.drawView = view;
}

/* 从 anchor 沿 superview 链找最近的含 "StatusBar" 的容器（通常是
 * STUIStatusBarForegroundView / _UIStatusBar 等直接承载 glyph 的视图）。 */
- (UIView *)findStatusBarContainer:(UIView *)anchor {
    if (!anchor) return nil;
    /* 1.0.43#39 真机修复（15pm iOS17.1 ST 体系，现象：开 Duo 后原生信号/WiFi/电池
     * 不消失、与圆环重复，圆环偏右套在电池上）：anchor 本身常是
     * STUIStatusBarStaticBatteryView / STUIStatusBarBatteryView /
     * STUIStatusBarWifiSignalView / STUIStatusBarCellularSignalView 等 glyph，
     * 类名前缀就含 "STUIStatusBar"；旧实现“从 anchor 起第一个类名含 StatusBar
     * 即返回”会把 glyph 自身误当成状态栏容器，导致 drawView 被加进电池视图内部、
     * walk 只遍历电池子树（信号/WiFi 原生图标隐藏不到）、unionFrame 只剩电池框
     * （圆环中心偏到电池上）。改为：优先取沿 superview 链最近的、响应 currentData
     * 的状态栏根（STUIStatusBar，与 JBTweak.m JBDuoDataBarOf 同判据，其下承载全部
     * glyph）；找不到则取链上最顶层的 StatusBar 祖先（兼容旧 _UIStatusBar /
     * UIStatusBar 体系），而不是第一个命中的 glyph。 */
    UIView *dataBar = nil;
    UIView *topBar = nil;
    UIView *v = anchor;
    for (int i = 0; v && i < 24; i++, v = v.superview) {
        const char *name = class_getName(v.class);
        if (name && strstr(name, "StatusBar")) {
            topBar = v; /* 持续覆盖，保留最顶层（状态栏根/其外层容器） */
            if (!dataBar && [v respondsToSelector:JBDSel("currentData")]) {
                dataBar = v; /* 最近的 currentData 响应者，通常即 STUIStatusBar */
            }
        }
    }
    return dataBar ? dataBar : topBar;
}

/* 递归遍历 container 子树：收集所有 glyph 在 container 坐标系的联合 frame，
 * 并在 hide=YES 时用 UIView.hidden 隐藏（首次记录原始 hidden，供精确恢复）。 */
- (void)walkGlyphsIn:(UIView *)root container:(UIView *)container hide:(BOOL)hide {
    if (!root) return;
    for (UIView *sub in root.subviews) {
        if (JBDuoIsGlyphClass(sub.class)) {
            /* 1.0.43#39 诊断：累计命中数与类名摘要（attach 时打一条） */
            self->_glyphHitCount++;
            const char *cn = class_getName(sub.class);
            if (cn && self->_glyphNamesLen < sizeof(self->_glyphNames) - 1) {
                size_t cap = sizeof(self->_glyphNames);
                int n = snprintf(self->_glyphNames + self->_glyphNamesLen,
                                 cap - self->_glyphNamesLen,
                                 "%s%s", self->_glyphNamesLen ? "," : "", cn);
                if (n > 0) {
                    size_t add = (size_t)n;
                    size_t room = cap - 1 - self->_glyphNamesLen;
                    if (add > room) add = room;
                    self->_glyphNamesLen += add;
                    self->_glyphNames[self->_glyphNamesLen] = '\0';
                }
            }
            CGRect frame = [container convertRect:sub.bounds fromView:sub];
            if (CGRectIsNull(self.unionFrame)) self.unionFrame = frame;
            else self.unionFrame = CGRectUnion(self.unionFrame, frame);
            if (hide) {
                /* 只在第一次隐藏时记录系统原始 hidden（可能本来就是 YES，
                 * 如 WiFi 关闭时的 WiFi 视图）；每秒重复 walk 不覆盖，保证恢复值
                 * 始终是 Duo 介入前的真实状态。 */
                NSNumber *orig = objc_getAssociatedObject(sub, &JBDuoHiddenKey);
                if (!orig) {
                    objc_setAssociatedObject(sub, &JBDuoHiddenKey,
                        @(sub.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
                sub.hidden = YES;
            }
        }
        [self walkGlyphsIn:sub container:container hide:hide];
    }
}

- (void)restoreGlyphs {
    if (!self.container) return;
    [self restoreWalkIn:self.container];
    /* 恢复后请求状态栏重新布局，让系统按最新数据重配 glyph（保险，幂等）。 */
    [self.container setNeedsLayout];
    UIView *v = self.container;
    for (int i = 0; v && i < 12; i++, v = v.superview) {
        if ([v respondsToSelector:JBDSel("currentData")]) {
            [v setNeedsLayout];
            break;
        }
    }
}

- (void)restoreWalkIn:(UIView *)root {
    if (!root) return;
    for (UIView *sub in root.subviews) {
        NSNumber *orig = objc_getAssociatedObject(sub, &JBDuoHiddenKey);
        if (orig) {
            /* 精确还原到 Duo 介入前的 hidden，而不是 sub.hidden（Duo 运行期间
             * 系统可能已改写它），也不是无条件 NO（会把系统本就隐藏的 glyph 显示出来）。 */
            sub.hidden = orig.boolValue;
            /* 同时清掉旧版（1.0.43#34 及以前）layer.hidden 方案可能残留的图层隐藏，
             * 避免覆盖安装后未 respring 的极端情况下恢复仍空白。 */
            sub.layer.hidden = NO;
            objc_setAssociatedObject(sub, &JBDuoHiddenKey, nil,
                                    OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [self restoreWalkIn:sub];
    }
}

- (void)setEnabled:(BOOL)on {
    if (_enabled == on) {
        /* 状态相同也要保证关闭路径幂等清理（manager 每次 reload 都会同步） */
        if (!on) [self teardown];
        return;
    }
    _enabled = on;
    JBDuoAirplaneEnabled = on;
    if (on) {
        JBDuoInstallAirplaneHook();
        self.drawView.hidden = NO;
        [self attach];
    } else {
        [self teardown];
    }
}

/* 关闭 / 总开关关闭：恢复全部原生 glyph、移除聚合视图、清空定位。 */
- (void)teardown {
    [self restoreGlyphs];
    if (self.drawView) {
        [self.drawView removeFromSuperview];
        self.drawView.hidden = YES;
    }
    self.unionFrame = CGRectNull;
}

- (void)attach {
    if (!self.enabled || !self.container) return;
    [self installDrawView];
    if (self.drawView.superview != self.container) {
        [self.drawView removeFromSuperview];
        [self.container addSubview:self.drawView];
    }
    [self.container bringSubviewToFront:self.drawView];
    self.unionFrame = CGRectNull;
    self->_glyphHitCount = 0;
    self->_glyphNames[0] = '\0';
    self->_glyphNamesLen = 0;
    [self walkGlyphsIn:self.container container:self.container hide:YES];
    /* 1.0.43#39 诊断：确认容器已升到状态栏根、walk 命中并隐藏了哪些原生 glyph。
     * 仅 attach（首次/重挂载）打一条；tick 周期 walk 不打，避免每秒刷屏。 */
    char frameBuf[96];
    if (CGRectIsNull(self.unionFrame)) {
        snprintf(frameBuf, sizeof(frameBuf), "null");
    } else {
        snprintf(frameBuf, sizeof(frameBuf), "(%.1f,%.1f,%.1f,%.1f)",
                 self.unionFrame.origin.x, self.unionFrame.origin.y,
                 self.unionFrame.size.width, self.unionFrame.size.height);
    }
    JBDuoLog("duo attach anchor=%s container=%s win=%d glyphs=%lu names=[%s] frame=%s",
             self.anchor ? class_getName(self.anchor.class) : "(nil)",
             class_getName(self.container.class),
             self.container.window ? 1 : 0,
             (unsigned long)self->_glyphHitCount,
             self->_glyphNames,
             frameBuf);
    [self layoutImage];
    [self refreshImage];
}

- (void)layoutImage {
    UIView *container = self.container;
    if (!container || !self.drawView) return;

    /* 1.0.44 尺寸：以原生电池 glyph 高度为锚（竞品 DuoBar 验证），取不到用 13.5pt。
     * 设计基准 44pt（环外径约 37pt，与设置页预览 / GHA 44pt@3x 自检一致）；
     * 仅当电池 glyph 明显更高（大屏 / 辅助功能放大）时按 2.9 倍锚定放大，封顶 48。 */
    CGFloat anchorH = 0.0;
    if (self.anchor) anchorH = self.anchor.bounds.size.height;
    if (!(anchorH > 4.0) || !isfinite((double)anchorH)) {
        if (!CGRectIsNull(self.unionFrame) && self.unionFrame.size.height > 4.0)
            anchorH = self.unionFrame.size.height;
    }
    if (!(anchorH > 4.0) || !isfinite((double)anchorH)) anchorH = 13.5;

    CGFloat base = 44.0;
    CGFloat anchored = anchorH * 2.9;
    if (anchored > base) base = anchored;
    if (base < 30.0) base = 30.0;
    if (base > 48.0) base = 48.0;

    /* scale 只在这里乘一次（绘制层不再乘），并做脏数据 clamp */
    CGFloat diameter = base * (CGFloat)self.prefs.scale;
    if (!(diameter > 0.0) || !isfinite((double)diameter)) diameter = 44.0;
    if (diameter < 20.0) diameter = 20.0;
    if (diameter > 64.0) diameter = 64.0;

    CGRect cluster = self.unionFrame;
    if (CGRectIsNull(cluster) || cluster.size.width <= 0.0 || cluster.size.height <= 0.0) {
        if (self.anchor) cluster = [container convertRect:self.anchor.bounds fromView:self.anchor];
        else return;
    }
    /* 整体偏移 offX/offY 作用于 drawView 屏幕位置（绘制层内部不再重复偏移） */
    CGFloat centerX = CGRectGetMidX(cluster) + (CGFloat)self.prefs.offX;
    CGFloat centerY = CGRectGetMidY(cluster) + (CGFloat)self.prefs.offY;
    CGRect frame = CGRectMake(round(centerX - diameter / 2.0),
                              round(centerY - diameter / 2.0),
                              round(diameter), round(diameter));
    self.drawView.frame = frame;
    self.drawView.hidden = NO;

    /* 诊断：尺寸/帧/锚点/scale，真机若仍偏小可凭日志一锤定音（节流：变化>0.5 或 5s） */
    static time_t sLastLayoutLog = 0;
    time_t nowT = time(NULL);
    if (fabs((double)diameter - (double)self->_lastLoggedDiameter) > 0.5 ||
        nowT - sLastLayoutLog >= 5) {
        sLastLayoutLog = nowT;
        self->_lastLoggedDiameter = diameter;
        JBDuoLog("duo layout frame=(%.1f,%.1f,%.1f,%.1f) bounds=(%.1f,%.1f) anchorH=%.1f base=%.1f scale=%.2f cluster=(%.1f,%.1f,%.1f,%.1f)",
                 frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
                 self.drawView.bounds.size.width, self.drawView.bounds.size.height,
                 anchorH, base, self.prefs.scale,
                 cluster.origin.x, cluster.origin.y, cluster.size.width, cluster.size.height);
    }
}

- (void)refreshImage {
    if (!self.drawView) return;
    JBDuoState state = JBDuoStateGet();
    self.lastDrawn = state;
    JBDuoPrefs prefs = self.prefs;
    prefs.expanded = 0;   /* 视图层不使用展开态（该字段仅命令行自检器使用） */
    self.drawView.duoPrefs = prefs;
    self.drawView.duoState = state;
    [self.drawView duoRefresh];
}

- (void)tick {
    if (!self.enabled) return;

    /* 自愈：容器重建 / drawView 被系统移除时重新挂载 */
    if (self.anchor.window &&
        (!self.drawView.superview || self.container.window == nil)) {
        [self attach];
        return;
    }
    /* 周期跟随：隐藏容器重建后新出现的原生 glyph、重算 cluster 定位
     * （旋转 / 控制中心 / App 切换导致的布局变化）。状态栏子树很小，每秒一次。 */
    if (self.container) {
        self.unionFrame = CGRectNull;
        self->_glyphHitCount = 0;
        self->_glyphNamesLen = 0;
        self->_glyphNames[0] = '\0';
        [self walkGlyphsIn:self.container container:self.container hide:YES];
        [self layoutImage];
        [self.container bringSubviewToFront:self.drawView];
    }
    /* 仅在状态快照变化时重绘，省电（ObjC property 不能直接取地址，先拷到局部） */
    JBDuoState current = JBDuoStateGet();
    JBDuoState lastDrawn = self.lastDrawn;
    if (memcmp(&current, &lastDrawn, sizeof(current)) != 0) {
        [self refreshImage];
    }
}

@end

/* ------------------------------------------------------------------ */
/* 全局管理器：单例 + 多容器 bar 表 + 一个 1s 定时器                    */
/* ------------------------------------------------------------------ */
@interface JBDuoManager ()

@property (nonatomic, strong) NSHashTable<JBDuoBarView *> *bars;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) JBDuoPrefs prefs;

@end

@implementation JBDuoManager

+ (instancetype)shared {
    /* 所有调用均在主线程（JBApply / JBReload / 定时器），静态初始化即可，
     * 避免 dispatch_once 的 block 字面量。 */
    static JBDuoManager *sharedManager = nil;
    if (!sharedManager) sharedManager = [[JBDuoManager alloc] init];
    return sharedManager;
}

- (instancetype)init {
    if ((self = [super init])) {
        _bars = [NSHashTable weakObjectsHashTable];
        _prefs = JBDuoDefaultPrefs();
    }
    return self;
}

- (UIView *)findStatusBarContainer:(UIView *)anchor {
    if (!anchor) return nil;
    /* 1.0.43#39 真机修复（15pm iOS17.1 ST 体系，现象：开 Duo 后原生信号/WiFi/电池
     * 不消失、与圆环重复，圆环偏右套在电池上）：anchor 本身常是
     * STUIStatusBarStaticBatteryView / STUIStatusBarBatteryView /
     * STUIStatusBarWifiSignalView / STUIStatusBarCellularSignalView 等 glyph，
     * 类名前缀就含 "STUIStatusBar"；旧实现“从 anchor 起第一个类名含 StatusBar
     * 即返回”会把 glyph 自身误当成状态栏容器，导致 drawView 被加进电池视图内部、
     * walk 只遍历电池子树（信号/WiFi 原生图标隐藏不到）、unionFrame 只剩电池框
     * （圆环中心偏到电池上）。改为：优先取沿 superview 链最近的、响应 currentData
     * 的状态栏根（STUIStatusBar，与 JBTweak.m JBDuoDataBarOf 同判据，其下承载全部
     * glyph）；找不到则取链上最顶层的 StatusBar 祖先（兼容旧 _UIStatusBar /
     * UIStatusBar 体系），而不是第一个命中的 glyph。 */
    UIView *dataBar = nil;
    UIView *topBar = nil;
    UIView *v = anchor;
    for (int i = 0; v && i < 24; i++, v = v.superview) {
        const char *name = class_getName(v.class);
        if (name && strstr(name, "StatusBar")) {
            topBar = v; /* 持续覆盖，保留最顶层（状态栏根/其外层容器） */
            if (!dataBar && [v respondsToSelector:JBDSel("currentData")]) {
                dataBar = v; /* 最近的 currentData 响应者，通常即 STUIStatusBar */
            }
        }
    }
    return dataBar ? dataBar : topBar;
}

- (void)ensureTimer {
    if (self.timer) return;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                  target:self
                                                selector:JBDSel("managerTick:")
                                                userInfo:nil
                                                 repeats:YES];
}

- (void)managerTick:(NSTimer *)timer {
    (void)timer;
    /* 飞行 item 类可能在首次 reload 时还没加载，每秒重试直到装上（幂等） */
    JBDuoInstallAirplaneHook();
    /* 先轮询采集最新状态（glyph 被隐藏后 Apply 可能不再触发），再刷新各 bar */
    if (self.enabled) JBDuoPollCollect();
    for (JBDuoBarView *bar in self.bars.allObjects) {
        @try { [bar tick]; }
        @catch (NSException *e) { JBDuoLog("duo tick exception: %s", e.name.UTF8String ?: "?"); }
    }
}

- (void)setDuoEnabled:(BOOL)on {
    /* 不再因 self.enabled==on 早退：关闭路径必须遍历所有 bar 执行 teardown，
     * 否则会出现"开关已关但 Duo 图标仍在、原生图标未恢复"。 */
    self.enabled = on;
    JBDuoAirplaneEnabled = on;
    if (on) {
        JBDuoInstallAirplaneHook();
        [self ensureTimer];
        for (JBDuoBarView *bar in self.bars.allObjects) [bar setEnabled:YES];
        JBDuoLog("manager enabled, bars=%lu", (unsigned long)self.bars.count);
    } else {
        [self.timer invalidate];
        self.timer = nil;
        for (JBDuoBarView *bar in self.bars.allObjects) [bar setEnabled:NO];
        JBDuoLog("manager disabled, bars=%lu", (unsigned long)self.bars.count);
    }
}

- (void)applyPrefs:(const JBDuoPrefs *)pf {
    if (pf) self.prefs = *pf;
    for (JBDuoBarView *bar in self.bars.allObjects) {
        bar.prefs = self.prefs;
        if (self.enabled) {
            [bar layoutImage];
            [bar refreshImage];
        }
    }
}

- (void)refreshAllBars {
    /* 1.0.44#41：切颜色模式 / 自适应后，poll 已更新全局状态快照，这里让所有
     * 已挂载且启用的 bar 立即用最新 state+prefs 重绘，不等下一秒 managerTick。 */
    for (JBDuoBarView *bar in self.bars.allObjects) {
        if (bar.enabled) [bar refreshImage];
    }
}

- (void)attachWithAnchor:(UIView *)anchor {
    if (!self.enabled || !anchor || !anchor.window) return;
    UIView *container = [self findStatusBarContainer:anchor];
    if (!container) return;

    JBDuoBarView *bar = objc_getAssociatedObject(container, &JBDuoBarKey);
    if (!bar) {
        bar = [[JBDuoBarView alloc] initWithContainer:container];
        bar.prefs = self.prefs;
        bar.enabled = self.enabled;
        /* container 强持有 bar；manager 的 hash table 仅 weak 引用，
         * container 重建/释放时 bar 自动释放并从表中移除。 */
        objc_setAssociatedObject(container, &JBDuoBarKey, bar,
                                OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.bars addObject:bar];
        JBDuoLog("new bar container=%s bars=%lu",
                 class_getName(container.class), (unsigned long)self.bars.count);
    }
    bar.anchor = anchor;
    [bar attach];
}

@end

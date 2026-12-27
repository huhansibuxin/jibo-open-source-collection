#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <stdlib.h>
#import <sys/sysctl.h>
#import <objc/runtime.h>
#import <fcntl.h>
#import <unistd.h>
#import <time.h>
#include <string.h>
#include <sys/stat.h>
#import "BMPrefs.h"

// ============================================================================
// BorderMarquee —— 屏幕内边缘四周边框跑马灯
//
// 行为（固定双灯效 + 事件驱动，去掉全部轮询 / 视图树扫描）：
//   - 主屏 / 锁屏：常显「七彩追光流星」（模式 12，单珠追逐 + 七色循环，每次启动随机起跑位置）
//   - 进入前台 App：隐藏（含分屏 / 浮窗：只要还有前台 App 场景就不算回主屏）
//   - 任意界面（主屏 / 锁屏 / App 内）来消息：切为「Siri 跑马灯」（模式 11，
//     底圈整圈 + 三段亮弧沿边框跑动：dash 相位滚动 + 12 色圆锥换色 + 呼吸 + 触发爆发包络；
//     所有圈共用同一张距离场 SDF alpha 遮罩：最贴边 alpha=1，向内按 (1-d/24pt)^2 连续淡出，
//     天然单调无台阶、无竖条），
//     停留 BMNotifySeconds（默认 8 秒）后恢复：主屏/锁屏回到追光流星，App 内隐藏
//   - 多条消息在计时内再次到达：重新计时
//   - 全部状态由精确事件驱动：
//       通知      → BBServer _addBulletin:
//       锁屏/解锁 → SBLockScreenManager _reallySetUILocked:
//       前台 App  → SBDeviceApplicationSceneHandle _didUpdateClientSettingsWithDiff:transitionContext:
//       回到主屏  → SBHomeScreenViewController viewDidAppear:
//       充电/电量 → UIDevice 通知；偏好变更 → NSUserDefaults 通知；测试按钮 → Darwin 通知
//   - 前台 App 判定以系统真实前台场景集合为准（SBSceneManagerCoordinator
//     mainDisplaySceneManager.externalForegroundApplicationSceneHandles），
//     事件只作触发信号；分屏关闭回到原 App、切换 App 的过渡态都不会误判回主屏
//
// 约束：
//   - 独立安全叠加窗口（level 10000）：`_ignoresHitTest` 返回 YES（窗口服务层直接跳过命中，
//     跨进程触摸照常落到下方 App），同时 hitTest 返回 nil、pointInside 返回 NO，绝不拦截触控
//   - 主屏 / 锁屏 / 前台 App 之上都能显示；渲染走 CAAnimation（渲染服务驱动）
//   - SpringBoard 侧 dylib 不使用 block、不使用静态 CFString 字面量：
//     选择器 sel_registerName，字符串运行时构造，定时器 target/selector
//   - 性能（0.4.47）：模式切换只复用已有图层/路径/遮罩，仅启停动画；只有几何变化才 rebuildPath；
//     日志常驻 fd 直写（无 NSLog / 无每次 open-close）；SDF 遮罩 0.5x 按视图缓存；常量字符串 /
//     屏幕圆角 / 安全区各只解析一次；门控描边宽度由 72pt 收紧到约 52pt；圆锥渐变 1x 栅格
//   - 稳定 / 性能（0.4.48）：叠加窗口与灯带 / 岛环改为常驻复用（隐藏只停动画 + hidden，
//     不再销毁重建视图、图层、路径与 SDF 遮罩）；回主屏复核不再被残留前台事件取消；
//     调试日志增加开关（BMEnableLog），关闭后完全不写；日志文件按版本头自动清空上一个版本的旧日志
// ============================================================================

#pragma mark - 基础工具

/// 字符串常量转换缓存：调用点均为编译期字面量（c 为常量指针），首次转换后按指针哈希常驻复用，
/// 后续不再每次调用都分配临时 NSString
static NSString *BMStr(const char *c) {
    if (c == NULL) c = "";
    enum { kBMStrSlots = 512 };
    static const char *keys[kBMStrSlots];
    static __unsafe_unretained NSString *vals[kBMStrSlots];
    static NSMutableArray<NSString *> *keep = nil;
    uintptr_t h = (uintptr_t)c;
    h ^= h >> 16;
    h *= 0x45d9f3bu;
    h ^= h >> 16;
    size_t slot = (size_t)(h & (kBMStrSlots - 1));
    for (size_t i = 0; i < kBMStrSlots; i++) {
        size_t j = (slot + i) & (kBMStrSlots - 1);
        if (keys[j] == c) return vals[j];
        if (keys[j] == NULL) break;
    }
    NSString *s = [NSString stringWithUTF8String:c];
    if (s == nil) s = @"";
    if (keep == nil) keep = [NSMutableArray arrayWithCapacity:kBMStrSlots];
    if (keep.count < kBMStrSlots) {
        for (size_t i = 0; i < kBMStrSlots; i++) {
            size_t j = (slot + i) & (kBMStrSlots - 1);
            if (keys[j] == NULL) {
                keys[j] = c;
                vals[j] = s;
                [keep addObject:s];
                break;
            }
        }
    }
    return s;
}

static SEL BMSel(const char *s) {
    return sel_registerName(s);
}

/// 调试日志：常驻 fd 直写（去掉每次 open/seek/close 与 NSLog 同步输出），单文件上限 1MB 自动截断。
/// 开关 BMEnableLog 关闭时直接返回：不格式化、不建文件、不落盘。
/// 文件首行写版本头 `#BM <版本>`；检测到版本变化（升级 / 重装新包）时清空上一个版本的旧日志。
static const char *const kBMLogVersion = "0.4.48";

static ssize_t BMWriteAll(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t remain = len;
    while (remain > 0) {
        ssize_t n = write(fd, p, remain);
        if (n <= 0) return -1;
        p += n;
        remain -= (size_t)n;
    }
    return (ssize_t)len;
}

static void BMDebugLog(NSString *fmt, ...) {
    if (![BMPrefs boolKey:kBMEnableLog default:YES]) return;

    va_list args;
    va_start(args, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);

    static int fd = -1;
    static off_t written = 0;
    if (fd < 0) {
        NSString *dir = BMStr("/var/mobile/Library/BorderMarquee");
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        NSString *path = [dir stringByAppendingPathComponent:BMStr("debug.log")];
        const char *cpath = [path fileSystemRepresentation];

        // 版本头校验：首行不是当前版本头（旧版本日志 / 空文件 / 新文件）就整文件清空重写
        char expect[32] = {0};
        int elen = snprintf(expect, sizeof(expect), "#BM %s\n", kBMLogVersion);
        BOOL sameVersion = NO;
        if (elen > 0) {
            int rfd = open(cpath, O_RDONLY);
            if (rfd >= 0) {
                char head[32] = {0};
                ssize_t rn = read(rfd, head, sizeof(head) - 1);
                close(rfd);
                if (rn >= elen && strncmp(head, expect, (size_t)elen) == 0) sameVersion = YES;
            }
        }

        fd = open(cpath, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd < 0) return;
        if (!sameVersion) {
            ftruncate(fd, 0);
            written = 0;
            if (elen > 0 && BMWriteAll(fd, expect, (size_t)elen) > 0) written = (off_t)elen;
        } else {
            struct stat st;
            if (fstat(fd, &st) == 0) {
                if (st.st_size > 1024 * 1024) {
                    ftruncate(fd, 0);
                    written = 0;
                } else {
                    written = st.st_size;
                }
            }
        }
    }

    time_t now = time(NULL);
    struct tm tmv;
    localtime_r(&now, &tmv);
    char ts[24];
    strftime(ts, sizeof(ts), "%Y-%m-%d %H:%M:%S", &tmv);
    NSString *entry = [NSString stringWithFormat:@"%s [BorderMarquee] %@\n", ts, line];
    NSData *data = [entry dataUsingEncoding:NSUTF8StringEncoding];
    if (BMWriteAll(fd, data.bytes, data.length) < 0) {   // 写失败：关闭，下次调用重开
        close(fd);
        fd = -1;
        return;
    }
    written += (off_t)data.length;
    if (written > 1024 * 1024) {
        if (ftruncate(fd, 0) == 0) written = 0;
    }
}

/// 读取系统真实屏幕圆角（iOS 11 起 UIScreen 上的私有属性），失败返回 fallback。
/// 不按机型表猜：各机型物理圆角差异很大（375 宽约 39pt、390 宽约 47.3pt、
/// 393 / 430 宽约 55pt、428 宽约 53.3pt），公式只能近似，描边环会在四角露白或溢出。
static CGFloat BMDisplayCornerRadius(CGFloat fallback) {
    // 屏幕物理圆角机型固定，只读一次（原实现每次都 KVC 取值）
    static CGFloat cached = -1.0;
    if (cached > 0.0) return cached;
    CGFloat r = 0.0;
    if (@available(iOS 11.0, *)) {
        UIScreen *sc = [UIScreen mainScreen];
        SEL sel = sel_registerName("_displayCornerRadius");
        if (sc && [sc respondsToSelector:sel]) {
            id v = [sc valueForKey:BMStr("_displayCornerRadius")];
            if ([v isKindOfClass:[NSNumber class]]) r = [v doubleValue];
        }
    }
    if (!isfinite(r) || r < 8.0 || r > 80.0) return fallback;
    cached = r;
    return r;
}

/// 顶部安全区：优先取当前覆盖窗口，取不到时退回 SpringBoard 其他窗口的最大值
static CGFloat BMTopSafeAreaIn(UIWindow *preferred) {
    // 同一宿主窗口 / 同一尺寸内复用上次结果（一次布局计算会反复询问安全区）
    static __weak UIWindow *cachedWin = nil;
    static CGSize cachedSize = {0.0, 0.0};
    static CGFloat cachedBest = -1.0;
    CGSize curSize = preferred ? preferred.bounds.size : CGSizeZero;
    if (preferred != nil && cachedBest >= 0.0 && cachedWin == preferred &&
        CGSizeEqualToSize(cachedSize, curSize)) {
        return cachedBest;
    }
    CGFloat best = 0.0;
    if (preferred) {
        CGFloat t = preferred.safeAreaInsets.top;
        if (isfinite(t) && t > best && t < 120.0) best = t;
    }
    if (best < 55.0) {
        @try {
            for (UIWindow *w in [UIApplication sharedApplication].windows) {
                CGFloat t = w.safeAreaInsets.top;
                if (isfinite(t) && t > best && t < 120.0) best = t;
            }
        } @catch (id e) {
        }
    }
    if (preferred != nil) {
        cachedWin = preferred;
        cachedSize = curSize;
        cachedBest = best;
    }
    return best;
}

/// 七彩追光流星颜色循环（红 / 橙 / 黄 / 绿 / 青 / 蓝 / 紫，闭合成环）
static NSArray<UIColor *> *BMRainbowPalette(void) {
    static NSArray<UIColor *> *palette = nil;
    if (palette == nil) {
        palette = @[
            [UIColor colorWithRed:0.95 green:0.20 blue:0.25 alpha:1.0],
            [UIColor colorWithRed:1.00 green:0.55 blue:0.10 alpha:1.0],
            [UIColor colorWithRed:1.00 green:0.85 blue:0.15 alpha:1.0],
            [UIColor colorWithRed:0.20 green:0.85 blue:0.35 alpha:1.0],
            [UIColor colorWithRed:0.10 green:0.90 blue:0.80 alpha:1.0],
            [UIColor colorWithRed:0.20 green:0.55 blue:1.00 alpha:1.0],
            [UIColor colorWithRed:0.65 green:0.30 blue:0.95 alpha:1.0]
        ];
    }
    return palette;
}

/// iOS 18 Siri 跑马灯调色板（0.4.41）：对齐 Apple Intelligence 边缘光实际主色，
/// 从以紫为主扩为 12 色环：紫 → 蓝紫 → 亮蓝 → 青蓝 → 薄荷青 → 柠檬黄 → 琥珀橙 →
/// 珊瑚橙 → 玫红 → 粉红 → 浅粉 → 亮紫，首尾闭合；紫系仅占 2/12，不再一边倒。
static NSArray<UIColor *> *BMSiriPalette(void) {
    static NSArray<UIColor *> *palette = nil;
    if (palette == nil) {
        palette = @[
            [UIColor colorWithRed:188.0 / 255.0 green:130.0 / 255.0 blue:243.0 / 255.0 alpha:1.0], // #BC82F3 紫
            [UIColor colorWithRed:141.0 / 255.0 green:159.0 / 255.0 blue:255.0 / 255.0 alpha:1.0], // #8D9FFF 蓝紫
            [UIColor colorWithRed:91.0 / 255.0  green:157.0 / 255.0 blue:255.0 / 255.0 alpha:1.0], // #5B9DFF 亮蓝
            [UIColor colorWithRed:79.0 / 255.0  green:216.0 / 255.0 blue:255.0 / 255.0 alpha:1.0], // #4FD8FF 青蓝
            [UIColor colorWithRed:140.0 / 255.0 green:245.0 / 255.0 blue:224.0 / 255.0 alpha:1.0], // #8CF5E0 薄荷青
            [UIColor colorWithRed:255.0 / 255.0 green:226.0 / 255.0 blue:122.0 / 255.0 alpha:1.0], // #FFE27A 柠檬黄
            [UIColor colorWithRed:255.0 / 255.0 green:184.0 / 255.0 blue:107.0 / 255.0 alpha:1.0], // #FFB86B 琥珀橙
            [UIColor colorWithRed:255.0 / 255.0 green:138.0 / 255.0 blue:107.0 / 255.0 alpha:1.0], // #FF8A6B 珊瑚橙
            [UIColor colorWithRed:255.0 / 255.0 green:103.0 / 255.0 blue:120.0 / 255.0 alpha:1.0], // #FF6778 玫红
            [UIColor colorWithRed:255.0 / 255.0 green:158.0 / 255.0 blue:214.0 / 255.0 alpha:1.0], // #FF9ED6 粉红
            [UIColor colorWithRed:245.0 / 255.0 green:185.0 / 255.0 blue:234.0 / 255.0 alpha:1.0], // #F5B9EA 浅粉
            [UIColor colorWithRed:198.0 / 255.0 green:134.0 / 255.0 blue:255.0 / 255.0 alpha:1.0]  // #C686FF 亮紫
        ];
    }
    return palette;
}

/// 色池整体向白色混合比例 whiten（0 = 原色，1 = 纯白）：
/// 底圈用较高值做「乳白柔光」铺底，亮弧用低值略降饱和，整体更朦胧不刺眼
static NSArray<UIColor *> *BMSiriSoftPalette(CGFloat whiten) {
    NSArray<UIColor *> *base = BMSiriPalette();
    if (whiten <= 0.0) return base;
    NSMutableArray<UIColor *> *arr = [NSMutableArray arrayWithCapacity:base.count];
    for (UIColor *c in base) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if (![c getRed:&r green:&g blue:&b alpha:&a]) continue;
        r += (1.0 - r) * whiten;
        g += (1.0 - g) * whiten;
        b += (1.0 - b) * whiten;
        [arr addObject:[UIColor colorWithRed:r green:g blue:b alpha:a]];
    }
    return [arr copy];
}

/// 取环形排布的 CGColor（offset 错开色池，reverse 反向，whiten 白化柔化），首尾闭合保证无缝
static NSArray *BMSiriColors(NSUInteger offset, BOOL reverse, CGFloat whiten) {
    NSArray<UIColor *> *base = BMSiriSoftPalette(whiten);
    NSUInteger n = base.count;
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:n + 1];
    for (NSUInteger i = 0; i <= n; i++) {
        NSUInteger idx = reverse ? ((offset + n - (i % n)) % n) : ((i + offset) % n);
        [arr addObject:(id)base[idx].CGColor];
    }
    return arr;
}

/// 等分关键帧时间轴
static NSArray<NSNumber *> *BMUniformTimes(NSUInteger samples) {
    NSMutableArray<NSNumber *> *kt = [NSMutableArray arrayWithCapacity:samples + 1];
    for (NSUInteger i = 0; i <= samples; i++) {
        [kt addObject:@((CGFloat)i / (CGFloat)samples)];
    }
    return kt;
}

/// 一个周期内的「非正弦呼吸」关键帧采样：
/// 主频做成吸气陡、呼气缓的非对称曲线，再叠 1.7 倍频小起伏打乱等周期感；
/// phase 是 0–1 的起始相位（宽度通道用它相对亮度滞后一点，形成「先亮后胀」）。
static NSArray<NSNumber *> *BMSiriBreathValues(CGFloat minV, CGFloat maxV,
                                              NSUInteger samples, CGFloat phase, CGFloat ripple) {
    if (samples < 8) samples = 8;
    NSMutableArray<NSNumber *> *vals = [NSMutableArray arrayWithCapacity:samples + 1];
    CGFloat span = maxV - minV;
    for (NSUInteger i = 0; i <= samples; i++) {
        CGFloat t = (CGFloat)i / (CGFloat)samples + phase;
        t -= floor(t);
        CGFloat p = 0.5 - 0.5 * cos(2.0 * M_PI * t);
        CGFloat shaped = p * p * (3.0 - 2.0 * p);
        CGFloat sub = sin(2.0 * M_PI * 1.7 * t + 0.9) * ripple;
        CGFloat v = minV + span * (shaped + sub);
        if (v < 0.0) v = 0.0;
        if (v > 2.0) v = 2.0;
        [vals addObject:@(v)];
    }
    return vals;
}

/// Siri 跑马灯 6 圈共用参数（0.4.50：4 圈主体 + 2 圈慢速漂移色池）：
/// {0} = 底圈柔光（整圈），{1..3} = 三段亮弧（dash 门控跑动），{4,5} = 多光心色池（大摆幅漂移、无 dash）
/// 共用同一张「贴边最浓 → 向内平滑淡出」的距离场 alpha 遮罩（每像素按到边缘的深度计算），
/// 不再用多条描边 / 阴影叠加：alpha 沿法线单调连续衰减，物理上不可能出现台阶或竖条；
/// 各圈只负责自己的色相（圆锥渐变）、亮弧门控、呼吸与跑动速度。
static const NSUInteger kBMSiriRingCount = 6;
static const CGFloat kBMSiriBandWidthDefault = 24.0;   // 光带默认宽度（pt，可由设置页 BMSiriWidth 12–48 调整）
static const CGFloat kBMSiriBandWidthMin = 12.0;
static const CGFloat kBMSiriBandWidthMax = 48.0;
static const NSUInteger kBMSiriPaletteOffsets[6] = { 0, 3, 6, 9, 2, 7 };
static const BOOL kBMSiriReverses[6] = { NO, NO, YES, NO, YES, NO };
/// 色板白化比例：尽量保持贴边色彩纯度，仅底圈略柔化
static const CGFloat kBMSiriWhitens[6] = { 0.06, 0.0, 0.0, 0.0, 0.0, 0.0 };
/// 亮弧占整圈周长比例（0 = 整圈连续，不跑动）
static const CGFloat kBMSiriDashRatios[6] = { 0.0, 0.38, 0.28, 0.20, 0.0, 0.0 };

/// 0.4.50 方案 A：高斯柔光裙边
/// 核心 (1-t)^3 比原来 (1-t)^2 更收紧、更贴边；再叠一层向外扩散到 band*1.55 的柔和裙边，
/// 类似给光带加了一层高斯模糊副本，近处亮、远处慢慢化开。
static const CGFloat kBMSiriSkirtScale = 1.55;
static const CGFloat kBMSiriSkirtWeight = 0.40;

/// 渐变曲线：depth = 到外边缘的垂直/径向深度（pt），0 处最浓（1.0），到裙边末端平滑归零。
static inline CGFloat BMSiriBandAlpha(CGFloat depth, CGFloat band) {
    if (!isfinite(depth) || band <= 0.0) return 0.0;
    if (depth < 0.0) return 0.0;
    CGFloat a = 0.0;
    if (depth < band) {
        CGFloat t = 1.0 - depth / band;
        a = t * t * t;                       // 亮核：更陡的贴边聚拢
    }
    CGFloat wide = band * kBMSiriSkirtScale;
    if (depth < wide) {
        CGFloat u = 1.0 - depth / wide;
        CGFloat skirt = kBMSiriSkirtWeight * u * u;   // 柔光裙边：模拟高斯模糊尾
        if (skirt > a) a = skirt;
    }
    if (a > 1.0) a = 1.0;
    return a;
}

#pragma mark - 边框灯条视图

@interface BMBorderView : UIView

/// 低电量强制红色闪烁（管理器下发，优先级高于外观配置）
@property (nonatomic, assign) BOOL forceFlash;
/// 当前是否处于来消息灯效态（YES = 模式 11 Siri 跑马灯，NO = 模式 12 追光流星）
@property (nonatomic, assign) BOOL notifyActive;

/// 是否启用「刘海屏灯带绕行」：灯带在刘海处下凹绕着刘海走，仅刘海机型竖屏生效
- (BOOL)notchWrapActive;

/// 配置是否相对上次发生变化（用于避免每秒轮询重置动画）
- (BOOL)configChanged;
- (void)reloadConfig;
- (void)restartAnimations;

/// 灯效模式切换复用（不重算路径 / 不重建遮罩）
- (void)syncModeIfNeeded;

@end

@implementation BMBorderView {
    CAShapeLayer *_maskLayer;    // 边框路径容器（只存 path，供 Siri 环形遮罩复用，不挂进图层树）
    CAShapeLayer *_strokeLayer;  // 追光流星 / 低电量红闪的描边层

    // 已生效配置快照（用于判断是否需要重载，不参与渲染）
    CGFloat _cachedWidth;
    CGFloat _cachedSpeed;
    NSInteger _cachedMode;       // 11 = Siri 跑马灯 / 12 = 七彩追光流星
    NSInteger _cachedDirection;
    CGFloat _cachedGlow;
    BOOL _cachedForceFlash;
    CGFloat _cachedTopInset;
    CGFloat _cachedCornerRadius;
    CGFloat _cachedBrightness;
    BOOL _cachedNotchWrap;
    CGFloat _cachedNotchRatio;
    CGFloat _cachedSiriBand;    // Siri 光带宽度偏好快照
    BOOL _siriBandDirty;        // 光带宽度变了但还没重建 SDF / 门控描边（隐藏时只记脏，显示时再算）

    // iOS 18 Siri 跑马灯（来消息灯效）：
    //   _siriRings[0] = 底圈柔光（整圈连续渐变，慢转 + 呼吸）
    //   _siriRings[1..3] = 三段亮弧（遮罩 dash 沿边框跑动，不同长度 / 速度 / 方向 / 色相）
    //   每圈 = 固定环形遮罩（多档线宽叠加成柔和光晕） + 独立圆锥渐变层
    CALayer *_siriRoot;
    NSArray<CALayer *> *_siriRings;
    NSArray<CAGradientLayer *> *_siriGrads;

    // SDF 光带遮罩缓存：同一视图只有当前一套几何，参数一致直接复用上一张图
    UIImage *_siriBandImg;
    CGRect _siriBandImgBounds;
    CGRect _siriBandImgEdge;
    CGFloat _siriBandImgRadius;
    CGFloat _siriBandImgBand;
    BOOL _siriBandImgInward;
    BOOL _paused;               // 隐藏省电：已停动画，下次显示时 syncModeIfNeeded 需重启（即使模式未变）
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.clipsToBounds = NO;
        self.isAccessibilityElement = NO;

        _maskLayer = [CAShapeLayer layer];
        _maskLayer.fillColor = [UIColor clearColor].CGColor;
        _maskLayer.strokeColor = [UIColor whiteColor].CGColor;
        _maskLayer.lineCap = kCALineCapRound;
        _maskLayer.lineJoin = kCALineJoinRound;

        _strokeLayer = [CAShapeLayer layer];
        _strokeLayer.fillColor = [UIColor clearColor].CGColor;
        _strokeLayer.lineCap = kCALineCapRound;
        _strokeLayer.lineJoin = kCALineJoinRound;
        _strokeLayer.hidden = YES;

        [self.layer addSublayer:_strokeLayer];

        _cachedWidth = -1;
        _cachedSpeed = -1;
        _cachedMode = -1;
        _cachedDirection = -1;
        _cachedGlow = -1;
        _cachedForceFlash = NO;
        _cachedTopInset = -1;
        _cachedCornerRadius = -1;
        _cachedBrightness = -1;
        _cachedNotchWrap = NO;
        _cachedNotchRatio = -1;
        _cachedSiriBand = -1;
        _siriBandDirty = NO;
    }
    return self;
}

/// 绝不响应触控：直接返回 nil，事件穿透到下层 App / 桌面
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // 跟随宿主尺寸：横屏旋转、分屏 / 浮窗改变窗口大小时自动铺满，不用等轮询
    UIView *host = self.superview;
    if (host && !CGRectEqualToRect(self.frame, host.bounds)) {
        self.frame = host.bounds;
        return;
    }
    [self rebuildPath];
}

/// 灯带宽度（pt）。开启自适应时按屏宽相对 390pt 基准等比换算，
/// 让 mini（375）到 Max（430 / 440）各机型观感粗细一致。
- (CGFloat)currentLineWidth {
    CGFloat width = [BMPrefs doubleKey:kBMWidth default:4.0];
    if (!isfinite(width) || width < 1.0) width = 1.0;
    if (width > 12.0) width = 12.0;
    // 按屏宽相对 390pt 基准等比换算，让 375 ~ 430/440 宽机型观感粗细一致
    CGFloat sw = self.bounds.size.width;
    if (!isfinite(sw) || sw < 200.0) sw = self.window ? self.window.bounds.size.width : 390.0;
    if (isfinite(sw) && sw > 200.0) {
        CGFloat f = sw / 390.0;
        if (f < 0.85) f = 0.85;
        if (f > 1.15) f = 1.15;
        width *= f;
        if (width < 1.0) width = 1.0;
        if (width > 12.0) width = 12.0;
    }
    return width;
}

/// Siri 光带宽度（pt，贴边向内淡出的范围）：设置页「Siri 光带宽度 12–48pt」可调，默认 24
- (CGFloat)siriBandWidth {
    CGFloat band = [BMPrefs doubleKey:kBMSiriWidth default:kBMSiriBandWidthDefault];
    if (!isfinite(band) || band < kBMSiriBandWidthMin) band = kBMSiriBandWidthMin;
    if (band > kBMSiriBandWidthMax) band = kBMSiriBandWidthMax;
    return band;
}

- (CGFloat)currentEdgeInset {
    return 1.5;
}

/// 实测顶部安全区：刘海机型 47、灵动岛机型 59、无刘海机型 20（全屏 / 无状态栏场景为 0）。
/// 用系统实测值代替机型白名单，新机型不需要再补型号。
- (CGFloat)measuredTopSafeArea {
    CGFloat t = BMTopSafeAreaIn(self.window);
    if (!isfinite(t) || t < 0.0 || t > 120.0) return 0.0;
    return t;
}

- (CGFloat)currentTopInset {
    CGFloat top = [BMPrefs doubleKey:BMTopInset default:0.0];
    // 刘海绕行已把顶部折成凹口，此时不再整条下移，避免凹口深度被叠加两次
    if (top <= 0.0 && [BMPrefs boolKey:BMAutoNotch default:NO] && ![self notchWrapActive]) {
        // 实测安全区是状态栏高度（刘海 47 / 灵动岛 59），整段压下去太多；
        // 乘 0.66 得到「刚好看不见刘海凹口」的下移量（47 → 31，59 → 39）
        top = [self measuredTopSafeArea] * 0.66;
    }
    if (!isfinite(top) || top < 0.0) top = 0.0;
    if (top > 80.0) top = 80.0;
    return top;
}

- (BOOL)notchWrapActive {
    if (![BMPrefs boolKey:kBMNotchWrap default:NO]) return NO;
    CGRect b = self.bounds;
    if (b.size.width < 100.0 || b.size.height <= b.size.width) return NO; // 横屏刘海在侧边，不做凹口
    CGFloat t = [self measuredTopSafeArea];
    // 刘海机型安全区约 47；灵动岛机型 59（另有岛环）、无刘海机型 20，都不开凹口
    return (t >= 24.0 && t <= 56.0);
}

/// 刘海半宽：按屏宽比例取，默认 38%，限制在 25 – 60% 且不超过「上半部分圆角之后」的可用宽度
- (CGFloat)notchHalfWidthInRect:(CGRect)rect radius:(CGFloat)r {
    CGFloat ratio = [BMPrefs doubleKey:kBMNotchWidth default:38.0];
    if (!isfinite(ratio) || ratio < 25.0) ratio = 25.0;
    if (ratio > 60.0) ratio = 60.0;
    CGFloat nw = rect.size.width * ratio / 200.0;
    CGFloat maxHalf = (rect.size.width / 2.0) - r - 2.0;
    if (maxHalf < 2.0) return 0.0;
    if (nw > maxHalf) nw = maxHalf;
    return nw;
}

/// 刘海凹口深度：从矩形顶边下探到「刘海下缘 + 半个线宽」，并限制在矩形高度的 30% 内
- (CGFloat)notchDepthInRect:(CGRect)rect {
    if (![self notchWrapActive]) return 0.0;
    CGFloat t = [self measuredTopSafeArea];
    CGFloat d = (t + [self currentLineWidth] * 0.5) - CGRectGetMinY(rect);
    if (!isfinite(d) || d < 5.0) return 0.0;
    CGFloat cap = rect.size.height * 0.30;
    if (cap < 5.0) return 0.0;
    if (d > cap) d = cap;
    return d;
}

- (CGFloat)currentCornerRadius {
    CGFloat r = [BMPrefs doubleKey:BMCornerRadius default:0.0];
    if (r < 0.0) r = 0.0;
    if (r > 40.0) r = 40.0;
    return r;
}

- (CGFloat)currentBrightness {
    CGFloat b = [BMPrefs doubleKey:BMBrightness default:1.0];
    if (b < 0.2) b = 0.2;
    if (b > 1.0) b = 1.0;
    return b;
}

- (CGRect)computeLayoutRectWithRadius:(CGFloat *)radiusOut width:(CGFloat *)widthOut {
    CGRect b = self.bounds;
    CGFloat width = [self currentLineWidth];
    if (width < 1.0) width = 1.0;
    if (width > 12.0) width = 12.0;

    CGFloat inset = [self currentEdgeInset] + width / 2.0;
    CGFloat top = [self currentTopInset];
    CGRect rect = CGRectInset(b, inset, inset);
    rect.origin.y += top;
    rect.size.height = MAX(20.0, rect.size.height - top);
    CGFloat minSide = MIN(rect.size.width, rect.size.height);
    CGFloat fixedRadius = [self currentCornerRadius];
    CGFloat radius = 0.0;
    if (fixedRadius > 0.0) {
        radius = fixedRadius;
    } else {
        CGFloat screenR = BMDisplayCornerRadius(0.0);
        if (screenR > 0.0) {
            // 描边中心线已相对屏幕边缘内缩 inset，内缩矩形的圆角要同比减掉这段距离
            radius = screenR - inset;
        } else {
            radius = minSide * 0.115;
        }
        if (radius < 12.0) radius = 12.0;
    }
    // 硬约束：2r 不得大于短边，否则 CGPathAddRoundedRect 在真机会断言崩溃
    radius = MIN(radius, minSide / 2.0);
    if (!isfinite(radius) || radius < 0.0) radius = 0.0;

    if (radiusOut) *radiusOut = radius;
    if (widthOut) *widthOut = width;
    return rect;
}

/// 顶部中间下凹的闭合轮廓：从刘海口左下角起步顺时针绕一圈，凹口两侧竖直、底部水平
- (UIBezierPath *)wrapPathWithRect:(CGRect)R radius:(CGFloat)r
                        notchHalf:(CGFloat)nw depth:(CGFloat)d {
    if (nw < 2.0 || d <= 0.0) {
        return [UIBezierPath bezierPathWithRoundedRect:R cornerRadius:r];
    }
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat x0 = CGRectGetMinX(R), x1 = CGRectGetMaxX(R);
    CGFloat y0 = CGRectGetMinY(R), y1 = CGRectGetMaxY(R);
    CGFloat mx = CGRectGetMidX(R);
    CGFloat a = (CGFloat)M_PI;

    [p moveToPoint:CGPointMake(mx - nw, y0 + d)];
    [p addLineToPoint:CGPointMake(mx + nw, y0 + d)];
    [p addLineToPoint:CGPointMake(mx + nw, y0)];
    [p addLineToPoint:CGPointMake(x1 - r, y0)];
    [p addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r
            startAngle:-a / 2.0 endAngle:0.0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x1, y1 - r)];
    [p addArcWithCenter:CGPointMake(x1 - r, y1 - r) radius:r
            startAngle:0.0 endAngle:a / 2.0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x0 + r, y1)];
    [p addArcWithCenter:CGPointMake(x0 + r, y1 - r) radius:r
            startAngle:a / 2.0 endAngle:a clockwise:YES];
    [p addLineToPoint:CGPointMake(x0, y0 + r)];
    [p addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r
            startAngle:a endAngle:3.0 * a / 2.0 clockwise:YES];
    [p addLineToPoint:CGPointMake(mx - nw, y0)];
    [p closePath];
    return p;
}

- (void)rebuildPath {
    CGRect b = self.bounds;
    if (b.size.width < 20 || b.size.height < 20) return;

    CGFloat radius = 0.0, width = 0.0;
    CGRect rect = [self computeLayoutRectWithRadius:&radius width:&width];

    // 刘海屏绕行：矩形顶边在刘海处下凹，灯带沿凹口绕过刘海
    CGFloat notchHalf = 0.0, notchDepth = 0.0;
    if ([self notchWrapActive]) {
        notchHalf = [self notchHalfWidthInRect:rect radius:radius];
        notchDepth = [self notchDepthInRect:rect];
    }
    if (notchHalf < 2.0) notchDepth = 0.0;

    UIBezierPath *path = (notchDepth > 0.0)
        ? [self wrapPathWithRect:rect radius:radius notchHalf:notchHalf depth:notchDepth]
        : [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius];
    _maskLayer.path = path.CGPath;   // 路径容器，供 Siri 遮罩复用
    _strokeLayer.path = path.CGPath;
    _strokeLayer.lineWidth = width;
    [self syncSiriGeometry];
}

/// 近似周长（用于把滚动一圈归一化到速度档位 / 流星单珠间隙）
- (CGFloat)perimeter {
    CGRect b = self.bounds;
    CGFloat width = [self currentLineWidth];
    if (width < 1.0) width = 1.0;
    if (width > 12.0) width = 12.0;
    CGFloat inset = [self currentEdgeInset] + width / 2.0;
    CGFloat top = [self currentTopInset];
    CGFloat w = MAX(0, (b.size.width - inset * 2.0));
    CGFloat h = MAX(0, (b.size.height - inset * 2.0 - top));
    // 与 computeLayoutRect 保持同一套圆角来源，否则速度归一化会偏
    CGFloat screenR = BMDisplayCornerRadius(0.0);
    CGFloat r = screenR > 0.0 ? (screenR - inset) : MIN(w, h) * 0.115;
    if (r < 12.0) r = 12.0;
    r = MIN(r, MIN(w, h) / 2.0);
    if (!isfinite(r) || r < 0.0) r = 0.0;
    CGFloat total = 2.0 * (w + h) - 8.0 * r + 2.0 * (CGFloat)M_PI * r;
    if ([self notchWrapActive]) {
        // 凹口把顶部横线折成「下探 + 水平 + 上行」，净增两段竖直深度
        CGRect rct = CGRectMake(inset, inset + top, w, h);
        CGFloat nw = [self notchHalfWidthInRect:rct radius:r];
        CGFloat nd = [self notchDepthInRect:rct];
        if (nw >= 2.0 && nd > 0.0) total += 2.0 * nd;
    }
    if (!isfinite(total) || total <= 0.0) total = 1.0;
    return total;
}

/// 仅比较「几何 / 外观 / 动画参数」配置；灯效模式（来消息 Siri / 低电量红闪）由 syncModeIfNeeded 轻量切换
- (BOOL)configChanged {
    CGFloat width = [self currentLineWidth];
    CGFloat siriBand = [self siriBandWidth];
    CGFloat speed = [BMPrefs doubleKey:kBMSpeed default:0.5];
    NSInteger direction = [BMPrefs intKey:kBMDirection default:0];
    CGFloat glow = [BMPrefs doubleKey:kBMGlow default:0.55];
    CGFloat topInset = [self currentTopInset];
    CGFloat cornerRadius = [self currentCornerRadius];
    CGFloat brightness = [self currentBrightness];
    BOOL notchWrap = [BMPrefs boolKey:kBMNotchWrap default:NO];
    CGFloat notchRatio = [BMPrefs doubleKey:kBMNotchWidth default:38.0];
    return (width != _cachedWidth || siriBand != _cachedSiriBand || speed != _cachedSpeed ||
            direction != _cachedDirection || glow != _cachedGlow ||
            topInset != _cachedTopInset || cornerRadius != _cachedCornerRadius ||
            brightness != _cachedBrightness ||
            notchWrap != _cachedNotchWrap || notchRatio != _cachedNotchRatio);
}

- (void)reloadConfig {
    CGFloat width = [self currentLineWidth];
    if (width < 1.0) width = 1.0;
    if (width > 12.0) width = 12.0;
    CGFloat speed = [BMPrefs doubleKey:kBMSpeed default:0.5];
    if (speed < 0.0) speed = 0.0;
    if (speed > 1.0) speed = 1.0;
    NSInteger mode = self.notifyActive ? 11 : 12;   // 固定：来消息 Siri 流光 / 平时七彩追光流星
    NSInteger direction = [BMPrefs intKey:kBMDirection default:0];
    CGFloat glow = [BMPrefs doubleKey:kBMGlow default:0.55];
    if (glow < 0.0) glow = 0.0;
    if (glow > 1.0) glow = 1.0;
    CGFloat topInset = [self currentTopInset];
    CGFloat cornerRadius = [self currentCornerRadius];
    CGFloat brightness = [self currentBrightness];
    BOOL notchWrap = [BMPrefs boolKey:kBMNotchWrap default:NO];
    CGFloat notchRatio = [BMPrefs doubleKey:kBMNotchWidth default:38.0];
    CGFloat siriBand = [self siriBandWidth];

    // 只有几何相关项变化才重算路径与 SDF 遮罩；仅速度 / 方向 / 光晕 / 亮度变化只重刷外观与动画
    BOOL geometryChanged = (_cachedWidth < 0.0 || width != _cachedWidth ||
                            topInset != _cachedTopInset || cornerRadius != _cachedCornerRadius ||
                            notchWrap != _cachedNotchWrap || notchRatio != _cachedNotchRatio);
    // 光带宽度变化只需重建 SDF 遮罩与门控描边宽度，不重算主路径；隐藏时先记脏，进 Siri 态再算
    if (siriBand != _cachedSiriBand) {
        _siriBandDirty = YES;
    }
    _cachedSiriBand = siriBand;

    _cachedWidth = width;
    _cachedSpeed = speed;
    _cachedMode = mode;
    _cachedDirection = direction;
    _cachedGlow = glow;
    _cachedForceFlash = self.forceFlash;
    _cachedTopInset = topInset;
    _cachedCornerRadius = cornerRadius;
    _cachedBrightness = brightness;
    _cachedNotchWrap = notchWrap;
    _cachedNotchRatio = notchRatio;

    if (geometryChanged) {
        [self rebuildPath];
    }
    [self applyAppearance];
    [self restartAnimations];
}

/// 灯效模式切换（来消息 Siri ↔ 追光流星 ↔ 低电量红闪）：复用已有图层、路径与 SDF 遮罩，
/// 只切可见性与启停对应动画，不重算路径、不重建遮罩
- (void)syncModeIfNeeded {
    NSInteger mode = self.notifyActive ? 11 : 12;
    BOOL flash = self.forceFlash;
    // 模式未变但处于暂停态（从隐藏恢复显示）也必须重启动画
    if (mode == _cachedMode && flash == _cachedForceFlash && !_paused) return;
    _cachedMode = mode;
    _cachedForceFlash = flash;
    [self applyAppearance];
    [self restartAnimations];
}

- (void)applyAppearance {
    // 整体亮度作用在容器层，对子图层（含呼吸透明度动画）做倍率衰减
    self.layer.opacity = _cachedBrightness;

    if (_cachedForceFlash) {
        // 低电量红色警示：单色红描边 + 快速闪烁（由 restartAnimations 驱动）
        [self hideSiriGlow];
        _strokeLayer.hidden = NO;
        UIColor *color = [UIColor colorWithRed:0.95 green:0.15 blue:0.18 alpha:1.0];
        _strokeLayer.strokeColor = color.CGColor;
        _strokeLayer.shadowColor = color.CGColor;
        _strokeLayer.shadowOpacity = 0.8;
        _strokeLayer.shadowRadius = _cachedWidth * 1.2;
        return;
    }

    if (_cachedMode == 11) {
        // 来消息灯效：Siri 跑马灯（底圈柔光 + 三段亮弧，独立多层，不占描边层）
        [self applySiriGlow];
        return;
    }
    [self hideSiriGlow];

    // 七彩追光流星：单珠描边 + 强光晕，颜色由七色循环动画切换
    _strokeLayer.hidden = NO;
    UIColor *color = BMRainbowPalette()[0];
    _strokeLayer.strokeColor = color.CGColor;
    _strokeLayer.shadowColor = color.CGColor;
    _strokeLayer.shadowOpacity = 0.9;
    _strokeLayer.shadowRadius = _cachedWidth * 2.2;
}

#pragma mark - iOS 18 Siri 跑马灯（通知灯效，模式 11）

/// 位图数据释放回调（CGDataProvider 接管 SDF 像素缓冲）
static void BMSiriBandReleaseData(void *info, const void *data, size_t size) {
    free((void *)data);
}

/// 光带基准矩形（默认：屏幕边框，沿 path 外扩回屏幕边缘后向内淡出）；
/// 子类 BMIslandView 覆盖为胶囊 path 本身并向外淡出
- (BOOL)siriBandFadesOutward {
    return NO;
}

- (CGRect)siriBandEdgeRectWithRadius:(CGFloat *)radiusOut {
    CGFloat pr = 0.0, w = 0.0;
    CGRect rect = [self computeLayoutRectWithRadius:&pr width:&w];
    CGFloat inset = [self currentEdgeInset] + w / 2.0;
    CGRect edge = CGRectInset(rect, -inset, -inset);
    CGFloat r = pr + inset;
    CGFloat minSide = MIN(edge.size.width, edge.size.height);
    r = MIN(r, minSide / 2.0);
    if (!isfinite(r) || r < 0.0) r = 0.0;
    if (radiusOut) *radiusOut = r;
    return edge;
}

/// 共用渐变遮罩：按圆角矩形边缘距离场逐像素算 alpha——边缘处 1，向内按 (1 - d/band)^2 连续淡到 0。
/// 这是「最边缘浓、依次变淡」的纯数学渐变：只与到边缘的深度有关，整屏单调连续，没有任何分段/叠加台阶。
/// 以 1x 渲染（柔光对分辨率不敏感），同一几何只算一次并缓存（屏幕边框与灵动岛环共用）。
- (UIImage *)siriBandImageForBounds:(CGRect)b
                           edgeRect:(CGRect)er
                             radius:(CGFloat)R
                               band:(CGFloat)band
                             inward:(BOOL)inward {
    if (b.size.width < 4.0 || b.size.height < 4.0 || er.size.width < 2.0 || er.size.height < 2.0 || band <= 0.2) return nil;
    CGFloat r = MIN(R, MIN(er.size.width, er.size.height) / 2.0);
    if (!isfinite(r) || r < 0.0) r = 0.0;

    // 同视图同几何复用上一张遮罩（原实现每次用 stringWithFormat 拼 key 查全局字典）
    if (_siriBandImg != nil && _siriBandImgInward == inward && _siriBandImgRadius == r &&
        _siriBandImgBand == band && CGRectEqualToRect(_siriBandImgBounds, b) &&
        CGRectEqualToRect(_siriBandImgEdge, er)) {
        return _siriBandImg;
    }

    // 0.4.50 修复四角锯齿：原图按 points 0.5x 生成（215×466）再被拉伸 6 倍到 1290×2796 物理像素，
    // 圆角边界只能落在粗像素格上 → 角部出现阶梯锯齿。改为按设备物理像素（1x screen.scale，上限约 4.2M 像素）
    // 生成，圆角处与屏幕真实曲率 1:1 对齐；并在边界 depth=0 附近做 1 物理像素覆盖率羽化（抗锯齿）。
    CGFloat devScale = UIScreen.mainScreen.scale;
    if (!isfinite(devScale) || devScale < 1.0) devScale = 3.0;
    if (devScale > 3.0) devScale = 3.0;
    const CGFloat kMaxPixels = 4200000.0;
    CGFloat pxCount = b.size.width * b.size.height * devScale * devScale;
    if (pxCount > kMaxPixels && pxCount > 0.0) {
        devScale *= sqrt(kMaxPixels / pxCount);   // iPad 等超大屏按比例降采样，避免 14MB+ 以上位图
        if (devScale < 0.5) devScale = 0.5;
    }
    size_t pw = (size_t)lrint(ceil(b.size.width * devScale));
    size_t ph = (size_t)lrint(ceil(b.size.height * devScale));
    if (pw < 1 || ph < 1 || pw > 2200 || ph > 4800) return nil;
    size_t stride = pw * 4;
    uint8_t *buf = (uint8_t *)calloc(ph, stride);
    if (buf == NULL) return nil;

    CGFloat halfW = er.size.width * 0.5;
    CGFloat halfH = er.size.height * 0.5;
    CGFloat cx = er.origin.x + halfW;
    CGFloat cy = er.origin.y + halfH;
    CGFloat ex = halfW - r;
    CGFloat ey = halfH - r;
    if (ex < 0.0) ex = 0.0;
    if (ey < 0.0) ey = 0.0;
    const CGFloat wideBand = band * kBMSiriSkirtScale;
    const CGFloat invScale = 1.0 / devScale;
    const CGFloat rowReach = r + wideBand + 2.0;   // 超出此纵向距离的行整行 alpha 必为 0

    for (size_t py = 0; py < ph; py++) {
        CGFloat y = b.origin.y + ((CGFloat)py + 0.5) * invScale;
        CGFloat dy0 = fabs(y - cy) - ey;
        if (dy0 > rowReach) continue;              // 远离光带的整行跳过（屏幕中部大部分行免算）
        uint8_t *row = buf + py * stride;
        for (size_t px = 0; px < pw; px++) {
            CGFloat x = b.origin.x + ((CGFloat)px + 0.5) * invScale;
            CGFloat dx0 = fabs(x - cx) - ex;
            CGFloat outside = 0.0;
            CGFloat inside = 0.0;
            if (dx0 > 0.0 || dy0 > 0.0) {
                CGFloat ox = dx0 > 0.0 ? dx0 : 0.0;
                CGFloat oy = dy0 > 0.0 ? dy0 : 0.0;
                outside = sqrt(ox * ox + oy * oy);
            }
            if (dx0 < 0.0 && dy0 < 0.0) {
                inside = dx0 > dy0 ? dx0 : dy0;    // 内部取较靠近边界者（负值）
            }
            // 标准圆角矩形 SDF：dOut = outside + inside - r（外部 >0、边界 =0、内部 <0）
            // 缺了 -r 会让边界处值恒为 -r（≈53pt 全负），光带 alpha 全被推到边框外→整条不可见
            CGFloat dOut = outside + inside - r;
            CGFloat depth = inward ? -dOut : dOut;  // 离光带起始边缘的深度（0 = 最浓处）
            CGFloat cov = depth * devScale + 0.5;   // 1 物理像素覆盖率（圆角抗锯齿，消除阶梯）
            if (cov <= 0.0) continue;
            if (cov > 1.0) cov = 1.0;
            uint8_t a = (uint8_t)lrint(BMSiriBandAlpha(depth, band) * cov * 255.0);
            if (a > 0) {
                row[px * 4 + 0] = a;   // 白色预乘 alpha
                row[px * 4 + 1] = a;
                row[px * 4 + 2] = a;
                row[px * 4 + 3] = a;
            }
        }
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, buf, ph * stride, BMSiriBandReleaseData);
    CGImageRef cg = CGImageCreate(pw, ph, 8, 32, stride, cs,
                                  kCGBitmapByteOrderDefault | kCGImageAlphaPremultipliedLast,
                                  provider, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(provider);
    if (cg == NULL) return nil;   // provider 释放时已回收 buf

    UIImage *img = [UIImage imageWithCGImage:cg scale:devScale orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    if (img != nil) {
        _siriBandImg = img;
        _siriBandImgBounds = b;
        _siriBandImgEdge = er;
        _siriBandImgRadius = r;
        _siriBandImgBand = band;
        _siriBandImgInward = inward;
    }
    return img;
}

/// 单圈：共用 SDF 渐变遮罩（bandLayer.contents = 渐变图，bandLayer.mask = dash 门控粗描边）
/// + 独立圆锥渐变（12 色池循环，按 whiten 白化）。各圈不再有各自的宽度/阴影，叠加后仍是同一条连续渐变。
- (CALayer *)siriRingWithPaletteOffset:(NSUInteger)paletteOffset
                              reverse:(BOOL)reverse
                               whiten:(CGFloat)whiten {
    CALayer *ring = [CALayer layer];
    ring.frame = self.bounds;

    CALayer *maskWrap = [CALayer layer];
    maskWrap.frame = self.bounds;

    CAShapeLayer *gate = [CAShapeLayer layer];
    gate.frame = self.bounds;
    gate.fillColor = [UIColor clearColor].CGColor;
    gate.strokeColor = [UIColor whiteColor].CGColor;
    gate.lineCap = kCALineCapButt;   // 门控只负责整条光带的通断，平头避免端帽把亮弧拉长
    gate.lineJoin = kCALineJoinRound;

    CALayer *band = [CALayer layer];
    band.frame = self.bounds;
    band.contentsGravity = kCAGravityResize;
    band.contentsScale = 1.0;
    band.mask = gate;
    [maskWrap addSublayer:band];
    ring.mask = maskWrap;

    CGRect b = self.bounds;
    CGFloat diag = sqrt(b.size.width * b.size.width + b.size.height * b.size.height);
    if (!isfinite(diag) || diag < 40.0) diag = 40.0;
    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.type = BMStr("conic");
    grad.frame = CGRectMake((b.size.width - diag) / 2.0, (b.size.height - diag) / 2.0, diag, diag);
    grad.startPoint = CGPointMake(0.5, 0.5);
    grad.endPoint = CGPointMake(0.5, 1.0);
    grad.colors = BMSiriColors(paletteOffset, reverse, whiten);
    grad.contentsScale = 1.0;   // 柔光渐变 1x 足够，降低栅格化分辨率与显存
    [ring addSublayer:grad];
    return ring;
}

/// 取圈内的 dash 门控描边（ring → maskWrap → band → mask）
- (CAShapeLayer *)siriGateForRing:(CALayer *)ring {
    CALayer *wrap = ring.mask;
    CALayer *band = wrap.sublayers.firstObject;
    CALayer *gate = band.mask;
    return [gate isKindOfClass:[CAShapeLayer class]] ? (CAShapeLayer *)gate : nil;
}

- (void)buildSiriLayersIfNeeded {
    if (_siriRoot != nil) return;

    _siriRoot = [CALayer layer];
    _siriRoot.frame = self.bounds;
    _siriRoot.hidden = YES;
    [self.layer addSublayer:_siriRoot];

    NSMutableArray<CALayer *> *rings = [NSMutableArray arrayWithCapacity:kBMSiriRingCount];
    NSMutableArray<CAGradientLayer *> *grads = [NSMutableArray arrayWithCapacity:kBMSiriRingCount];
    for (NSUInteger i = 0; i < kBMSiriRingCount; i++) {
        CALayer *ring = [self siriRingWithPaletteOffset:kBMSiriPaletteOffsets[i]
                                               reverse:kBMSiriReverses[i]
                                                whiten:kBMSiriWhitens[i]];
        [rings addObject:ring];
        [_siriRoot addSublayer:ring];
        for (CALayer *sub in ring.sublayers) {
            if ([sub isKindOfClass:[CAGradientLayer class]]) {
                [grads addObject:(CAGradientLayer *)sub];
                break;
            }
        }
    }
    _siriRings = [rings copy];
    _siriGrads = [grads copy];

    [self syncSiriGeometry];
}

/// 亮弧 dash 长度跟随周长（底圈保持整圈连续）：亮弧 = dash + 剩余间隙，
/// 相位每滚过 1 个周长正好无缝循环一圈。
- (void)applySiriDashPatterns {
    if (_siriRings.count == 0) return;
    CGFloat perimeter = [self perimeter];
    if (!isfinite(perimeter) || perimeter <= 1.0) return;
    for (NSUInteger i = 0; i < _siriRings.count && i < kBMSiriRingCount; i++) {
        CAShapeLayer *gate = [self siriGateForRing:_siriRings[i]];
        if (gate == nil) continue;
        CGFloat ratio = kBMSiriDashRatios[i];
        if (ratio <= 0.0) {
            gate.lineDashPattern = nil;
            continue;
        }
        CGFloat dash = perimeter * ratio;
        if (dash < 8.0) dash = 8.0;
        CGFloat gap = perimeter - dash;
        if (gap < 1.0) gap = 1.0;
        gate.lineDashPattern = @[ @(dash), @(gap) ];
    }
}

/// 几何跟随宿主（旋转 / 分屏改尺寸时自动重排），路径复用主灯带 _maskLayer.path
- (void)syncSiriGeometry {
    if (_siriRoot == nil) return;
    CGRect b = self.bounds;
    _siriRoot.frame = b;
    CGSize sz = b.size;
    CGFloat diag = sqrt(sz.width * sz.width + sz.height * sz.height);
    if (!isfinite(diag) || diag < 40.0) diag = 40.0;
    CGRect gradFrame = CGRectMake((sz.width - diag) / 2.0, (sz.height - diag) / 2.0, diag, diag);

    CGFloat wscale = MIN(sz.width, sz.height) / 360.0;
    if (!isfinite(wscale) || wscale < 0.12) wscale = 0.12;
    if (wscale > 1.0) wscale = 1.0;

    CGFloat bandW = [self siriBandWidth] * wscale;
    CGFloat edgeR = 0.0;
    CGRect edgeRect = [self siriBandEdgeRectWithRadius:&edgeR];
    BOOL inward = ![self siriBandFadesOutward];
    UIImage *bandImg = [self siriBandImageForBounds:b edgeRect:edgeRect radius:edgeR band:bandW inward:inward];
    CGImageRef bandCG = bandImg.CGImage;
    // 门控描边要覆盖「亮核 + 高斯柔光裙边」全部范围（光带从贴边向内延伸到 band * 裙边倍数）
    CGFloat gateW = 2.0 * (bandW * kBMSiriSkirtScale + 10.0);

    for (NSUInteger i = 0; i < _siriRings.count && i < kBMSiriRingCount; i++) {
        CALayer *ring = _siriRings[i];
        ring.frame = b;
        CALayer *wrap = ring.mask;
        if (wrap != nil) {
            wrap.frame = b;
            CALayer *band = wrap.sublayers.firstObject;
            if (band != nil) {
                band.frame = b;
                if (bandCG != NULL) {
                    band.contents = (__bridge id)bandCG;
                    band.contentsScale = 1.0;
                }
                CALayer *gate = band.mask;
                if ([gate isKindOfClass:[CAShapeLayer class]]) {
                    CAShapeLayer *g = (CAShapeLayer *)gate;
                    g.frame = b;
                    g.path = _maskLayer.path;
                    g.lineWidth = gateW;
                }
            }
        }
        for (CALayer *sub in ring.sublayers) {
            if ([sub isKindOfClass:[CAGradientLayer class]]) {
                sub.frame = gradFrame;
            }
        }
    }
    [self applySiriDashPatterns];
    _siriBandDirty = NO;
}

- (void)applySiriGlow {
    _strokeLayer.hidden = YES;
    [self buildSiriLayersIfNeeded];   // 首次构建时内部已 syncSiriGeometry；几何变化走 rebuildPath
    if (_siriBandDirty) {
        // 光带宽度在设置页调过：进 Siri 态时一次性重建 SDF 遮罩与门控描边（拖动滑块期间不反复算）
        _siriBandDirty = NO;
        [self syncSiriGeometry];
    }
    _siriRoot.hidden = NO;
}

/// 清掉全部 Siri 圈上的动画：容器 / 每圈 / 遮罩包装 / 光带层 / dash 门控 / 圆锥渐变逐层清
/// （mask 是挂在 ring.mask 的独立图层树，子层动画不会随 ring removeAllAnimations 一起停）
- (void)removeAllSiriAnimations {
    [_siriRoot removeAllAnimations];
    for (NSUInteger i = 0; i < _siriRings.count; i++) {
        CALayer *ring = _siriRings[i];
        [ring removeAllAnimations];
        CALayer *wrap = ring.mask;
        [wrap removeAllAnimations];
        CALayer *band = wrap.sublayers.firstObject;
        [band removeAllAnimations];
        [band.mask removeAllAnimations];
        for (CALayer *sub in ring.sublayers) [sub removeAllAnimations];
        if (i < _siriGrads.count) [_siriGrads[i] removeAllAnimations];
    }
}

- (void)hideSiriGlow {
    if (_siriRoot == nil) return;
    [self removeAllSiriAnimations];
    _siriRoot.hidden = YES;
}

/// 单圈动画：
///   1) 圆锥渐变整体旋转 → 色相绕屏流动
///   2) 渐变层椭圆游走 → 光心漂移，色块分布不规则（液态感）
///   3) 透明度关键帧呼吸（非正弦：吸气陡、呼气缓，叠 1.7 倍频小起伏）
///   4) lapDuration > 0：dash 门控描边相位沿边框匀速滚动 → 亮弧跑马灯（随机起始相位，不同弧长/速度/方向）
/// 光带 alpha 渐变本身是固定共用的 SDF 遮罩（贴边 1 → 向内连续到 0），不再逐圈改线宽/阴影半径。
- (void)animateSiriRing:(CALayer *)ring
               gradient:(CAGradientLayer *)grad
           spinDuration:(CGFloat)spinDuration
              clockwise:(BOOL)clockwise
                 wobble:(CGFloat)wobble
           breathPeriod:(CGFloat)period
              breathMin:(CGFloat)breathMin
              breathMax:(CGFloat)breathMax
            lapDuration:(CGFloat)lapDuration {
    if (grad == nil || ring == nil || period <= 0.0) return;
    [grad removeAllAnimations];
    [ring removeAllAnimations];
    CALayer *wrap = ring.mask;
    [wrap removeAllAnimations];
    CAShapeLayer *gate = [self siriGateForRing:ring];
    [gate removeAllAnimations];

    // 1) 色相绕屏流动
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:BMStr("transform.rotation.z")];
    spin.fromValue = @(0.0);
    spin.toValue = @(clockwise ? (-2.0 * M_PI) : (2.0 * M_PI));
    spin.duration = spinDuration;
    spin.repeatCount = HUGE_VALF;
    spin.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    spin.removedOnCompletion = NO;
    [grad addAnimation:spin forKey:BMStr("siriSpin")];

    // 2) 光心游走：椭圆 + 前后摆，色块分布不规则晃动
    CGPoint c = grad.position;
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    if (!isfinite(side) || side < 10.0) side = 390.0;
    CGFloat amp = wobble * side;
    CAKeyframeAnimation *wander = [CAKeyframeAnimation animationWithKeyPath:BMStr("position")];
    wander.values = @[
        [NSValue valueWithCGPoint:c],
        [NSValue valueWithCGPoint:CGPointMake(c.x + amp, c.y + amp * 0.6)],
        [NSValue valueWithCGPoint:CGPointMake(c.x - amp * 0.55, c.y + amp)],
        [NSValue valueWithCGPoint:CGPointMake(c.x - amp, c.y - amp * 0.55)],
        [NSValue valueWithCGPoint:CGPointMake(c.x + amp * 0.6, c.y - amp * 0.85)],
        [NSValue valueWithCGPoint:CGPointMake(c.x + amp * 0.15, c.y + amp * 0.3)],
        [NSValue valueWithCGPoint:c]
    ];
    wander.duration = spinDuration * 0.72;
    wander.repeatCount = HUGE_VALF;
    wander.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    wander.removedOnCompletion = NO;
    [grad addAnimation:wander forKey:BMStr("siriWander")];

    // 3) 亮度呼吸（非正弦关键帧）
    static const NSUInteger kSamples = 28;
    NSArray<NSNumber *> *times = BMUniformTimes(kSamples);
    NSArray<NSNumber *> *opacityVals = BMSiriBreathValues(breathMin, breathMax, kSamples, 0.0, 0.05);
    CAKeyframeAnimation *breath = [CAKeyframeAnimation animationWithKeyPath:BMStr("opacity")];
    breath.values = opacityVals;
    breath.keyTimes = times;
    breath.duration = period;
    breath.repeatCount = HUGE_VALF;
    breath.calculationMode = kCAAnimationLinear;
    breath.removedOnCompletion = NO;
    [ring addAnimation:breath forKey:BMStr("siriBreath")];

    // 4) 亮弧跑动：dash 门控相位匀速滚过整圈周长；每段弧随机起始相位，多段不同速不对齐
    if (lapDuration > 0.0 && gate != nil) {
        CGFloat perimeter = [self perimeter];
        if (isfinite(perimeter) && perimeter > 1.0 && gate.lineDashPattern.count >= 2) {
            CGFloat start = ((CGFloat)arc4random_uniform(10000) / 10000.0) * perimeter;
            CGFloat delta = clockwise ? perimeter : -perimeter;
            CABasicAnimation *dash = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
            dash.fromValue = @(start);
            dash.toValue = @(start + delta);
            dash.duration = lapDuration;
            dash.repeatCount = HUGE_VALF;
            dash.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
            dash.removedOnCompletion = NO;
            [gate addAnimation:dash forKey:BMStr("siriDashScroll")];
        }
    }
}

/// 来消息瞬间的「爆发」包络：容器整体瞬间放大再指数回落（线宽与亮度一起 pop），
/// 配合透明度快速涨满，像 Siri 被唤醒时先「亮一下」再进入稳态呼吸。
- (void)playSiriPop {
    if (_siriRoot == nil) return;
    [_siriRoot removeAnimationForKey:BMStr("siriPopScale")];
    [_siriRoot removeAnimationForKey:BMStr("siriPopAlpha")];

    CAKeyframeAnimation *scale = [CAKeyframeAnimation animationWithKeyPath:BMStr("transform.scale")];
    scale.values = @[ @(1.06), @(1.045), @(1.028), @(1.012), @(1.004), @(1.0) ];
    scale.keyTimes = @[ @(0.0), @(0.10), @(0.24), @(0.44), @(0.68), @(1.0) ];
    scale.duration = 0.95;
    scale.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    scale.removedOnCompletion = NO;
    [_siriRoot addAnimation:scale forKey:BMStr("siriPopScale")];

    CAKeyframeAnimation *alpha = [CAKeyframeAnimation animationWithKeyPath:BMStr("opacity")];
    alpha.values = @[ @(0.15), @(0.80), @(1.0), @(1.0) ];
    alpha.keyTimes = @[ @(0.0), @(0.28), @(0.62), @(1.0) ];
    alpha.duration = 0.55;
    alpha.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    alpha.removedOnCompletion = NO;
    [_siriRoot addAnimation:alpha forKey:BMStr("siriPopAlpha")];
}

- (void)startSiriAnimations {
    if (_siriRoot == nil || _siriRoot.hidden) return;
    if (_siriRings.count < kBMSiriRingCount || _siriGrads.count < kBMSiriRingCount) return;
    [self applySiriDashPatterns];

    // 底圈柔光：整圈连续渐变，慢转 + 柔和呼吸（铺底，避免只有几段亮弧时边框空档太硬）
    [self animateSiriRing:_siriRings[0] gradient:_siriGrads[0]
             spinDuration:19.0 clockwise:YES wobble:0.045
             breathPeriod:4.0 breathMin:0.56 breathMax:1.0
              lapDuration:0.0];
    // 亮弧 A：主灯带，占 38% 周长，顺时针 3.2s 一圈
    [self animateSiriRing:_siriRings[1] gradient:_siriGrads[1]
             spinDuration:10.0 clockwise:YES wobble:0.035
             breathPeriod:2.4 breathMin:0.62 breathMax:1.0
              lapDuration:3.2];
    // 亮弧 B：占 28%，逆时针 4.4s 一圈，与主弧对向交汇
    [self animateSiriRing:_siriRings[2] gradient:_siriGrads[2]
             spinDuration:13.0 clockwise:NO wobble:0.055
             breathPeriod:2.9 breathMin:0.58 breathMax:1.0
              lapDuration:4.4];
    // 亮弧 C：细快弧，占 20%，顺时针 2.3s 一圈
    [self animateSiriRing:_siriRings[3] gradient:_siriGrads[3]
             spinDuration:8.0 clockwise:YES wobble:0.030
             breathPeriod:1.9 breathMin:0.66 breathMax:1.0
              lapDuration:2.3];
    // 0.4.50 方案 B：两团慢速对向漂移的色池（光心大摆幅游走 + 低透明度呼吸），
    // 与圆锥渐变叠加后形成多处色彩互相融汇的液态感（纯 CoreAnimation，GPU 插值，无逐帧 CPU）
    [self animateSiriRing:_siriRings[4] gradient:_siriGrads[4]
             spinDuration:16.0 clockwise:NO wobble:0.120
             breathPeriod:3.4 breathMin:0.24 breathMax:0.52
              lapDuration:0.0];
    [self animateSiriRing:_siriRings[5] gradient:_siriGrads[5]
             spinDuration:22.0 clockwise:YES wobble:0.150
             breathPeriod:4.6 breathMin:0.20 breathMax:0.46
              lapDuration:0.0];
    [self playSiriPop];
}

/// 追光流星：单颗灯珠（约 14.4pt）+ 剩余周长作间隙，沿边框循环滚动
- (void)applyMeteorDash {
    if (_cachedMode != 12) {
        _strokeLayer.lineDashPattern = nil;
        return;
    }
    CGFloat perimeter = [self perimeter];
    CGFloat bead = 14.4;
    CGFloat gap = MAX(2.0, perimeter - bead);
    _strokeLayer.lineDashPattern = @[ @(bead), @(gap) ];
}

- (void)restartAnimations {
    _paused = NO;
    [_maskLayer removeAllAnimations];
    [_strokeLayer removeAllAnimations];
    [self removeAllSiriAnimations];

    if (_cachedMode == 11 && !_cachedForceFlash) {
        // 来消息灯效：Siri 跑马灯（底圈柔光 + 三段亮弧独立动画，不走描边虚线与换色）
        _strokeLayer.lineDashPattern = nil;
        if (_siriRoot != nil && !_siriRoot.hidden) [self startSiriAnimations];
        return;
    }

    [self applyMeteorDash];

    // 低电量红色快闪：透明度急促起伏
    if (_cachedForceFlash) {
        CABasicAnimation *flash = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
        flash.fromValue = @(0.1);
        flash.toValue = @(1.0);
        flash.duration = 0.35;
        flash.repeatCount = HUGE_VALF;
        flash.autoreverses = YES;
        flash.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        flash.removedOnCompletion = NO;
        [_strokeLayer addAnimation:flash forKey:BMStr("breath")];
        return;
    }

    if (_cachedMode != 12) return;

    CGFloat perimeter = [self perimeter];
    if (perimeter <= 0.0) return;

    _strokeLayer.strokeStart = 0.0;
    _strokeLayer.strokeEnd = 1.0;

    // 单珠滚动：速度 0 → 10s 一圈（慢），速度 1 → 1.6s 一圈（快）
    CGFloat scrollDuration = 10.0 - _cachedSpeed * 8.4;
    CGFloat phase = _cachedDirection == 1 ? perimeter : -perimeter;
    // 随机起跑位置：每次回到主屏 / 来消息后恢复都重新抽，不再固定从左上角出发
    CGFloat startOffset = ((CGFloat)arc4random_uniform(10000) / 10000.0) * perimeter;
    CABasicAnimation *scroll = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
    scroll.fromValue = @(startOffset);
    scroll.toValue = @(startOffset + phase);
    scroll.duration = scrollDuration;
    scroll.repeatCount = HUGE_VALF;
    scroll.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    scroll.removedOnCompletion = NO;
    [_strokeLayer addAnimation:scroll forKey:BMStr("scroll")];

    // 七色循环换色：速度 0 → 7s 一圈，速度 1 → 2s 一圈
    NSArray<UIColor *> *rainbow = BMRainbowPalette();
    NSMutableArray<id> *cgColors = [NSMutableArray array];
    for (UIColor *c in rainbow) [cgColors addObject:(id)c.CGColor];
    [cgColors addObject:(id)[rainbow[0] CGColor]];
    CAKeyframeAnimation *hue = [CAKeyframeAnimation animationWithKeyPath:BMStr("strokeColor")];
    hue.values = cgColors;
    hue.duration = 7.0 - _cachedSpeed * 5.0;
    hue.repeatCount = HUGE_VALF;
    hue.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    hue.removedOnCompletion = NO;
    [_strokeLayer addAnimation:hue forKey:BMStr("hueCycle")];
}

/// 停掉全部正在跑的动画（隐藏 / 离屏前调用，避免后台空转）；视图保留不销毁
- (void)pauseAnimations {
    _paused = YES;
    [_maskLayer removeAllAnimations];
    [_strokeLayer removeAllAnimations];
    [self removeAllSiriAnimations];
}

@end

#pragma mark - 灵动岛环（复用边框视图的灯效，只换成胶囊几何）

@interface BMIslandView : BMBorderView
@end

@implementation BMIslandView

/// 岛环的 frame 由管理器按灵动岛位置设定，绝不能被父类「铺满宿主」的逻辑改掉
- (void)layoutSubviews {
    [self rebuildPath];
}

/// 岛环的几何由管理器给定的 frame 决定：自身 bounds 就是「岛 + 间隙 + 半个线宽」的外扩框，
/// 所以不吃离屏边距、不吃顶部避让、不做整体缩放，圆角固定为半高（胶囊）。
- (CGFloat)currentEdgeInset {
    return 0.0;
}

- (CGFloat)currentTopInset {
    return 0.0;
}

/// 岛环是闭合胶囊，不做刘海凹口
- (BOOL)notchWrapActive {
    return NO;
}

- (CGRect)computeLayoutRectWithRadius:(CGFloat *)radiusOut width:(CGFloat *)widthOut {
    CGFloat width = [self currentLineWidth];
    if (!isfinite(width) || width < 1.0) width = 1.0;
    if (width > 12.0) width = 12.0;

    CGRect rect = CGRectInset(self.bounds, width / 2.0, width / 2.0);
    if (rect.size.width < 8.0 || rect.size.height < 4.0) {
        rect = CGRectMake(0, 0, 8, 4);
    }
    CGFloat r = rect.size.height / 2.0;
    // 硬约束：2r 不得大于短边，避免 CGPathAddRoundedRect 断言
    r = MIN(r, MIN(rect.size.width, rect.size.height) / 2.0);
    if (!isfinite(r) || r < 0.0) r = 0.0;

    if (radiusOut) *radiusOut = r;
    if (widthOut) *widthOut = width;
    return rect;
}

/// 胶囊周长：两条直边 + 一整圈（两个半圆）
- (CGFloat)perimeter {
    CGFloat width = 0.0;
    CGRect rect = [self computeLayoutRectWithRadius:NULL width:&width];
    CGFloat r = rect.size.height / 2.0;
    CGFloat straight = MAX(0.0, rect.size.width - 2.0 * r);
    return 2.0 * straight + 2.0 * (CGFloat)M_PI * r;
}

/// 岛环 Siri 光晕沿胶囊边缘向外淡出（岛内是挖孔不可见区域）
- (BOOL)siriBandFadesOutward {
    return YES;
}

- (CGRect)siriBandEdgeRectWithRadius:(CGFloat *)radiusOut {
    return [self computeLayoutRectWithRadius:radiusOut width:NULL];
}

@end

// ============================================================================
// 叠加窗口：独立高阶层级（level 10000），主屏 / 锁屏 / 前台 App 之上都能显示
// 触摸穿透（三保险，任何一层都不接触摸）：
//   1) `_ignoresHitTest` 返回 YES：UIKit / 窗口服务在派发前直接跳过本窗口 ——
//      这是跨进程穿透的关键（SpringBoard 顶层窗若只靠 hitTest 返回 nil，事件会在这里丢失，
//      到不了下方前台 App 的窗口，表现为来通知灯效时整个屏幕点不动）
//   2) hitTest 恒返回 nil、pointInside 恒返回 NO
//   3) window / rootVC.view / 内容视图全部 userInteractionEnabled = NO
// ============================================================================
@interface BMOverlayWindow : UIWindow
@end

@implementation BMOverlayWindow

+ (BOOL)_isSystemWindow {
    return YES;
}

- (BOOL)_ignoresHitTest {
    return YES;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    return nil;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return NO;
}

- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)_canBecomeKeyWindow { return NO; }
- (BOOL)_canAffectStatusBarAppearance { return NO; }
// 与已验证的 SpringBoard 悬浮窗一致：安全窗口，锁屏上也能显示
+ (BOOL)_isSecure { return YES; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }

@end

// 仅用于编译期声明私有状态方法，运行时通过 Logos %hook 精确挂载
@interface SBDeviceApplicationSceneHandle : NSObject
- (BOOL)isEffectivelyForeground;
@end

@interface BMManager : NSObject

+ (instancetype)shared;
- (void)start;
- (void)onNotificationReceived;
- (void)onTestNotify;
- (void)onLockStateChanged:(NSNumber *)locked;
- (void)onSceneForegroundUpdate:(NSArray *)info;
- (void)onHomeAppeared;
- (void)onBatteryChangedOnMain;
- (void)onPrefsChangedOnMain;

@end

@interface BMManager () {
    BMOverlayWindow *_overlayWindow;
    BMBorderView *_borderView;
    BMIslandView *_islandView;
    NSTimer *_notifyTimer;
    NSTimer *_bootTimer;
    BOOL _started;
    BOOL _sbReady;
    BOOL _locked;
    BOOL _inForegroundApp;
    BOOL _lowPower;
    BOOL _notifyActive;
    __weak id _fgSceneHandle;
    NSTimer *_fgVerifyTimer;
}
- (void)hideBorder;
- (void)hideIsland;
- (void)hideOverlay;
@end

static void BMTestNotifyCallback(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                 const void *object, CFDictionaryRef userInfo) {
    BMManager *mgr = (__bridge BMManager *)observer;
    [mgr performSelectorOnMainThread:BMSel("onTestNotify") withObject:nil waitUntilDone:NO];
}

static void BMPrefsNotifyCallback(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                  const void *object, CFDictionaryRef userInfo) {
    BMManager *mgr = (__bridge BMManager *)observer;
    [mgr performSelectorOnMainThread:BMSel("onPrefsChangedOnMain") withObject:nil waitUntilDone:NO];
}

/// 查询系统真实前台 App 场景数：
///   SBSceneManagerCoordinator.mainDisplaySceneManager.externalForegroundApplicationSceneHandles.count
/// 分屏 / 浮窗时两个 App 同时在前台 → 2；只退出其中一个（回到另一个 App）→ 仍为 1；
/// 真正回到主屏 / 锁屏 → 0。查询不可用返回 -1，调用方回退到事件推断。
static NSInteger BMCountExternalForegroundAppScenes(void) {
    NSInteger count = -1;
    @try {
        Class coord = NSClassFromString(BMStr("SBSceneManagerCoordinator"));
        SEL mainSel = BMSel("mainDisplaySceneManager");
        if (coord == nil || ![coord respondsToSelector:mainSel]) return -1;
        IMP mainImp = [coord methodForSelector:mainSel];
        if (mainImp == NULL) return -1;
        id (*mainFn)(id, SEL) = (id (*)(id, SEL))mainImp;
        id mgr = mainFn((id)coord, mainSel);
        if (mgr == nil) return -1;
        SEL fgSel = BMSel("externalForegroundApplicationSceneHandles");
        if (![mgr respondsToSelector:fgSel]) return -1;
        IMP fgImp = [mgr methodForSelector:fgSel];
        if (fgImp == NULL) return -1;
        id (*fgFn)(id, SEL) = (id (*)(id, SEL))fgImp;
        id handles = fgFn(mgr, fgSel);
        if (handles == nil) return 0;
        SEL cntSel = BMSel("count");
        if (![handles respondsToSelector:cntSel]) return -1;
        IMP cntImp = [handles methodForSelector:cntSel];
        if (cntImp == NULL) return -1;
        NSUInteger (*cntFn)(id, SEL) = (NSUInteger (*)(id, SEL))cntImp;
        NSUInteger n = cntFn(handles, cntSel);
        if (n > 1000) return -1;
        count = (NSInteger)n;
    } @catch (id e) {
        count = -1;
    }
    return count;
}

@implementation BMManager

+ (instancetype)shared {
    static BMManager *instance = nil;
    if (instance == nil) {
        instance = [[BMManager alloc] init];
    }
    return instance;
}

- (void)start {
    if (_started) return;
    _started = YES;

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    // 电量 / 低电量红闪（事件驱动，无轮询）
    [nc addObserver:self
           selector:BMSel("onBatteryChanged:")
               name:UIDeviceBatteryStateDidChangeNotification
             object:nil];
    [nc addObserver:self
           selector:BMSel("onBatteryChanged:")
               name:UIDeviceBatteryLevelDidChangeNotification
             object:nil];
    // 偏好变更即时刷新（事件驱动，无轮询）
    [nc addObserver:self
           selector:BMSel("onPrefsChanged:")
               name:NSUserDefaultsDidChangeNotification
             object:nil];

    // 设置页「试一下通知灯效」：Darwin 通知事件直达
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    BMTestNotifyCallback,
                                    (__bridge CFStringRef)BMStr("com.jiboteng.bordermarquee.test"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    // 设置页修改任意项后发出的跨进程事件：即时刷新，不靠 NSUserDefaults 本地通知
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    BMPrefsNotifyCallback,
                                    (__bridge CFStringRef)BMStr("com.jiboteng.bordermarquee.prefs"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);

    // 一次性启动探针：等 SpringBoard 就绪后读初态并首次评估（只触发一次，不是轮询）
    _bootTimer = [NSTimer timerWithTimeInterval:2.5
                                         target:self
                                       selector:BMSel("bootProbe:")
                                       userInfo:nil
                                        repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:_bootTimer forMode:NSRunLoopCommonModes];
}

- (void)bootProbe:(NSTimer *)timer {
    _bootTimer = nil;
    @try {
        Class cls = NSClassFromString(BMStr("SBLockScreenManager"));
        Method sm = cls ? class_getClassMethod(cls, BMSel("sharedInstance")) : NULL;
        if (sm) {
            id (*sharedImp)(id, SEL) = (id (*)(id, SEL))method_getImplementation(sm);
            id lockMgr = sharedImp((id)cls, BMSel("sharedInstance"));
            Method lm = lockMgr ? class_getInstanceMethod(object_getClass(lockMgr), BMSel("isUILocked")) : NULL;
            if (lm) {
                BOOL (*lockedImp)(id, SEL) = (BOOL (*)(id, SEL))method_getImplementation(lm);
                _locked = lockedImp(lockMgr, BMSel("isUILocked"));
            }
        }
    } @catch (id e) {
    }
    [self refreshBattery];
    _sbReady = YES;
    [self evaluateVisibility];
}

- (void)refreshBattery {
    UIDevice *device = [UIDevice currentDevice];
    if (!device.batteryMonitoringEnabled) {
        device.batteryMonitoringEnabled = YES;
    }
    _lowPower = (device.batteryLevel > 0.0 && device.batteryLevel <= 0.20);
}

- (void)onBatteryChanged:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:BMSel("onBatteryChangedOnMain") withObject:nil waitUntilDone:NO];
        return;
    }
    [self onBatteryChangedOnMain];
}

- (void)onBatteryChangedOnMain {
    [self refreshBattery];
    [self evaluateVisibility];
}

- (void)onPrefsChanged:(NSNotification *)note {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:BMSel("onPrefsChangedOnMain") withObject:nil waitUntilDone:NO];
        return;
    }
    [self onPrefsChangedOnMain];
}

- (void)onPrefsChangedOnMain {
    // 跨进程偏好变更：先丢掉旧 NSUserDefaults 缓存重新同步，否则拖完滑块仍是旧值（“调了没用”）
    [BMPrefs reloadDefaults];
    // 实际是否有配置变化由 configChanged 精确判断，不再强制全量重建
    [self evaluateVisibility];
}

// ---------- 精确事件入口 ----------

/// 通知入库总口：锁屏 / 桌面 / App 内所有新通知都会经过 BBServer _addBulletin:（后台线程回调）
- (void)onNotificationReceived {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:BMSel("onNotificationReceived") withObject:nil waitUntilDone:NO];
        return;
    }
    [self flashForNotification];
}

- (void)onTestNotify {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:BMSel("onTestNotify") withObject:nil waitUntilDone:NO];
        return;
    }
    [BMPrefs reloadDefaults];
    [self flashForNotification];
}

/// 锁屏状态变化：SBLockScreenManager _reallySetUILocked:
- (void)onLockStateChanged:(NSNumber *)locked {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:BMSel("onLockStateChanged:") withObject:locked waitUntilDone:NO];
        return;
    }
    BOOL v = [locked boolValue];
    if (_locked == v) return;
    _locked = v;
    BMDebugLog(BMStr("lock state %d"), v);
    [self evaluateVisibility];
}

/// 前台 App 切换：SBDeviceApplicationSceneHandle client settings 更新回调。
/// 事件只作触发信号，真实是否在 App 内以系统前台场景集合为准（查询不可用时才退回事件推断）：
/// 分屏里关掉其中一个 App 回到另一个 App 时，前台场景集合仍非空 → 保持 App 内，不会误判回主屏。
- (void)onSceneForegroundUpdate:(NSArray *)info {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:BMSel("onSceneForegroundUpdate:") withObject:info waitUntilDone:NO];
        return;
    }
    if (info.count < 2) return;
    BOOL fg = [info[0] boolValue];
    id handle = (info[1] == [NSNull null]) ? nil : info[1];

    NSInteger fgCount = BMCountExternalForegroundAppScenes();
    if (fgCount >= 0) {
        if (!fg) {
            if (fgCount > 0) {
                // 仍有其它前台 App 场景（分屏关闭其一 / App 间切换）：保持在 App 内
                [self cancelForegroundVerify];
                if (_fgSceneHandle == handle) _fgSceneHandle = nil;
                return;
            }
            // 场景集合暂时为空：推迟 0.25s 再确认，避开 App 切换瞬间的空窗
            [self scheduleForegroundVerify];
            return;
        }
        _fgSceneHandle = handle;
        if (_inForegroundApp) {
            // 已在 App 内：不取消已排队的「回主屏复核」。
            // 退出 App 瞬间若残留一条 fg=YES 事件，原先会 cancel 复核导致一直卡在 App 内态，
            // 直到下一个无关事件才恢复显示（回主屏后追光流星晚几秒才出现）。
            return;
        }
        [self cancelForegroundVerify];
        _inForegroundApp = YES;
        BMDebugLog(BMStr("fg app 1 (fgScenes=%ld event=1)"), (long)fgCount);
        [self evaluateVisibility];
        return;
    }

    // 查询接口不可用：退回纯事件推断
    if (fg) {
        _fgSceneHandle = handle;
        if (_inForegroundApp) return;
        _inForegroundApp = YES;
    } else {
        // 只认当前前台 scene 的后台回调，忽略其他后台 App scene 的噪音
        if (handle == nil || handle != _fgSceneHandle) return;
        _fgSceneHandle = nil;
        if (!_inForegroundApp) return;
        _inForegroundApp = NO;
    }
    BMDebugLog(BMStr("foreground app %d (fallback)"), fg);
    [self evaluateVisibility];
}

- (void)cancelForegroundVerify {
    if (_fgVerifyTimer) {
        [_fgVerifyTimer invalidate];
        _fgVerifyTimer = nil;
    }
}

- (void)scheduleForegroundVerify {
    if (_fgVerifyTimer) return;   // 已有复核排队：不重置计时，避免被重复事件不断推迟
    _fgVerifyTimer = [NSTimer timerWithTimeInterval:0.25
                                             target:self
                                           selector:BMSel("verifyForegroundTimeout:")
                                           userInfo:nil
                                            repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:_fgVerifyTimer forMode:NSRunLoopCommonModes];
}

- (void)verifyForegroundTimeout:(NSTimer *)timer {
    if (timer != _fgVerifyTimer) return;
    _fgVerifyTimer = nil;
    NSInteger fgCount = BMCountExternalForegroundAppScenes();
    if (fgCount < 0) return;
    BOOL inApp = (fgCount > 0);
    if (inApp == _inForegroundApp) return;
    _inForegroundApp = inApp;
    if (!inApp) _fgSceneHandle = nil;
    BMDebugLog(BMStr("fg verify %d (fgScenes=%ld)"), inApp, (long)fgCount);
    [self evaluateVisibility];
}

/// 回到主屏（桌面控制器重新出现）：先核对前台场景集合。
/// 分屏关闭后回到原 App 时该回调也会出现，但前台场景集合仍非空 → 仍算 App 内，不显示追光流星。
- (void)onHomeAppeared {
    if (![NSThread isMainThread]) {
        [self performSelectorOnMainThread:BMSel("onHomeAppeared") withObject:nil waitUntilDone:NO];
        return;
    }
    if (!_sbReady) {
        _fgSceneHandle = nil;
        _inForegroundApp = NO;
        return;
    }
    NSInteger fgCount = BMCountExternalForegroundAppScenes();
    if (fgCount >= 0) {
        if (fgCount > 0) {
            [self cancelForegroundVerify];
            if (!_inForegroundApp) {
                _inForegroundApp = YES;
                BMDebugLog(BMStr("home appeared but fgScenes=%ld, keep in app"), (long)fgCount);
                [self evaluateVisibility];
            }
            return;
        }
        // 主屏确实在前台：短延时确认一次，避开与场景回调的先后抖动
        [self scheduleForegroundVerify];
        return;
    }
    BOOL changed = (_inForegroundApp || _fgSceneHandle != nil);
    _fgSceneHandle = nil;
    _inForegroundApp = NO;
    if (changed) BMDebugLog(BMStr("home appeared (fallback)"));
    [self evaluateVisibility];
}

- (void)flashForNotification {
    if (!_sbReady) return;
    if (![BMPrefs boolKey:BMNotifyFlash default:YES]) return;
    double seconds = [BMPrefs doubleKey:kBMNotifySeconds default:8.0];
    if (!isfinite(seconds) || seconds < 1.0) seconds = 1.0;
    if (seconds > 15.0) seconds = 15.0;
    if (_notifyTimer) {
        [_notifyTimer invalidate];
        _notifyTimer = nil;
    }
    _notifyActive = YES;
    _notifyTimer = [NSTimer timerWithTimeInterval:seconds
                                           target:self
                                         selector:BMSel("notifyTimeout:")
                                         userInfo:nil
                                          repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:_notifyTimer forMode:NSRunLoopCommonModes];
    BMDebugLog(BMStr("notify start %.1fs (inApp=%d locked=%d)"), seconds, _inForegroundApp, _locked);
    [self evaluateVisibility];
}

- (void)notifyTimeout:(NSTimer *)timer {
    if (timer != _notifyTimer) return;
    _notifyTimer = nil;
    _notifyActive = NO;
    BMDebugLog(BMStr("notify end (inApp=%d locked=%d)"), _inForegroundApp, _locked);
    [self evaluateVisibility];
}

/// 当前是否处于夜间定时熄灭时段（支持跨零点）
- (BOOL)isNightTime {
    if (![BMPrefs boolKey:kBMNightEnabled default:NO]) return NO;
    double start = [BMPrefs doubleKey:kBMNightStart default:23.0];
    double end = [BMPrefs doubleKey:kBMNightEnd default:7.0];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *c = [cal components:NSCalendarUnitHour fromDate:[NSDate date]];
    double hour = (double)c.hour;
    if (start <= end) {
        return (hour >= start && hour < end);
    }
    return (hour >= start || hour < end);
}

// ---------- 独立叠加窗口 ----------

- (UIWindowScene *)mainWindowScene {
    UIWindowScene *fallback = nil;
    @try {
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)s;
            if (ws.screen == [UIScreen mainScreen]) return ws;
            if (!fallback) fallback = ws;
        }
    } @catch (id e) {
    }
    return fallback;
}

- (BMOverlayWindow *)overlayWindowIfNeeded {
    if (_overlayWindow && _overlayWindow.windowScene) return _overlayWindow;
    _overlayWindow = nil;
    UIWindowScene *scene = [self mainWindowScene];
    if (!scene) return nil;

    BMOverlayWindow *w = [[BMOverlayWindow alloc] initWithWindowScene:scene];
    w.frame = scene.coordinateSpace.bounds;
    w.windowLevel = 10000.0;
    w.backgroundColor = [UIColor clearColor];
    w.opaque = NO;
    w.userInteractionEnabled = NO;

    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.frame = w.bounds;
    vc.view.userInteractionEnabled = NO;
    vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    w.rootViewController = vc;
    w.hidden = YES;
    _overlayWindow = w;
    BMDebugLog(BMStr("overlay window created"));
    return w;
}

- (void)ensureOverlayAttached {
    BMOverlayWindow *win = [self overlayWindowIfNeeded];
    if (!win) return;
    UIView *host = win.rootViewController.view ?: (UIView *)win;

    if (!_borderView) {
        _borderView = [[BMBorderView alloc] initWithFrame:host.bounds];
        _borderView.userInteractionEnabled = NO;
        _borderView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        BMDebugLog(BMStr("overlay attached to window"));
    }
    if (_borderView.superview != host) {
        [host addSubview:_borderView];
    }
    if (!CGRectEqualToRect(_borderView.frame, host.bounds)) {
        _borderView.frame = host.bounds;
    }
    [host bringSubviewToFront:_borderView];
    win.hidden = NO;
}

/// 灵动岛环：只有灵动岛机型（竖屏、顶部安全区 ≥ 55）才挂；
/// 几何用「屏宽等比」推算岛体尺寸，再外扩间隙与半个线宽作为视图框。
- (CGRect)islandFrameInWindow:(UIWindow *)win lineWidth:(CGFloat)width {
    if (!win) return CGRectZero;
    CGRect b = win.bounds;
    if (b.size.width <= 0.0 || b.size.height <= 0.0) return CGRectZero;
    if (b.size.width > b.size.height) return CGRectZero;   // 横屏不画
    CGFloat top = BMTopSafeAreaIn(win);
    if (!isfinite(top) || top < 55.0) return CGRectZero;   // 刘海 47 / 无刘海 20 一律不画

    CGFloat scale = b.size.width / 393.0;                  // 以 iPhone 14 Pro 为基准
    CGFloat isc = [BMPrefs doubleKey:BMIslandScale default:1.0];
    if (!isfinite(isc) || isc <= 0.0) isc = 1.0;
    if (isc < 0.7) isc = 0.7;
    if (isc > 1.5) isc = 1.5;
    CGFloat islandW = 126.0 * scale * isc;
    CGFloat islandH = 37.3 * scale * isc;
    CGFloat islandY = 11.0 * scale;

    CGFloat gap = 2.0; // 灯带离岛边缘的固定间隙（pt）
    CGFloat dx = [BMPrefs doubleKey:BMIslandOffsetX default:0.0];
    if (!isfinite(dx)) dx = 0.0;
    if (dx < -40.0) dx = -40.0;
    if (dx > 40.0) dx = 40.0;
    CGFloat dy = [BMPrefs doubleKey:BMIslandOffsetY default:0.0];
    if (!isfinite(dy)) dy = 0.0;
    if (dy < -10.0) dy = -10.0;
    if (dy > 10.0) dy = 10.0;

    CGFloat pad = gap + width / 2.0;
    CGRect f = CGRectMake((b.size.width - islandW) / 2.0 + dx - pad,
                          islandY + dy - pad,
                          islandW + pad * 2.0,
                          islandH + pad * 2.0);
    // 顶边不得越过屏幕，避免环被窗口裁掉一半
    if (f.origin.y < 0.0) f.origin.y = 0.0;
    if (!isfinite(f.size.width) || f.size.width < 8.0) return CGRectZero;
    return f;
}

/// 岛环挂载：显示规则与主灯带一致（主屏/锁屏常显，App 内隐藏，来消息跟着切 Siri 跑马灯）。
/// 隐藏只停动画 + hidden，保留视图与图层，下次显示直接复用
- (void)syncIslandOverlay:(BOOL)show win:(BMOverlayWindow *)win {
    UIView *host = win.rootViewController.view ?: (UIView *)win;
    if (!show || !win || !host) {
        [self hideIsland];
        return;
    }
    if (!_islandView) {
        _islandView = [[BMIslandView alloc] initWithFrame:CGRectZero];
        _islandView.userInteractionEnabled = NO;
    }
    CGFloat width = [_islandView currentLineWidth];
    CGRect f = [self islandFrameInWindow:win lineWidth:width];
    if (CGRectIsEmpty(f)) {
        [self hideIsland];
        return;
    }
    if (_islandView.superview != host) {
        [host addSubview:_islandView];
    }
    if (!CGRectEqualToRect(_islandView.frame, f)) {
        _islandView.frame = f;
    }
    [host bringSubviewToFront:_islandView];
    _islandView.hidden = NO;
}

/// 隐藏主灯带：停动画 + hidden，视图 / 图层 / 路径 / SDF 遮罩全部保留，下次显示复用，不再重建
- (void)hideBorder {
    if (_borderView) {
        [_borderView pauseAnimations];
        _borderView.hidden = YES;
    }
}

/// 隐藏灵动岛环：同上，保留视图
- (void)hideIsland {
    if (_islandView) {
        [_islandView pauseAnimations];
        _islandView.hidden = YES;
    }
}

/// 隐藏整个叠加层（App 内 / 夜间熄灯 / 关闭插件）：只暂停并隐藏窗口，不销毁任何对象
- (void)hideOverlay {
    [self hideBorder];
    [self hideIsland];
    if (_overlayWindow) {
        _overlayWindow.hidden = YES;
    }
}

- (void)evaluateVisibility {
    if (!_sbReady) return;
    BOOL enabled = [BMPrefs boolKey:kBMEnabled default:YES];
    BOOL nightOff = [self isNightTime];   // 夜间整圈关闭

    // 固定显示规则：主屏 / 锁屏常显追光流星；前台 App 隐藏；来消息瞬间任何界面都亮 Siri 流光
    BOOL baseShow = (_locked || !_inForegroundApp);
    BOOL show = enabled && !nightOff && (_notifyActive || baseShow);
    BOOL lowFlash = [BMPrefs boolKey:kBMLowPowerFlash default:YES] && _lowPower;

    if (!show) {
        [self hideOverlay];
        return;
    }
    BMOverlayWindow *win = [self overlayWindowIfNeeded];
    if (!win) return;

    [self ensureOverlayAttached];

    if (_borderView) {
        _borderView.forceFlash = lowFlash && !_notifyActive;   // 来消息流光优先于低电量红闪
        _borderView.notifyActive = _notifyActive;             // 11 Siri 流光 / 12 追光流星
        if ([_borderView configChanged]) {
            [_borderView reloadConfig];
        } else {
            [_borderView syncModeIfNeeded];
        }
        _borderView.hidden = NO;
    }

    BOOL islandOn = [BMPrefs boolKey:BMIslandEnabled default:NO];
    [self syncIslandOverlay:islandOn win:win];
    if (islandOn && _islandView) {
        _islandView.forceFlash = lowFlash && !_notifyActive;
        _islandView.notifyActive = _notifyActive;
        if ([_islandView configChanged]) {
            [_islandView reloadConfig];
        } else {
            [_islandView syncModeIfNeeded];
        }
        _islandView.hidden = NO;
    }
}

@end

#pragma mark - 精确命中 hooks

/// 任意通知入库总口：锁屏通知、桌面通知、App 内横幅全部经过这里
%hook BBServer
- (void)_addBulletin:(id)bulletin {
    %orig;
    @try {
        [[BMManager shared] onNotificationReceived];
    } @catch (id e) {}
}
%end

/// 锁屏 / 解锁状态变化
%hook SBLockScreenManager
- (void)_reallySetUILocked:(BOOL)locked {
    %orig;
    @try {
        [[BMManager shared] onLockStateChanged:@(locked)];
    } @catch (id e) {}
}
%end

/// 回到主屏
%hook SBHomeScreenViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    @try {
        [[BMManager shared] onHomeAppeared];
    } @catch (id e) {}
}
%end

/// App 前台 / 后台切换
%hook SBDeviceApplicationSceneHandle
- (void)_didUpdateClientSettingsWithDiff:(id)diff transitionContext:(id)context {
    %orig;
    @try {
        if (![self respondsToSelector:BMSel("isEffectivelyForeground")]) return;
        BOOL fg = [self isEffectivelyForeground];
        NSArray *info = @[ @(fg), (id)self ];
        [[BMManager shared] onSceneForegroundUpdate:info];
    } @catch (id e) {}
}
%end

#pragma mark - 入口

%ctor {
    @autoreleasepool {
        // 只注册事件观察者与一次性启动探针，所有视图 / 私有对象延迟到 SB 就绪后触碰
        [[BMManager shared] start];
        %init;
    }
}

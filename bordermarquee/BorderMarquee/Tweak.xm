#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <stdlib.h>
#import <sys/sysctl.h>
#import <objc/runtime.h>
#import "BMPrefs.h"

// ============================================================================
// BorderMarquee —— 屏幕内边缘四周边框跑马灯
//
// 行为（固定双灯效 + 事件驱动，去掉全部轮询 / 视图树扫描）：
//   - 主屏 / 锁屏：常显「七彩追光流星」（模式 12，单珠追逐 + 七色循环）
//   - 进入前台 App：隐藏（含分屏 / 浮窗：只要还有前台 App 场景就不算回主屏）
//   - 任意界面（主屏 / 锁屏 / App 内）来消息：切为「Siri 边缘流光」（模式 11，
//     iOS 18 Siri 风格多圈极光晕边：柔和渐隐 + 流动 + 呼吸），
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
//   - 独立安全叠加窗口（level 10000），hitTest 恒返回 nil，绝不拦截触控
//   - 主屏 / 锁屏 / 前台 App 之上都能显示；渲染走 CAAnimation（渲染服务驱动）
//   - SpringBoard 侧 dylib 不使用 block、不使用静态 CFString 字面量：
//     选择器 sel_registerName，字符串运行时构造，定时器 target/selector
// ============================================================================

#pragma mark - 基础工具

static NSString *BMStr(const char *c) {
    return [NSString stringWithUTF8String:c];
}

static SEL BMSel(const char *s) {
    return sel_registerName(s);
}

static void BMDebugLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSLog(BMStr("[BorderMarquee] %@"), line);

    NSString *dir = BMStr("/var/mobile/Library/BorderMarquee");
    if (![[NSFileManager defaultManager] fileExistsAtPath:dir]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
    }
    NSString *path = [dir stringByAppendingPathComponent:BMStr("debug.log")];
    NSString *entry = [NSString stringWithFormat:BMStr("%@ %@\n"), [NSDate date], line];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    if (h) {
        [h seekToEndOfFile];
        [h writeData:[entry dataUsingEncoding:NSUTF8StringEncoding]];
        [h closeFile];
    } else {
        [entry writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

/// 单色呼吸颜色预设（索引与设置面板一致）
static UIColor *BMRGBColor(NSInteger r, NSInteger g, NSInteger b) {
    CGFloat rr = MAX(0.0, MIN(255.0, (CGFloat)r)) / 255.0;
    CGFloat gg = MAX(0.0, MIN(255.0, (CGFloat)g)) / 255.0;
    CGFloat bb = MAX(0.0, MIN(255.0, (CGFloat)b)) / 255.0;
    return [UIColor colorWithRed:rr green:gg blue:bb alpha:1.0];
}

/// 读取系统真实屏幕圆角（iOS 11 起 UIScreen 上的私有属性），失败返回 fallback。
/// 不按机型表猜：各机型物理圆角差异很大（375 宽约 39pt、390 宽约 47.3pt、
/// 393 / 430 宽约 55pt、428 宽约 53.3pt），公式只能近似，描边环会在四角露白或溢出。
static CGFloat BMDisplayCornerRadius(CGFloat fallback) {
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
    return r;
}

/// 顶部安全区：优先取当前覆盖窗口，取不到时退回 SpringBoard 其他窗口的最大值
static CGFloat BMTopSafeAreaIn(UIWindow *preferred) {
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
    return best;
}

static UIColor *BMPresetColor(NSInteger index) {
    CGFloat r = 0.15, g = 0.75, b = 1.00; // 默认青蓝
    switch (index) {
        case 1: r = 0.95; g = 0.20; b = 0.25; break; // 红
        case 2: r = 1.00; g = 0.55; b = 0.10; break; // 橙
        case 3: r = 1.00; g = 0.85; b = 0.15; break; // 黄
        case 4: r = 0.20; g = 0.85; b = 0.35; break; // 绿
        case 5: r = 0.20; g = 0.55; b = 1.00; break; // 蓝
        case 6: r = 0.65; g = 0.30; b = 0.95; break; // 紫
        case 7: r = 0.98; g = 0.45; b = 0.75; break; // 粉
        case 8: r = 0.10; g = 0.90; b = 0.80; break; // 青
        case 9: r = 0.95; g = 0.95; b = 0.95; break; // 白
        case 10: r = 0.90; g = 0.15; b = 0.55; break; // 玫红
        default: break;
    }
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0];
}

/// 流水灯调色板：scheme 0 全彩 / 1 暖色 / 2 冷色 / 3 荧光
static NSArray<UIColor *> *BMFlowPalette(NSInteger scheme) {
    static const NSInteger warm[]  = {1, 2, 3, 7, 10};
    static const NSInteger cool[]  = {0, 4, 5, 6, 8};
    static const NSInteger neon[]  = {4, 8, 3, 0};
    const NSInteger *idxs = NULL;
    NSUInteger count = 0;
    switch (scheme) {
        case 1: idxs = warm; count = sizeof(warm) / sizeof(warm[0]); break;
        case 2: idxs = cool; count = sizeof(cool) / sizeof(cool[0]); break;
        case 3: idxs = neon; count = sizeof(neon) / sizeof(neon[0]); break;
        default: break;
    }
    NSMutableArray<UIColor *> *colors = [NSMutableArray array];
    if (idxs == NULL) {
        for (NSInteger i = 0; i <= 10; i++) [colors addObject:BMPresetColor(i)];
    } else {
        for (NSUInteger i = 0; i < count; i++) [colors addObject:BMPresetColor(idxs[i])];
    }
    return colors;
}

/// 七彩自动切换调色板（红 / 橙 / 黄 / 绿 / 青 / 蓝 / 紫）
static NSArray<UIColor *> *BMRainbowPalette(void) {
    static NSArray<UIColor *> *palette = nil;
    if (palette == nil) {
        palette = @[
            BMPresetColor(1), BMPresetColor(2), BMPresetColor(3),
            BMPresetColor(4), BMPresetColor(8), BMPresetColor(5),
            BMPresetColor(6)
        ];
    }
    return palette;
}

/// iOS 18 Siri 边缘流光调色板（高饱和液态极光色，闭合成环）：
/// 玫红 → 珊瑚橙 → 琥珀 → 青柠 → 青绿 → 天蓝 → 靛紫 → 紫红
static NSArray<UIColor *> *BMSiriPalette(void) {
    static NSArray<UIColor *> *palette = nil;
    if (palette == nil) {
        palette = @[
            [UIColor colorWithRed:1.00 green:0.18 blue:0.58 alpha:1.0],
            [UIColor colorWithRed:1.00 green:0.40 blue:0.16 alpha:1.0],
            [UIColor colorWithRed:1.00 green:0.72 blue:0.20 alpha:1.0],
            [UIColor colorWithRed:0.55 green:0.92 blue:0.42 alpha:1.0],
            [UIColor colorWithRed:0.16 green:0.88 blue:0.78 alpha:1.0],
            [UIColor colorWithRed:0.20 green:0.62 blue:1.00 alpha:1.0],
            [UIColor colorWithRed:0.52 green:0.38 blue:1.00 alpha:1.0],
            [UIColor colorWithRed:0.92 green:0.30 blue:0.95 alpha:1.0]
        ];
    }
    return palette;
}

/// Siri 调色板取环形排布的 CGColor 数组（offset 让不同层错开色相，避免整圈同色）
static NSArray *BMSiriColors(NSUInteger offset) {
    NSArray<UIColor *> *base = BMSiriPalette();
    NSUInteger n = base.count;
    NSMutableArray *arr = [NSMutableArray arrayWithCapacity:n + 1];
    for (NSUInteger i = 0; i <= n; i++) {
        UIColor *c = base[(i + offset) % n];
        [arr addObject:(id)c.CGColor];
    }
    return arr;
}

#pragma mark - 边框灯条视图

@interface BMBorderView : UIView

/// 低电量强制红色闪烁（管理器下发，优先级高于外观配置）
@property (nonatomic, assign) BOOL forceFlash;
/// 当前是否处于通知提醒点亮态（通知专用色生效）
@property (nonatomic, assign) BOOL notifyActive;
/// 通知专用颜色预设索引
@property (nonatomic, assign) NSInteger notifyColorIndex;
/// 充电进度 0.0 – 1.0
@property (nonatomic, assign) CGFloat progressLevel;
/// 是否显示充电进度环
@property (nonatomic, assign) BOOL progressVisible;
/// 夜间降亮态（管理器下发，容器透明度再乘一档微光）
@property (nonatomic, assign) BOOL nightDimmed;

/// 是否启用「刘海屏灯带绕行」：灯带在刘海处下凹绕着刘海走，仅刘海机型竖屏生效
- (BOOL)notchWrapActive;

/// 配置是否相对上次发生变化（用于避免每秒轮询重置动画）
- (BOOL)configChanged;
- (void)reloadConfig;
- (void)restartAnimations;

@end

@implementation BMBorderView {
    CAShapeLayer *_maskLayer;    // 彩虹渐变的描边掩码（不直接渲染）
    CAShapeLayer *_strokeLayer;  // 单色呼吸 / 流星的描边层
    CAShapeLayer *_strokeLayer2;  // 屏幕流水灯对向股
    CAGradientLayer *_gradientLayer;

    CGFloat _cachedWidth;
    CGFloat _cachedSpeed;
    NSInteger _cachedMode;
    NSInteger _cachedColor;
    NSInteger _cachedDirection;
    CGFloat _cachedBeadSize;
    CGFloat _cachedBeadGap;
    CGFloat _cachedEdgeInset;
    CGFloat _cachedGlow;
    BOOL _cachedForceFlash;
    BOOL _cachedNotifyActive;
    NSInteger _cachedNotifyColor;
    BOOL _cachedProgressVisible;
    BOOL _cachedCustomColor;
    NSInteger _cachedR;
    NSInteger _cachedG;
    NSInteger _cachedB;
    CGFloat _cachedTopInset;
    CGFloat _cachedScale;
    CGFloat _cachedCornerRadius;
    CGFloat _cachedBreathSpeed;
    BOOL _cachedGradRainbow;
    NSInteger _cachedGradStart;
    NSInteger _cachedGradEnd;
    CGFloat _cachedBrightness;
    BOOL _cachedPauseOnState;
    NSInteger _cachedFlowScheme;
    BOOL _cachedNightDim;
    BOOL _cachedNotchWrap;
    CGFloat _cachedNotchRatio;

    // iOS 18 Siri 边缘流光（来消息灯效）：三圈同心极光，每圈 = 固定环形遮罩 + 独立旋转圆锥渐变
    CALayer *_siriRoot;
    CALayer *_siriRingSoft;
    CALayer *_siriRingMid;
    CALayer *_siriRingCore;
    CAGradientLayer *_siriGradSoft;
    CAGradientLayer *_siriGradMid;
    CAGradientLayer *_siriGradCore;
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

        _strokeLayer2 = [CAShapeLayer layer];
        _strokeLayer2.fillColor = [UIColor clearColor].CGColor;
        _strokeLayer2.lineCap = kCALineCapRound;
        _strokeLayer2.lineJoin = kCALineJoinRound;
        _strokeLayer2.hidden = YES;

        _gradientLayer = [CAGradientLayer layer];
        _gradientLayer.frame = frame;
        _gradientLayer.mask = _maskLayer;

        [self.layer addSublayer:_gradientLayer];
        [self.layer addSublayer:_strokeLayer];
        [self.layer addSublayer:_strokeLayer2];

        _cachedWidth = -1;
        _cachedSpeed = -1;
        _cachedMode = -1;
        _cachedColor = -1;
        _cachedDirection = -1;
        _cachedBeadSize = -1;
        _cachedBeadGap = -1;
        _cachedEdgeInset = -1;
        _cachedGlow = -1;
        _cachedForceFlash = NO;
        _cachedNotifyActive = NO;
        _cachedNotifyColor = -1;
        _cachedProgressVisible = NO;
        _cachedCustomColor = NO;
        _cachedR = 80;
        _cachedG = 190;
        _cachedB = 255;
        _cachedTopInset = -1;
        _cachedScale = -1;
        _cachedCornerRadius = -1;
        _cachedBreathSpeed = -1;
        _cachedGradRainbow = YES;
        _cachedGradStart = -1;
        _cachedGradEnd = -1;
        _cachedBrightness = -1;
        _cachedPauseOnState = NO;
        _cachedFlowScheme = -1;
        _cachedNightDim = NO;
        _cachedNotchWrap = NO;
        _cachedNotchRatio = -1;
        _progressLevel = 0.0;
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
    if ([BMPrefs boolKey:BMWidthAuto default:YES]) {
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
    }
    return width;
}

- (CGFloat)currentEdgeInset {
    CGFloat inset = [BMPrefs doubleKey:kBMEdgeInset default:1.5];
    if (inset < 0.0) inset = 0.0;
    if (inset > 8.0) inset = 8.0;
    return inset;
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

- (CGFloat)currentScale {
    CGFloat s = [BMPrefs doubleKey:BMScale default:1.0];
    if (s < 0.5) s = 0.5;
    if (s > 1.0) s = 1.0;
    return s;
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
    // 整体缩放：围绕矩形中心等比缩小
    CGFloat s = [self currentScale];
    CGPoint center = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    rect.size = CGSizeMake(rect.size.width * s, rect.size.height * s);
    rect.origin = CGPointMake(center.x - rect.size.width / 2.0,
                               center.y - rect.size.height / 2.0);
    CGFloat minSide = MIN(rect.size.width, rect.size.height);
    CGFloat fixedRadius = [self currentCornerRadius];
    CGFloat radius = 0.0;
    if (fixedRadius > 0.0) {
        radius = fixedRadius;
    } else {
        CGFloat screenR = BMDisplayCornerRadius(0.0);
        if (screenR > 0.0) {
            // 描边中心线已相对屏幕边缘内缩 inset，内缩矩形的圆角要同比减掉这段距离，再随整体缩放
            radius = (screenR - inset) * s;
        } else {
            radius = minSide * 0.115 * s;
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

/// 从顶部中点出发的边框路径：cw=YES 顺时针（右股），NO 逆时针（左股）
- (UIBezierPath *)borderPathFromTopCenterClockwise:(BOOL)cw rect:(CGRect)R radius:(CGFloat)r {
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat x0 = CGRectGetMinX(R), x1 = CGRectGetMaxX(R);
    CGFloat y0 = CGRectGetMinY(R), y1 = CGRectGetMaxY(R);
    CGFloat mx = CGRectGetMidX(R);
    CGFloat a = (CGFloat)M_PI;
    if (cw) {
        [p moveToPoint:CGPointMake(mx, y0)];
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
        [p addLineToPoint:CGPointMake(mx, y0)];
    } else {
        [p moveToPoint:CGPointMake(mx, y0)];
        [p addLineToPoint:CGPointMake(x0 + r, y0)];
        [p addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r
                startAngle:3.0 * a / 2.0 endAngle:a clockwise:NO];
        [p addLineToPoint:CGPointMake(x0, y1 - r)];
        [p addArcWithCenter:CGPointMake(x0 + r, y1 - r) radius:r
                startAngle:a endAngle:a / 2.0 clockwise:NO];
        [p addLineToPoint:CGPointMake(x1 - r, y1)];
        [p addArcWithCenter:CGPointMake(x1 - r, y1 - r) radius:r
                startAngle:a / 2.0 endAngle:0.0 clockwise:NO];
        [p addLineToPoint:CGPointMake(x1, y0 + r)];
        [p addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r
                startAngle:0.0 endAngle:-a / 2.0 clockwise:NO];
        [p addLineToPoint:CGPointMake(mx, y0)];
    }
    return p;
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

/// 屏幕流水灯双股：起点放在刘海口底中点，两股从凹口底向左右反向出发
- (UIBezierPath *)wrapBorderPathFromTopCenterClockwise:(BOOL)cw rect:(CGRect)R
                                                radius:(CGFloat)r
                                             notchHalf:(CGFloat)nw
                                                 depth:(CGFloat)d {
    if (nw < 2.0 || d <= 0.0) {
        return [self borderPathFromTopCenterClockwise:cw rect:R radius:r];
    }
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat x0 = CGRectGetMinX(R), x1 = CGRectGetMaxX(R);
    CGFloat y0 = CGRectGetMinY(R), y1 = CGRectGetMaxY(R);
    CGFloat mx = CGRectGetMidX(R);
    CGFloat a = (CGFloat)M_PI;
    if (cw) {
        [p moveToPoint:CGPointMake(mx, y0 + d)];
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
        [p addLineToPoint:CGPointMake(mx - nw, y0 + d)];
        [p addLineToPoint:CGPointMake(mx, y0 + d)];
    } else {
        [p moveToPoint:CGPointMake(mx, y0 + d)];
        [p addLineToPoint:CGPointMake(mx - nw, y0 + d)];
        [p addLineToPoint:CGPointMake(mx - nw, y0)];
        [p addLineToPoint:CGPointMake(x0 + r, y0)];
        [p addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r
                startAngle:3.0 * a / 2.0 endAngle:a clockwise:NO];
        [p addLineToPoint:CGPointMake(x0, y1 - r)];
        [p addArcWithCenter:CGPointMake(x0 + r, y1 - r) radius:r
                startAngle:a endAngle:a / 2.0 clockwise:NO];
        [p addLineToPoint:CGPointMake(x1 - r, y1)];
        [p addArcWithCenter:CGPointMake(x1 - r, y1 - r) radius:r
                startAngle:a / 2.0 endAngle:0.0 clockwise:NO];
        [p addLineToPoint:CGPointMake(x1, y0 + r)];
        [p addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r
                startAngle:0.0 endAngle:-a / 2.0 clockwise:NO];
        [p addLineToPoint:CGPointMake(mx + nw, y0)];
        [p addLineToPoint:CGPointMake(mx + nw, y0 + d)];
        [p addLineToPoint:CGPointMake(mx, y0 + d)];
    }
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
    _maskLayer.path = path.CGPath;
    _maskLayer.lineWidth = width;

    if (_cachedMode == 7) {
        // 屏幕流水灯：两条路径都从顶部中心（有刘海时为凹口底中点）出发
        UIBezierPath *right = [self wrapBorderPathFromTopCenterClockwise:YES rect:rect
                                                                  radius:radius
                                                               notchHalf:notchHalf
                                                                   depth:notchDepth];
        UIBezierPath *left = [self wrapBorderPathFromTopCenterClockwise:NO rect:rect
                                                                 radius:radius
                                                              notchHalf:notchHalf
                                                                  depth:notchDepth];
        _strokeLayer.path = right.CGPath;
        _strokeLayer.lineWidth = width;
        _strokeLayer2.path = left.CGPath;
        _strokeLayer2.lineWidth = width;
    } else {
        _strokeLayer.path = path.CGPath;
        _strokeLayer.lineWidth = width;
        _strokeLayer2.path = path.CGPath;
        _strokeLayer2.lineWidth = width;
    }
    _gradientLayer.frame = b;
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
    CGFloat s = [self currentScale];
    CGFloat w = MAX(0, (b.size.width - inset * 2.0) * s);
    CGFloat h = MAX(0, (b.size.height - inset * 2.0 - top) * s);
    // 与 computeLayoutRect 保持同一套圆角来源，否则速度归一化会偏
    CGFloat screenR = BMDisplayCornerRadius(0.0);
    CGFloat r = screenR > 0.0 ? (screenR - inset) * s : MIN(w, h) * 0.115;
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

- (UIColor *)effectiveColor {
    if (_cachedForceFlash) {
        return [UIColor colorWithRed:0.95 green:0.15 blue:0.18 alpha:1.0];
    }
    if (_cachedNotifyActive) {
        return BMPresetColor(_cachedNotifyColor);
    }
    if (_cachedCustomColor) {
        return BMRGBColor(_cachedR, _cachedG, _cachedB);
    }
    return BMPresetColor(_cachedColor);
}

- (BOOL)configChanged {
    CGFloat width = [self currentLineWidth];
    CGFloat speed = [BMPrefs doubleKey:kBMSpeed default:0.5];
    NSInteger mode = self.notifyActive ? 11 : 12;   // 固定：来消息七彩渐变 / 平时七彩追光流星
    NSInteger color = [BMPrefs intKey:kBMColor default:0];
    NSInteger direction = [BMPrefs intKey:kBMDirection default:0];
    CGFloat beadSize = [BMPrefs doubleKey:kBMBeadSize default:6.0];
    CGFloat beadGap = [BMPrefs doubleKey:kBMBeadGap default:5.0];
    CGFloat edgeInset = [self currentEdgeInset];
    CGFloat glow = [BMPrefs doubleKey:kBMGlow default:0.55];
    NSInteger notifyColor = [BMPrefs intKey:BMNotifyColor default:0];
    BOOL progressVisible = [BMPrefs boolKey:BMShowProgress default:YES];
    BOOL custom = [BMPrefs boolKey:BMCustomColor default:NO];
    NSInteger cr = [BMPrefs intKey:BMColorR default:80];
    NSInteger cg = [BMPrefs intKey:BMColorG default:190];
    NSInteger cb = [BMPrefs intKey:BMColorB default:255];
    CGFloat topInset = [self currentTopInset];
    CGFloat scale = [self currentScale];
    CGFloat cornerRadius = [self currentCornerRadius];
    CGFloat breathSpeed = [BMPrefs doubleKey:BMBreathSpeed default:0.5];
    BOOL gradRainbow = [BMPrefs boolKey:BMGradRainbow default:YES];
    NSInteger gradStart = [BMPrefs intKey:BMGradStart default:5];
    NSInteger gradEnd = [BMPrefs intKey:BMGradEnd default:6];
    CGFloat brightness = [self currentBrightness];
    BOOL pauseOnState = NO;   // 新逻辑不再暂停滚动（原设置项已移除）
    NSInteger flowScheme = [BMPrefs intKey:BMFlowScheme default:0];
    BOOL nightDim = self.nightDimmed;
    BOOL notchWrap = [BMPrefs boolKey:kBMNotchWrap default:NO];
    CGFloat notchRatio = [BMPrefs doubleKey:kBMNotchWidth default:38.0];
    return (width != _cachedWidth || speed != _cachedSpeed ||
            mode != _cachedMode || color != _cachedColor ||
            direction != _cachedDirection ||
            beadSize != _cachedBeadSize || beadGap != _cachedBeadGap ||
            edgeInset != _cachedEdgeInset || glow != _cachedGlow ||
            self.forceFlash != _cachedForceFlash ||
            self.notifyActive != _cachedNotifyActive ||
            notifyColor != _cachedNotifyColor ||
            progressVisible != _cachedProgressVisible ||
            custom != _cachedCustomColor || cr != _cachedR ||
            cg != _cachedG || cb != _cachedB ||
            topInset != _cachedTopInset || scale != _cachedScale ||
            cornerRadius != _cachedCornerRadius ||
            breathSpeed != _cachedBreathSpeed ||
            gradRainbow != _cachedGradRainbow ||
            gradStart != _cachedGradStart || gradEnd != _cachedGradEnd ||
            brightness != _cachedBrightness ||
            pauseOnState != _cachedPauseOnState ||
            flowScheme != _cachedFlowScheme ||
            nightDim != _cachedNightDim ||
            notchWrap != _cachedNotchWrap ||
            notchRatio != _cachedNotchRatio);
}

- (void)reloadConfig {
    CGFloat width = [self currentLineWidth];
    if (width < 1.0) width = 1.0;
    if (width > 12.0) width = 12.0;
    CGFloat speed = [BMPrefs doubleKey:kBMSpeed default:0.5];
    if (speed < 0.0) speed = 0.0;
    if (speed > 1.0) speed = 1.0;
    NSInteger mode = self.notifyActive ? 11 : 12;   // 固定：来消息七彩渐变 / 平时七彩追光流星
    NSInteger color = [BMPrefs intKey:kBMColor default:0];
    NSInteger direction = [BMPrefs intKey:kBMDirection default:0];
    CGFloat beadSize = [BMPrefs doubleKey:kBMBeadSize default:6.0];
    if (beadSize < 2.0) beadSize = 2.0;
    if (beadSize > 12.0) beadSize = 12.0;
    CGFloat beadGap = [BMPrefs doubleKey:kBMBeadGap default:5.0];
    if (beadGap < 2.0) beadGap = 2.0;
    if (beadGap > 12.0) beadGap = 12.0;
    CGFloat edgeInset = [self currentEdgeInset];
    CGFloat glow = [BMPrefs doubleKey:kBMGlow default:0.55];
    if (glow < 0.0) glow = 0.0;
    if (glow > 1.0) glow = 1.0;
    NSInteger notifyColor = [BMPrefs intKey:BMNotifyColor default:0];
    BOOL progressVisible = [BMPrefs boolKey:BMShowProgress default:YES];
    BOOL custom = [BMPrefs boolKey:BMCustomColor default:NO];
    NSInteger cr = [BMPrefs intKey:BMColorR default:80];
    NSInteger cg = [BMPrefs intKey:BMColorG default:190];
    NSInteger cb = [BMPrefs intKey:BMColorB default:255];
    CGFloat topInset = [self currentTopInset];
    CGFloat scale = [self currentScale];
    CGFloat cornerRadius = [self currentCornerRadius];
    CGFloat breathSpeed = [BMPrefs doubleKey:BMBreathSpeed default:0.5];
    if (breathSpeed < 0.0) breathSpeed = 0.0;
    if (breathSpeed > 1.0) breathSpeed = 1.0;
    BOOL gradRainbow = [BMPrefs boolKey:BMGradRainbow default:YES];
    NSInteger gradStart = [BMPrefs intKey:BMGradStart default:5];
    NSInteger gradEnd = [BMPrefs intKey:BMGradEnd default:6];
    CGFloat brightness = [self currentBrightness];
    BOOL pauseOnState = NO;   // 新逻辑不再暂停滚动（原设置项已移除）
    NSInteger flowScheme = [BMPrefs intKey:BMFlowScheme default:0];
    BOOL nightDim = self.nightDimmed;
    BOOL notchWrap = [BMPrefs boolKey:kBMNotchWrap default:NO];
    CGFloat notchRatio = [BMPrefs doubleKey:kBMNotchWidth default:38.0];

    _cachedWidth = width;
    _cachedSpeed = speed;
    _cachedMode = mode;
    _cachedColor = color;
    _cachedDirection = direction;
    _cachedBeadSize = beadSize;
    _cachedBeadGap = beadGap;
    _cachedEdgeInset = edgeInset;
    _cachedGlow = glow;
    _cachedForceFlash = self.forceFlash;
    _cachedNotifyActive = self.notifyActive;
    _cachedNotifyColor = notifyColor;
    _cachedProgressVisible = progressVisible;
    _cachedCustomColor = custom;
    _cachedR = cr;
    _cachedG = cg;
    _cachedB = cb;
    _cachedTopInset = topInset;
    _cachedScale = scale;
    _cachedCornerRadius = cornerRadius;
    _cachedBreathSpeed = breathSpeed;
    _cachedGradRainbow = gradRainbow;
    _cachedGradStart = gradStart;
    _cachedGradEnd = gradEnd;
    _cachedBrightness = brightness;
    _cachedPauseOnState = pauseOnState;
    _cachedFlowScheme = flowScheme;
    _cachedNightDim = nightDim;
    _cachedNotchWrap = notchWrap;
    _cachedNotchRatio = notchRatio;

    [self rebuildPath];
    [self applyAppearance];
    [self restartAnimations];
    [self syncProgress];
}

- (void)applyAppearance {
    NSInteger m = _cachedMode;

    // 整体亮度作用于容器层，对子图层（含呼吸透明度动画）做倍率衰减；夜间降亮再乘一档微光
    CGFloat dimFactor = _cachedNightDim ? 0.35 : 1.0;
    self.layer.opacity = _cachedBrightness * dimFactor;

    if (_cachedForceFlash) {
        // 低电量红色警示：按呼吸处理
        [self hideSiriGlow];
        _gradientLayer.hidden = YES;
        _strokeLayer.hidden = NO;
        _strokeLayer2.hidden = YES;
        UIColor *color = [UIColor colorWithRed:0.95 green:0.15 blue:0.18 alpha:1.0];
        _strokeLayer.strokeColor = color.CGColor;
        _strokeLayer.shadowColor = color.CGColor;
        _strokeLayer.shadowOpacity = 0.8;
        _strokeLayer.shadowRadius = _cachedWidth * 1.2;
        return;
    }

    if (m == 11) {
        // 来消息灯效：iOS 18 Siri 风格边缘流光（独立多层，不占描边/渐变灯管）
        [self applySiriGlow];
        return;
    }
    [self hideSiriGlow];

    if (m == 0 || m == 6) {
        // 彩色渐变 / 流水灯：颜色透过掩码显示，灯珠即掩码虚线
        _gradientLayer.hidden = NO;
        _strokeLayer.hidden = YES;
        _strokeLayer2.hidden = YES;

        if (m == 6) {
            // 流水灯：调色板各色依次离散排布，随灯珠滚动流转
            NSArray<UIColor *> *palette = BMFlowPalette(_cachedFlowScheme);
            NSMutableArray<id> *cgColors = [NSMutableArray array];
            NSMutableArray<NSNumber *> *locations = [NSMutableArray array];
            NSUInteger n = palette.count;
            for (NSUInteger i = 0; i < n; i++) {
                [cgColors addObject:(id)palette[i].CGColor];
                [locations addObject:@((CGFloat)i / (CGFloat)n)];
            }
            [cgColors addObject:(id)palette[0].CGColor];
            [locations addObject:@(1.0)];
            _gradientLayer.colors = cgColors;
            _gradientLayer.locations = locations;
            return;
        }

        if (_cachedGradRainbow) {
            UIColor *c1 = [UIColor colorWithRed:0.95 green:0.20 blue:0.25 alpha:1.0];
            UIColor *c2 = [UIColor colorWithRed:1.00 green:0.55 blue:0.10 alpha:1.0];
            UIColor *c3 = [UIColor colorWithRed:1.00 green:0.85 blue:0.15 alpha:1.0];
            UIColor *c4 = [UIColor colorWithRed:0.20 green:0.85 blue:0.35 alpha:1.0];
            UIColor *c5 = [UIColor colorWithRed:0.20 green:0.75 blue:1.00 alpha:1.0];
            UIColor *c6 = [UIColor colorWithRed:0.25 green:0.35 blue:1.00 alpha:1.0];
            UIColor *c7 = [UIColor colorWithRed:0.65 green:0.30 blue:0.95 alpha:1.0];
            _gradientLayer.colors = @[
                (id)c1.CGColor, (id)c2.CGColor, (id)c3.CGColor,
                (id)c4.CGColor, (id)c5.CGColor, (id)c6.CGColor,
                (id)c7.CGColor, (id)c1.CGColor
            ];
            _gradientLayer.locations = @[
                @(0.00), @(0.16), @(0.32), @(0.48),
                @(0.64), @(0.80), @(0.92), @(1.00)
            ];
        } else {
            UIColor *cs = BMPresetColor(_cachedGradStart);
            UIColor *ce = BMPresetColor(_cachedGradEnd);
            _gradientLayer.colors = @[(id)cs.CGColor, (id)ce.CGColor];
            _gradientLayer.locations = @[@(0.0), @(1.0)];
        }
        return;
    }

    // 其余模式走描边层
    _gradientLayer.hidden = YES;
    _strokeLayer.hidden = NO;
    _strokeLayer2.hidden = YES;
    UIColor *color = [self effectiveColor];
    if (m == 9 || m == 10 || m == 12) {
        // 七彩模式：基础色取调色板第一色，实际颜色由颜色循环动画切换
        color = BMRainbowPalette()[0];
    }
    _strokeLayer.strokeColor = color.CGColor;
    _strokeLayer.shadowColor = color.CGColor;

    switch (m) {
        case 7: { // 屏幕流水灯：顶部中心出发，左右两股灯条沿边框流动
            NSArray<UIColor *> *palette = BMFlowPalette(_cachedFlowScheme);
            UIColor *fc = palette.count ? palette[0] : color;
            _strokeLayer2.hidden = NO;
            for (CAShapeLayer *sl in @[_strokeLayer, _strokeLayer2]) {
                sl.strokeColor = fc.CGColor;
                sl.shadowColor = fc.CGColor;
                sl.shadowOpacity = 0.8;
                sl.shadowRadius = _cachedWidth * 1.8;
            }
            break;
        }
        case 2: // 追光流星：单颗高亮灯珠，强光晕拖尾
        case 12: // 七彩追光流星：单珠追逐 + 七色循环，光晕同流星
            _strokeLayer.shadowOpacity = 0.9;
            _strokeLayer.shadowRadius = _cachedWidth * 2.2;
            break;
        case 3: // 霓虹灯：高亮灯管 + 强辉光，线宽略增
            _strokeLayer.lineWidth = _cachedWidth + 1.5;
            _strokeLayer.shadowOpacity = 0.95;
            _strokeLayer.shadowRadius = _cachedWidth * 3.0;
            break;
        case 4: // 氛围灯：宽而柔的弥散光晕，低饱和基础亮度
            _strokeLayer.shadowOpacity = 0.45;
            _strokeLayer.shadowRadius = _cachedWidth * 4.5;
            break;
        case 5: // 爆闪灯：清晰灯条 + 中等光晕，闪烁节奏由动画控制
            _strokeLayer.shadowOpacity = 0.8;
            _strokeLayer.shadowRadius = _cachedWidth * 2.0;
            break;
        case 8: // 常亮静止：整圈连续灯环，静态不跳动
            _strokeLayer.shadowOpacity = _cachedGlow;
            _strokeLayer.shadowRadius = _cachedWidth * (0.5 + _cachedGlow * 1.5);
            break;
        case 9: // 七彩呼吸：呼吸起伏 + 七色循环
            _strokeLayer.shadowOpacity = _cachedGlow;
            _strokeLayer.shadowRadius = _cachedWidth * (0.8 + _cachedGlow * 1.5);
            break;
        case 10: // 七彩爆闪：硬切通断 + 逐闪换色
            _strokeLayer.shadowOpacity = 0.85;
            _strokeLayer.shadowRadius = _cachedWidth * 2.2;
            break;
        case 13: // 环绕跑马灯：一条长光带贴着边缘绕圈
            _strokeLayer.shadowOpacity = 0.85;
            _strokeLayer.shadowRadius = _cachedWidth * 2.0;
            break;
        case 14: { // 双向对流：两条光带沿同一圈反向跑
            _strokeLayer2.hidden = NO;
            NSArray<UIColor *> *p14 = BMFlowPalette(_cachedFlowScheme);
            UIColor *c14a = p14.count > 0 ? p14[0] : color;
            UIColor *c14b = p14.count > 1 ? p14[1] : c14a;
            _strokeLayer.strokeColor = c14a.CGColor;
            _strokeLayer.shadowColor = c14a.CGColor;
            _strokeLayer.shadowOpacity = 0.85;
            _strokeLayer.shadowRadius = _cachedWidth * 2.0;
            _strokeLayer2.strokeColor = c14b.CGColor;
            _strokeLayer2.shadowColor = c14b.CGColor;
            _strokeLayer2.shadowOpacity = 0.85;
            _strokeLayer2.shadowRadius = _cachedWidth * 2.0;
            break;
        }
        case 15: // 乒乓往返：光带跑到末端折返
            _strokeLayer.shadowOpacity = 0.8;
            _strokeLayer.shadowRadius = _cachedWidth * 1.9;
            break;
        default: // 1 呼吸灯
            _strokeLayer.shadowOpacity = _cachedGlow;
            _strokeLayer.shadowRadius = _cachedWidth * (0.5 + _cachedGlow * 1.5);
            break;
    }
}

#pragma mark - iOS 18 Siri 边缘流光（通知灯效，模式 11）

/// 单圈极光：固定环形遮罩（多档线宽同心叠加模拟柔和渐隐）+ 独立圆锥渐变（色相绕屏流动）
- (CALayer *)siriRingWithWidths:(const CGFloat *)widths
                         alphas:(const CGFloat *)alphas
                          count:(NSUInteger)count
                  paletteOffset:(NSUInteger)paletteOffset {
    CALayer *ring = [CALayer layer];
    ring.frame = self.bounds;

    CALayer *mask = [CALayer layer];
    mask.frame = self.bounds;
    for (NSUInteger i = 0; i < count; i++) {
        CAShapeLayer *stroke = [CAShapeLayer layer];
        stroke.frame = self.bounds;
        stroke.fillColor = [UIColor clearColor].CGColor;
        stroke.strokeColor = [UIColor colorWithWhite:1.0 alpha:alphas[i]].CGColor;
        stroke.lineWidth = widths[i];
        stroke.lineCap = kCALineCapRound;
        stroke.lineJoin = kCALineJoinRound;
        stroke.path = _maskLayer.path;
        [mask addSublayer:stroke];
    }
    ring.mask = mask;

    CGRect b = self.bounds;
    CGFloat diag = sqrt(b.size.width * b.size.width + b.size.height * b.size.height);
    if (!isfinite(diag) || diag < 40.0) diag = 40.0;
    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.type = BMStr("conic");
    grad.frame = CGRectMake((b.size.width - diag) / 2.0, (b.size.height - diag) / 2.0, diag, diag);
    grad.startPoint = CGPointMake(0.5, 0.5);
    grad.endPoint = CGPointMake(0.5, 1.0);
    grad.colors = BMSiriColors(paletteOffset);
    grad.contentsScale = 1.5;   // 软光晕不需要 3x 栅格，省显存
    [ring addSublayer:grad];
    return ring;
}

- (void)buildSiriLayersIfNeeded {
    if (_siriRoot != nil) return;

    _siriRoot = [CALayer layer];
    _siriRoot.frame = self.bounds;
    _siriRoot.hidden = YES;
    [self.layer addSublayer:_siriRoot];

    // 外圈：大范围柔光（越往外越淡，模拟高斯渐隐）
    static const CGFloat wSoft[] = { 18.0, 26.0, 36.0, 48.0, 64.0 };
    static const CGFloat aSoft[] = { 0.24, 0.18, 0.13, 0.085, 0.050 };
    // 中圈：流动色带
    static const CGFloat wMid[] = { 8.0, 13.0, 20.0 };
    static const CGFloat aMid[] = { 0.42, 0.28, 0.16 };
    // 内圈：亮芯贴着屏幕边缘
    static const CGFloat wCore[] = { 2.6, 5.0 };
    static const CGFloat aCore[] = { 1.00, 0.55 };

    _siriRingSoft = [self siriRingWithWidths:wSoft alphas:aSoft count:5 paletteOffset:0];
    _siriRingMid  = [self siriRingWithWidths:wMid  alphas:aMid  count:3 paletteOffset:3];
    _siriRingCore = [self siriRingWithWidths:wCore alphas:aCore count:2 paletteOffset:5];

    [_siriRoot addSublayer:_siriRingSoft];
    [_siriRoot addSublayer:_siriRingMid];
    [_siriRoot addSublayer:_siriRingCore];

    _siriGradSoft = (CAGradientLayer *)_siriRingSoft.sublayers.firstObject;
    _siriGradMid  = (CAGradientLayer *)_siriRingMid.sublayers.firstObject;
    _siriGradCore = (CAGradientLayer *)_siriRingCore.sublayers.firstObject;

    [self syncSiriGeometry];
}

- (void)applySiriGeometryToRing:(CALayer *)ring
                     baseWidths:(const CGFloat *)baseWidths
                          count:(NSUInteger)count
                          scale:(CGFloat)scale
                          frame:(CGRect)b
                      gradFrame:(CGRect)gradFrame {
    if (ring == nil) return;
    ring.frame = b;
    CALayer *mask = ring.mask;
    if (mask) {
        mask.frame = b;
        NSArray *subs = mask.sublayers;
        for (NSUInteger i = 0; i < subs.count && i < count; i++) {
            CAShapeLayer *s = (CAShapeLayer *)subs[i];
            s.frame = b;
            s.lineWidth = baseWidths[i] * scale;
            s.path = _maskLayer.path;
        }
    }
    for (CALayer *sub in ring.sublayers) {
        if ([sub isKindOfClass:[CAGradientLayer class]]) {
            sub.frame = gradFrame;
        }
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

    static const CGFloat wSoft[] = { 18.0, 26.0, 36.0, 48.0, 64.0 };
    static const CGFloat wMid[] = { 8.0, 13.0, 20.0 };
    static const CGFloat wCore[] = { 2.6, 5.0 };
    [self applySiriGeometryToRing:_siriRingSoft baseWidths:wSoft count:5 scale:wscale frame:b gradFrame:gradFrame];
    [self applySiriGeometryToRing:_siriRingMid  baseWidths:wMid  count:3 scale:wscale frame:b gradFrame:gradFrame];
    [self applySiriGeometryToRing:_siriRingCore baseWidths:wCore count:2 scale:wscale frame:b gradFrame:gradFrame];
}

- (void)applySiriGlow {
    _gradientLayer.hidden = YES;
    _strokeLayer.hidden = YES;
    _strokeLayer2.hidden = YES;
    [self buildSiriLayersIfNeeded];
    [self syncSiriGeometry];
    _siriRoot.hidden = NO;
}

- (void)hideSiriGlow {
    if (_siriRoot == nil) return;
    _siriRoot.hidden = YES;
    [_siriRoot removeAllAnimations];
    [_siriRingSoft removeAllAnimations];
    [_siriRingMid removeAllAnimations];
    [_siriRingCore removeAllAnimations];
    [_siriGradSoft removeAllAnimations];
    [_siriGradMid removeAllAnimations];
    [_siriGradCore removeAllAnimations];
}

- (void)animateSiriGradient:(CAGradientLayer *)grad
                       ring:(CALayer *)ring
                   duration:(CGFloat)duration
                  clockwise:(BOOL)clockwise
                     wobble:(CGFloat)wobble
                  breathMin:(CGFloat)breathMin
             breathDuration:(CGFloat)breathDuration {
    if (grad == nil || ring == nil) return;
    [grad removeAllAnimations];
    [ring removeAllAnimations];

    // 色相沿屏幕边缘绕圈流动
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:BMStr("transform.rotation.z")];
    spin.fromValue = @(0.0);
    spin.toValue = @(clockwise ? (-2.0 * M_PI) : (2.0 * M_PI));
    spin.duration = duration;
    spin.repeatCount = HUGE_VALF;
    spin.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    spin.removedOnCompletion = NO;
    [grad addAnimation:spin forKey:BMStr("siriSpin")];

    // 光心缓慢游走：色块分布不规则晃动，呈液态极光感而非规整色环
    CGPoint c = grad.position;
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    if (!isfinite(side) || side < 10.0) side = 390.0;
    CGFloat amp = wobble * side;
    CAKeyframeAnimation *wander = [CAKeyframeAnimation animationWithKeyPath:BMStr("position")];
    wander.values = @[
        [NSValue valueWithCGPoint:c],
        [NSValue valueWithCGPoint:CGPointMake(c.x + amp, c.y + amp * 0.6)],
        [NSValue valueWithCGPoint:CGPointMake(c.x - amp * 0.7, c.y + amp)],
        [NSValue valueWithCGPoint:CGPointMake(c.x - amp, c.y - amp * 0.55)],
        [NSValue valueWithCGPoint:CGPointMake(c.x + amp * 0.6, c.y - amp * 0.85)],
        [NSValue valueWithCGPoint:c]
    ];
    wander.duration = duration * 0.72;
    wander.repeatCount = HUGE_VALF;
    wander.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    wander.removedOnCompletion = NO;
    [grad addAnimation:wander forKey:BMStr("siriWander")];

    // 呼吸明暗：三圈周期错开，叠出起伏的呼吸感
    CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
    breath.fromValue = @(breathMin);
    breath.toValue = @(1.0);
    breath.duration = breathDuration;
    breath.repeatCount = HUGE_VALF;
    breath.autoreverses = YES;
    breath.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    breath.removedOnCompletion = NO;
    [ring addAnimation:breath forKey:BMStr("siriBreath")];
}

- (void)startSiriAnimations {
    if (_siriRoot == nil || _siriRoot.hidden) return;
    [self animateSiriGradient:_siriGradSoft ring:_siriRingSoft
                     duration:13.0 clockwise:YES wobble:0.052
                    breathMin:0.62 breathDuration:2.8];
    [self animateSiriGradient:_siriGradMid ring:_siriRingMid
                     duration:8.6 clockwise:NO wobble:0.080
                    breathMin:0.48 breathDuration:3.6];
    [self animateSiriGradient:_siriGradCore ring:_siriRingCore
                     duration:6.2 clockwise:YES wobble:0.036
                    breathMin:0.82 breathDuration:2.0];
}

- (void)applyDashPatternTo:(CAShapeLayer *)layer {
    if ((_cachedMode == 2 || _cachedMode == 12) && layer == _strokeLayer) {
        // 流星：单珠环绕，间隙 = 周长 - 珠长
        CGFloat perimeter = [self perimeter];
        CGFloat bead = _cachedBeadSize * 2.4;
        CGFloat gap = MAX(2.0, perimeter - bead);
        layer.lineDashPattern = @[ @(bead), @(gap) ];
    } else if (_cachedMode == 7) {
        // 屏幕流水：左右各一条独立灯条，在顶部中心相接，条长由灯条长短控制
        CGFloat perimeter = [self perimeter];
        CGFloat bead = _cachedBeadSize * 10.0;
        CGFloat gap = MAX(2.0, perimeter - bead);
        layer.lineDashPattern = @[ @(bead), @(gap) ];
    } else if (_cachedMode == 13 || _cachedMode == 14 || _cachedMode == 15) {
        // 环绕跑马灯 / 双向对流 / 乒乓往返：一条长光带，长度按周长比例取
        CGFloat perimeter = [self perimeter];
        CGFloat ratio = 0.22;
        if (_cachedMode == 14) ratio = 0.16;
        if (_cachedMode == 15) ratio = 0.18;
        CGFloat bead = MAX(8.0, perimeter * ratio);
        CGFloat gap = MAX(2.0, perimeter - bead);
        layer.lineDashPattern = @[ @(bead), @(gap) ];
    } else if (_cachedMode == 3 || _cachedMode == 4 || _cachedMode == 5 ||
               _cachedMode == 8 || _cachedMode == 9 ||
               _cachedMode == 10 || _cachedMode == 11) {
        // 霓虹 / 氛围 / 爆闪 / 静止 / 七彩系列：整圈连续灯条，不用灯珠虚线
        layer.lineDashPattern = nil;
    } else {
        layer.lineDashPattern = @[ @(_cachedBeadSize), @(_cachedBeadGap) ];
    }
}

- (void)restartAnimations {
    [_maskLayer removeAllAnimations];
    [_strokeLayer removeAllAnimations];
    [_strokeLayer2 removeAllAnimations];
    [_gradientLayer removeAllAnimations];
    [_siriRingSoft removeAllAnimations];
    [_siriRingMid removeAllAnimations];
    [_siriRingCore removeAllAnimations];
    [_siriGradSoft removeAllAnimations];
    [_siriGradMid removeAllAnimations];
    [_siriGradCore removeAllAnimations];

    CGFloat perimeter = [self perimeter];
    if (perimeter <= 0) return;

    [self applyDashPatternTo:_maskLayer];
    [self applyDashPatternTo:_strokeLayer];
    [self applyDashPatternTo:_strokeLayer2];

    // 复位路径起止（屏幕流水灯会临时改写 strokeStart / strokeEnd）
    for (CAShapeLayer *sl in @[_strokeLayer, _strokeLayer2]) {
        sl.strokeStart = 0.0;
        sl.strokeEnd = 1.0;
    }

    NSInteger m = _cachedMode;

    if (m == 11 && !_cachedForceFlash) {
        // Siri 边缘流光：独立多层动画，不走描边 / 虚线滚动
        if (_siriRoot != nil && !_siriRoot.hidden) [self startSiriAnimations];
        return;
    }

    // 滚动一圈时长：速度 0 → 10s（慢），速度 1 → 1.6s（快）
    CGFloat scrollDuration = 10.0 - _cachedSpeed * 8.4;
    // 充电 / 通知状态下可暂停滚动（保留呼吸或静态灯效）
    BOOL stateActive = self.notifyActive || self.progressVisible;
    BOOL skipScroll = _cachedPauseOnState && stateActive;
    BOOL scrollable = (m == 0 || m == 1 || m == 2 || m == 6 || m == 12) && !_cachedForceFlash;

    if (scrollable && !skipScroll) {
        CAShapeLayer *active = (m == 0 || m == 6) ? _maskLayer : _strokeLayer;
        CGFloat phase = -perimeter; // 负值沿路径正向（顺时针）推进
        if (_cachedDirection == 1) phase = perimeter; // 逆时针
        CABasicAnimation *scroll = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
        // 七彩追光流星（模式 12）：每次启动随机选起跑珠位置，不再每次回主屏都从左上角出发
        CGFloat startOffset = 0.0;
        if (m == 12) {
            startOffset = ((CGFloat)arc4random_uniform(10000) / 10000.0) * perimeter;
        }
        scroll.fromValue = @(startOffset);
        scroll.toValue = @(startOffset + phase);
        scroll.duration = scrollDuration;
        scroll.repeatCount = HUGE_VALF;
        scroll.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        scroll.removedOnCompletion = NO;
        [active addAnimation:scroll forKey:BMStr("scroll")];
    }

    if (_cachedForceFlash) {
        // 低电量红色快闪：透明度急促起伏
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

    if (m == 7) {
        // 屏幕流水：两条路径均从顶部中心出发，右股顺时针、左股逆时针，等速流动；
        // 条长由灯条长短（BMBeadSize）控制。路径起点即顶部中心，无需周长比例锚点。
        CGFloat p = perimeter;

        // 右股：沿顺时针路径向前
        _strokeLayer.strokeStart = 0.0;
        _strokeLayer.strokeEnd = 1.0;
        CABasicAnimation *right = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
        right.fromValue = @(0.0);
        right.toValue = @(-p);
        right.duration = scrollDuration;
        right.repeatCount = HUGE_VALF;
        right.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        right.removedOnCompletion = NO;
        [_strokeLayer addAnimation:right forKey:BMStr("flow")];

        // 左股：沿逆时针路径向前
        _strokeLayer2.strokeStart = 0.0;
        _strokeLayer2.strokeEnd = 1.0;
        CABasicAnimation *left = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
        left.fromValue = @(0.0);
        left.toValue = @(-p);
        left.duration = scrollDuration;
        left.repeatCount = HUGE_VALF;
        left.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        left.removedOnCompletion = NO;
        [_strokeLayer2 addAnimation:left forKey:BMStr("flow")];

        // 配色方案：两股灯条沿调色板循环换色（速度滑杆控制换色快慢）
        NSArray<UIColor *> *palette = BMFlowPalette(_cachedFlowScheme);
        if (palette.count > 1) {
            NSMutableArray<id> *cycleColors = [NSMutableArray array];
            for (UIColor *pc in palette) [cycleColors addObject:(id)pc.CGColor];
            [cycleColors addObject:(id)[palette[0] CGColor]];
            CGFloat cycleDuration = 7.0 - _cachedSpeed * 5.0;
            CAKeyframeAnimation *hue = [CAKeyframeAnimation animationWithKeyPath:BMStr("strokeColor")];
            hue.values = cycleColors;
            hue.duration = cycleDuration;
            hue.repeatCount = HUGE_VALF;
            hue.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
            hue.removedOnCompletion = NO;
            for (CAShapeLayer *sl in @[_strokeLayer, _strokeLayer2]) {
                [sl addAnimation:hue forKey:BMStr("hueCycle")];
            }
        }
    }

    if (m == 13) {
        // 环绕跑马灯：长光带沿边框匀速跑一整圈
        CABasicAnimation *run = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
        run.fromValue = @(0.0);
        run.toValue = @(_cachedDirection == 1 ? perimeter : -perimeter);
        run.duration = scrollDuration;
        run.repeatCount = HUGE_VALF;
        run.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        run.removedOnCompletion = NO;
        [_strokeLayer addAnimation:run forKey:BMStr("run")];
    } else if (m == 14) {
        // 双向对流：两股反向等速，绕圈碰头后继续
        CABasicAnimation *fwd = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
        fwd.fromValue = @(0.0);
        fwd.toValue = @(-perimeter);
        fwd.duration = scrollDuration;
        fwd.repeatCount = HUGE_VALF;
        fwd.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        fwd.removedOnCompletion = NO;
        [_strokeLayer addAnimation:fwd forKey:BMStr("flowA")];

        CABasicAnimation *bwd = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
        bwd.fromValue = @(0.0);
        bwd.toValue = @(perimeter);
        bwd.duration = scrollDuration;
        bwd.repeatCount = HUGE_VALF;
        bwd.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        bwd.removedOnCompletion = NO;
        [_strokeLayer2 addAnimation:bwd forKey:BMStr("flowB")];
    } else if (m == 15) {
        // 乒乓往返：跑到路径末端自动折返
        CABasicAnimation *ping = [CABasicAnimation animationWithKeyPath:BMStr("lineDashPhase")];
        ping.fromValue = @(0.0);
        ping.toValue = @(-perimeter);
        ping.duration = scrollDuration * 0.5;
        ping.repeatCount = HUGE_VALF;
        ping.autoreverses = YES;
        ping.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        ping.removedOnCompletion = NO;
        [_strokeLayer addAnimation:ping forKey:BMStr("pingpong")];
    }

    if (m == 1) {
        // 呼吸灯：透明度缓慢起伏，呼吸频率独立调速
        CGFloat duration = 1.8 / (0.4 + _cachedBreathSpeed);
        CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
        breath.fromValue = @(0.22);
        breath.toValue = @(1.0);
        breath.duration = duration;
        breath.repeatCount = HUGE_VALF;
        breath.autoreverses = YES;
        breath.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        breath.removedOnCompletion = NO;
        [_strokeLayer addAnimation:breath forKey:BMStr("breath")];
    } else if (m == 3) {
        // 霓虹灯：高亮灯管明暗缓慢脉动
        CGFloat duration = 2.4 / (0.3 + _cachedBreathSpeed);
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
        pulse.fromValue = @(0.55);
        pulse.toValue = @(1.0);
        pulse.duration = duration;
        pulse.repeatCount = HUGE_VALF;
        pulse.autoreverses = YES;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        pulse.removedOnCompletion = NO;
        [_strokeLayer addAnimation:pulse forKey:BMStr("neon")];
    } else if (m == 4) {
        // 氛围灯：低亮度、大范围柔光，极缓慢起伏
        CGFloat duration = 3.2 / (0.3 + _cachedBreathSpeed);
        CABasicAnimation *ambient = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
        ambient.fromValue = @(0.22);
        ambient.toValue = @(0.5);
        ambient.duration = duration;
        ambient.repeatCount = HUGE_VALF;
        ambient.autoreverses = YES;
        ambient.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        ambient.removedOnCompletion = NO;
        [_strokeLayer addAnimation:ambient forKey:BMStr("ambient")];
    } else if (m == 5) {
        // 爆闪灯：高速通断，硬切无缓动
        CABasicAnimation *strobe = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
        strobe.fromValue = @(1.0);
        strobe.toValue = @(0.06);
        strobe.duration = 0.12;
        strobe.repeatCount = HUGE_VALF;
        strobe.autoreverses = YES;
        strobe.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        strobe.removedOnCompletion = NO;
        [_strokeLayer addAnimation:strobe forKey:BMStr("strobe")];
    } else if (m == 9 || m == 10 || m == 12) {
        // 七彩系列：颜色沿七色调色板自动循环切换（速度滑杆控制换色快慢）
        NSArray<UIColor *> *rainbow = BMRainbowPalette();
        NSMutableArray<id> *cgColors = [NSMutableArray array];
        for (UIColor *c in rainbow) [cgColors addObject:(id)c.CGColor];
        [cgColors addObject:(id)[rainbow[0] CGColor]];
        // 换色一圈时长：速度 0 → 7s（慢），速度 1 → 2s（快）
        CGFloat cycleDuration = 7.0 - _cachedSpeed * 5.0;

        CAKeyframeAnimation *hue = [CAKeyframeAnimation animationWithKeyPath:BMStr("strokeColor")];
        hue.values = cgColors;
        hue.duration = cycleDuration;
        hue.repeatCount = HUGE_VALF;
        hue.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        hue.removedOnCompletion = NO;
        [_strokeLayer addAnimation:hue forKey:BMStr("hueCycle")];

        if (m == 9) {
            // 七彩呼吸：叠加透明度呼吸起伏
            CGFloat breathDuration = 1.8 / (0.4 + _cachedBreathSpeed);
            CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
            breath.fromValue = @(0.25);
            breath.toValue = @(1.0);
            breath.duration = breathDuration;
            breath.repeatCount = HUGE_VALF;
            breath.autoreverses = YES;
            breath.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            breath.removedOnCompletion = NO;
            [_strokeLayer addAnimation:breath forKey:BMStr("breath")];
        } else if (m == 10) {
            // 七彩爆闪：叠加高速硬切通断，每闪换一色
            CABasicAnimation *strobe = [CABasicAnimation animationWithKeyPath:BMStr("opacity")];
            strobe.fromValue = @(1.0);
            strobe.toValue = @(0.06);
            strobe.duration = 0.12;
            strobe.repeatCount = HUGE_VALF;
            strobe.autoreverses = YES;
            strobe.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
            strobe.removedOnCompletion = NO;
            [_strokeLayer addAnimation:strobe forKey:BMStr("strobe")];
            hue.duration = 0.12 * 7.0; // 七次闪烁走完一色循环
        }
    }
    // m == 8 常亮静止：不添加任何动画，保持静态灯环
}

- (void)syncProgress {
    // 充电电量进度环已按需求移除，仅保留状态占位
}

- (void)setProgressLevel:(CGFloat)progressLevel {
    _progressLevel = progressLevel;
}

- (void)pauseAnimations {
    [_maskLayer removeAllAnimations];
    [_strokeLayer removeAllAnimations];
    [_strokeLayer2 removeAllAnimations];
    [_gradientLayer removeAllAnimations];
    [_siriRoot removeAllAnimations];
    [_siriRingSoft removeAllAnimations];
    [_siriRingMid removeAllAnimations];
    [_siriRingCore removeAllAnimations];
    [_siriGradSoft removeAllAnimations];
    [_siriGradMid removeAllAnimations];
    [_siriGradCore removeAllAnimations];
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

- (CGFloat)currentScale {
    return 1.0;
}

- (CGFloat)currentCornerRadius {
    return 0.0;
}

/// 粗细：BMIslandWidth 为 0 时跟随主灯带
- (CGFloat)currentLineWidth {
    CGFloat w = [BMPrefs doubleKey:BMIslandWidth default:0.0];
    if (!isfinite(w) || w <= 0.0) {
        return [super currentLineWidth];
    }
    if (w < 1.0) w = 1.0;
    if (w > 12.0) w = 12.0;
    return w;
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

@end

// ============================================================================
// 叠加窗口：独立高阶层级（level 10000），主屏 / 锁屏 / 前台 App 之上都能显示
// 全程不接收触控（hitTest 恒返回 nil），不拦截系统与 App 触摸
// ============================================================================
@interface BMOverlayWindow : UIWindow
@end

@implementation BMOverlayWindow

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
    BOOL _prefsDirty;
    BOOL _notifyActive;
    __weak id _fgSceneHandle;
    NSTimer *_fgVerifyTimer;
}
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
    _prefsDirty = YES;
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
            [self cancelForegroundVerify];
            if (fgCount > 0) {
                // 仍有其它前台 App 场景（分屏关闭其一 / App 间切换）：保持在 App 内
                if (_fgSceneHandle == handle) _fgSceneHandle = nil;
                return;
            }
            // 场景集合暂时为空：推迟 0.25s 再确认，避开 App 切换瞬间的空窗
            [self scheduleForegroundVerify];
            return;
        }
        _fgSceneHandle = handle;
        [self cancelForegroundVerify];
        if (_inForegroundApp) return;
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
    [self cancelForegroundVerify];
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
    vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    w.rootViewController = vc;
    w.hidden = YES;
    _overlayWindow = w;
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

    CGFloat gap = [BMPrefs doubleKey:BMIslandGap default:2.0];
    if (!isfinite(gap) || gap < 0.0) gap = 0.0;
    if (gap > 8.0) gap = 8.0;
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

/// 岛环挂载：显示规则与主灯带一致（主屏/锁屏常显，App 内隐藏，来消息跟着切七彩渐变）
- (void)syncIslandOverlay:(BOOL)show win:(BMOverlayWindow *)win {
    UIView *host = win.rootViewController.view ?: (UIView *)win;
    if (!show || !win || !host) {
        if (_islandView) {
            [_islandView pauseAnimations];
            [_islandView removeFromSuperview];
            _islandView = nil;
        }
        return;
    }
    if (!_islandView) {
        _islandView = [[BMIslandView alloc] initWithFrame:CGRectZero];
        _islandView.userInteractionEnabled = NO;
    }
    CGFloat width = [_islandView currentLineWidth];
    CGRect f = [self islandFrameInWindow:win lineWidth:width];
    if (CGRectIsEmpty(f)) {
        [_islandView pauseAnimations];
        [_islandView removeFromSuperview];
        _islandView = nil;
        return;
    }
    if (_islandView.superview != host) {
        [host addSubview:_islandView];
    }
    if (!CGRectEqualToRect(_islandView.frame, f)) {
        _islandView.frame = f;
    }
    [host bringSubviewToFront:_islandView];
}

- (void)detachBorder {
    if (_borderView) {
        [_borderView pauseAnimations];
        [_borderView removeFromSuperview];
        _borderView = nil;
    }
}

- (void)detachIsland {
    if (_islandView) {
        [_islandView pauseAnimations];
        [_islandView removeFromSuperview];
        _islandView = nil;
    }
}

- (void)detachOverlay {
    [self detachBorder];
    [self detachIsland];
    if (_overlayWindow) {
        _overlayWindow.hidden = YES;
    }
}

- (void)evaluateVisibility {
    if (!_sbReady) return;
    BOOL enabled = [BMPrefs boolKey:kBMEnabled default:YES];
    BOOL night = [self isNightTime];
    BOOL nightDim = night && [BMPrefs boolKey:BMNightDim default:NO];
    BOOL nightOff = night && !nightDim;   // 夜间整圈关闭

    // 固定显示规则：主屏 / 锁屏常显追光流星；前台 App 隐藏；来消息瞬间任何界面都亮七彩渐变
    BOOL baseShow = (_locked || !_inForegroundApp);
    BOOL show = enabled && !nightOff && (_notifyActive || baseShow);
    BOOL lowFlash = [BMPrefs boolKey:kBMLowPowerFlash default:YES] && _lowPower;

    if (!show) {
        [self detachOverlay];
        return;
    }
    BMOverlayWindow *win = [self overlayWindowIfNeeded];
    if (!win) return;

    [self ensureOverlayAttached];

    if (_borderView) {
        _borderView.forceFlash = lowFlash && !_notifyActive;   // 来消息渐变优先于低电量红闪
        _borderView.nightDimmed = nightDim;
        _borderView.notifyActive = _notifyActive;             // 11 七彩渐变 / 12 追光流星
        _borderView.progressVisible = NO;
        if (_prefsDirty || [_borderView configChanged]) {
            [_borderView reloadConfig];
        }
        _borderView.hidden = NO;
    }

    BOOL islandOn = [BMPrefs boolKey:BMIslandEnabled default:NO];
    [self syncIslandOverlay:islandOn win:win];
    if (islandOn && _islandView) {
        _islandView.forceFlash = lowFlash && !_notifyActive;
        _islandView.nightDimmed = nightDim;
        _islandView.notifyActive = _notifyActive;
        if (_prefsDirty || [_islandView configChanged]) {
            [_islandView reloadConfig];
        }
        _islandView.hidden = NO;
    }

    _prefsDirty = NO;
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

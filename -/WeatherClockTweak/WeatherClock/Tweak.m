#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "WeatherClockView.h"
#import "WeatherClockPrefs.h"
#import <signal.h>
#import <execinfo.h>
#import <fcntl.h>
#import <unistd.h>
#import <string.h>
#import <sys/stat.h>

#pragma mark - 崩溃采集（把异常/信号栈写入文件，便于离线定位）

// 候选可写路径，依次尝试
static const char *wc_log_paths[] = {
    "/var/mobile/Documents/WCCrash.log",
    "/tmp/WCCrash.log",
    "/var/mobile/WCCrash.log",
};

static void wc_crash_write(const char *msg, size_t len) {
    for (size_t i = 0; i < sizeof(wc_log_paths) / sizeof(wc_log_paths[0]); i++) {
        const char *path = wc_log_paths[i];
        // 确保所在目录存在
        char dir[256];
        snprintf(dir, sizeof(dir), "%s", path);
        char *slash = strrchr(dir, '/');
        if (slash) { *slash = '\0'; mkdir(dir, 0755); }
        int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) { write(fd, msg, len); close(fd); return; }
    }
}

static void wc_log_line(const char *line) {
    wc_crash_write(line, strlen(line));
    wc_crash_write("\n", 1);
}

static void wc_dump_backtrace(void) {
    void *callstack[40];
    int cnt = backtrace(callstack, 40);
    char buf[64];
    for (int i = 0; i < cnt; i++) {
        int n = snprintf(buf, sizeof(buf), "  #%02d  %p\n", i, callstack[i]);
        wc_crash_write(buf, n);
    }
}

static void wc_signal_handler(int sig) {
    char buf[128];
    int n = snprintf(buf, sizeof(buf), "\n==== signal %d (%s) ====\n", sig, strsignal(sig));
    wc_crash_write(buf, n);
    wc_dump_backtrace();
    signal(sig, SIG_DFL);
    raise(sig);
}

static void wc_ns_exception_handler(NSException *e) {
    const char *name = e.name.UTF8String ?: "?";
    const char *reason = e.reason.UTF8String ?: "?";
    char buf[1024];
    int n = snprintf(buf, sizeof(buf), "\n==== NSException ====\nname: %s\nreason: %s\n", name, reason);
    wc_crash_write(buf, n);
    wc_dump_backtrace();
}

static void wc_install_crash_guard(void) {
    NSSetUncaughtExceptionHandler(&wc_ns_exception_handler);
    int sigs[] = {SIGABRT, SIGSEGV, SIGBUS, SIGTRAP, SIGILL, SIGFPE};
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
        signal(sigs[i], wc_signal_handler);
    }
    wc_log_line("[guard] crash guard installed");
}

#pragma mark - 诊断日志（dump 状态栏层级，定位时间控件）

static const char *wc_debug_paths[] = {
    "/var/mobile/Documents/WCDebug.log",
    "/tmp/WCDebug.log",
};

static void wc_debug_write(NSString *msg) {
    const char *b = msg.UTF8String ?: "";
    for (size_t i = 0; i < sizeof(wc_debug_paths) / sizeof(wc_debug_paths[0]); i++) {
        const char *path = wc_debug_paths[i];
        int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) { write(fd, b, strlen(b)); write(fd, "\n", 1); close(fd); return; }
    }
}

#pragma mark - 层叠窗口

/// 状态栏之上的透明拦截窗口：只拦截时间区域与卡片区域的触摸，其余位置放行给系统
@interface WCCatcherWindow : UIWindow
@property (nonatomic, weak) UIView *tapRegion;
@property (nonatomic, weak) UIView *panelView;
@property (nonatomic, weak) UIView *timeRegion;
@property (nonatomic, assign) BOOL fallbackEnabled;
@end

@implementation WCCatcherWindow

/// 不抢占键盘焦点
- (BOOL)canBecomeKeyWindow { return NO; }

- (BOOL)wc_pointInside:(UIView *)view point:(CGPoint)point {
    if (!view || view.hidden || view.alpha < 0.01 || !view.superview) return NO;
    CGPoint p = [view convertPoint:point fromView:nil];  // nil = 窗口坐标系
    return CGRectContainsPoint(view.bounds, p);
}

/// 落在真实时间视图内时放行给系统；卡片区域、热区拦截；其余位置放行系统（不吞触摸，保证桌面滑动）
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if ([self wc_pointInside:self.timeRegion point:point]) return nil;
    BOOL inPanel = [self wc_pointInside:self.panelView point:point];
    if (inPanel) {
        UIView *hit = [super hitTest:point withEvent:event];
        return (hit == self || !hit) ? nil : hit;
    }
    BOOL inTap = self.fallbackEnabled && [self wc_pointInside:self.tapRegion point:point];
    if (inTap) {
        UIView *hit = [super hitTest:point withEvent:event];
        return (hit == self || !hit) ? nil : hit;
    }
    return nil;
}

@end

#pragma mark - 控制器

@interface WeatherClockController : NSObject
+ (instancetype)shared;
+ (void)wc_installSendEventHook;
- (void)startup;
- (void)wc_handleOutsideTouch:(UIEvent *)event window:(UIWindow *)window;
- (void)wc_handleRemoteTapBlank;
- (void)wc_playIslandPop;
- (void)wc_applyCardPosition;
- (void)wc_playFadeIn;
- (BOOL)wc_islandMode;
@end

@implementation WeatherClockController {
    WCCatcherWindow *_win;
    UIView *_catcher;
    UITapGestureRecognizer *_tap;
    UILongPressGestureRecognizer *_longPress;
    __weak UIView *_timeView;
    NSArray<UIGestureRecognizer *> *_timeGestures;
    dispatch_source_t _reprobeTimer;
    WeatherClockView *_panel;
    NSTimeInterval _panelBornAt;
    BOOL _popOnShow;   // 灵动岛模式下播放弹出动画
    NSLayoutConstraint *_cardLeading;   // 左缘定位（两种模式共用，仅改 constant）
    NSLayoutConstraint *_cardTop;
}

+ (instancetype)shared {
    static WeatherClockController *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // 开启设备朝向上报，UIDevice.orientation 才会随横竖握更新
        [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self
               selector:@selector(preferencesChanged)
                   name:NSUserDefaultsDidChangeNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UIApplicationDidEnterBackgroundNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UIApplicationWillResignActiveNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UISceneDidDisconnectNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UISceneWillDeactivateNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(ensureOverlay)
                   name:UIApplicationWillEnterForegroundNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(orientationChanged)
                   name:UIDeviceOrientationDidChangeNotification
                 object:nil];
        // 低频定时复查：系统时间视图可能在主屏/锁屏/切 App 时重建，重新挂载真视图手势
        __weak typeof(self) weakSelf = self;
        _reprobeTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(_reprobeTimer, dispatch_time(DISPATCH_TIME_NOW, 2.0 * NSEC_PER_SEC), 2.0 * NSEC_PER_SEC, 0);
        dispatch_source_set_event_handler(_reprobeTimer, ^{ [weakSelf wc_reprobeTimeTarget]; });
        dispatch_resume(_reprobeTimer);
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

/// 场景退出/断开/失活：隐藏并释放窗口与面板，避免层级切换后残留野指针
- (void)teardown {
    @try {
        if (_reprobeTimer) { dispatch_source_cancel(_reprobeTimer); _reprobeTimer = nil; }
        [self wc_detachTimeGestures];
        if (_panel) {
            [_panel stopTicker];
            [_panel removeFromSuperview];
            _panel = nil;
        }
        if (_win) {
            _win.panelView = nil;
            _win.tapRegion = nil;
            _win.timeRegion = nil;
            [_win.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
            _win.hidden = YES;
        }
        _win = nil;
        _catcher = nil;
        _tap = nil;
        _longPress = nil;
    } @catch (NSException *e) { }
}

- (void)ensureOverlay {
    if (_win) return;
    @try { [self setupOverlay]; } @catch (NSException *e) { }
}

#pragma mark 启动

- (void)startup {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        wc_log_line("[guard] overlay setup begin");
        @try {
            [[WeatherClockController class] wc_installSendEventHook];
            [self setupOverlay];
            [self wc_dumpHierarchy];
        } @catch (NSException *e) { }
    });
}

- (void)setupOverlay {
    if (_win) return;
    // 总开关关闭：不建拦截窗口，状态栏触摸完全放行给系统
    if (![WCPPrefs boolForKey:kWCEnabled default:YES]) return;

    @try {
        // 优先挂到当前活跃的 UIWindowScene，否则退回 initWithFrame
        UIWindowScene *scene = nil;
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            if (s.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)s; break; }
            if (!scene) scene = (UIWindowScene *)s;
        }

        if (scene) {
            _win = [[WCCatcherWindow alloc] initWithWindowScene:scene];
            _win.frame = scene.coordinateSpace.bounds;
        } else {
            _win = [[WCCatcherWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        }

        _win.windowLevel = UIWindowLevelStatusBar + 2;
        _win.backgroundColor = [UIColor clearColor];

        // 触发热区矩形：状态栏时间块位置
        CGRect zone = [self wc_zoneRect];
        _catcher = [[UIView alloc] initWithFrame:zone];
        _catcher.userInteractionEnabled = YES;
        [_win addSubview:_catcher];
        [self wc_refreshZonePreview];

        _win.fallbackEnabled = YES;
        _win.tapRegion = _catcher;
        [self wc_rebuildGesture];
        [self wc_attachTimeView];
        [self wc_refreshCatchable];
        _win.hidden = NO;
    } @catch (NSException *e) {
        _win = nil;
        _catcher = nil;
    }
}

/// 按设置的呼出方式在指定视图上安装手势：单击 / 双击 / 长按，返回装好的手势
- (NSArray<UIGestureRecognizer *> *)wc_gesturesForView:(UIView *)v {
    NSMutableArray<UIGestureRecognizer *> *g = [NSMutableArray array];
    NSString *mode = [WCPPrefs stringForKey:kWCGestureMode default:@"single"];
    if ([mode isEqualToString:@"long"]) {
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        lp.minimumPressDuration = 0.35;
        [v addGestureRecognizer:lp];
        [g addObject:lp];
    } else {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.numberOfTapsRequired = [mode isEqualToString:@"double"] ? 2 : 1;
        [v addGestureRecognizer:tap];
        [g addObject:tap];
    }
    return g;
}

/// 兜底矩形热区上的手势（真视图缺失/重建期间仍可呼出）
- (void)wc_rebuildGesture {
    if (!_catcher) return;
    if (_tap) { [_catcher removeGestureRecognizer:_tap]; _tap = nil; }
    if (_longPress) { [_catcher removeGestureRecognizer:_longPress]; _longPress = nil; }
    if (!_win.fallbackEnabled) return;

    NSArray<UIGestureRecognizer *> *gs = [self wc_gesturesForView:_catcher];
    for (UIGestureRecognizer *g in gs) {
        if ([g isKindOfClass:[UITapGestureRecognizer class]]) _tap = (UITapGestureRecognizer *)g;
        else if ([g isKindOfClass:[UILongPressGestureRecognizer class]]) _longPress = (UILongPressGestureRecognizer *)g;
    }
}

#pragma mark 真实时间视图定位（优先）+ 热区兜底

/// 判断文本是否为状态栏时间（24h "14:05" / 12h "2:05 PM"）
- (BOOL)wc_textIsTime:(NSString *)text {
    if (text.length == 0) return NO;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\d{1,2}:\\d{2}" options:0 error:nil];
    return [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

/// 触发热区矩形（状态栏时间块位置，pt；数值由设置页可调）
- (CGRect)wc_zoneRect {
    CGFloat x = (CGFloat)[WCPPrefs integerForKey:kWCZoneX default:40];
    CGFloat y = (CGFloat)[WCPPrefs integerForKey:kWCZoneY default:18];
    CGFloat w = (CGFloat)[WCPPrefs integerForKey:kWCZoneW default:55];
    CGFloat h = (CGFloat)[WCPPrefs integerForKey:kWCZoneH default:25];
    if (w <= 0) w = 55;
    if (h <= 0) h = 25;
    return CGRectMake(x, y, w, h);
}

/// 热区预览：开关开启时用红色半透明标出，否则保持近乎透明
- (void)wc_refreshZonePreview {
    if (!_catcher) return;
    BOOL on = [WCPPrefs boolForKey:kWCZonePreview default:NO];
    _catcher.backgroundColor = on
        ? [UIColor colorWithRed:1.0 green:0.0 blue:0.0 alpha:0.35]
        : [UIColor colorWithWhite:0.5 alpha:0.001];
}

/// 候选是否位于顶部状态栏条带内（排除桌面挂件 y=72 与锁屏大时钟 高129）
- (BOOL)wc_isStatusBarCandidate:(UIView *)v {
    if (!v) return NO;
    CGRect f = v.frame;
    if (f.origin.y > 54) return NO;
    if (f.size.height > 40) return NO;
    return YES;
}

/// 递归在视图树里找时间显示视图：优先类名含 Time/Clock，其次文本匹配时间的 label
- (UIView *)wc_searchTimeView:(UIView *)view {
    if (!view) return nil;
    NSString *cls = NSStringFromClass([view class]);
    BOOL selfWidget = [cls hasPrefix:@"UnduoClock"];
    if (!selfWidget && ([cls containsString:@"Time"] || [cls containsString:@"Clock"]) && [self wc_isStatusBarCandidate:view]) return view;
    if ([view isKindOfClass:[UILabel class]] && [self wc_textIsTime:[(UILabel *)view text]] && [self wc_isStatusBarCandidate:view]) return view;
    for (UIView *sub in view.subviews) {
        UIView *hit = [self wc_searchTimeView:sub];
        if (hit) return hit;
    }
    return nil;
}

/// 遍历所有窗口定位真实时间视图（状态栏层级可能随主屏/锁屏/App 切换重建）
- (UIView *)wc_locateTimeView {
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
    for (UIWindow *w in windows) {
        UIView *hit = [self wc_searchTimeView:w];
        if (hit) return hit;
    }
    return nil;
}

- (void)wc_detachTimeGestures {
    for (UIGestureRecognizer *g in _timeGestures) {
        [g.view removeGestureRecognizer:g];
    }
    _timeGestures = nil;
    _timeView = nil;
}

/// 给真实时间视图挂手势；挂不上则保留兜底矩形热区
- (void)wc_attachTimeView {
    UIView *tv = [self wc_locateTimeView];
    if (!tv) { [self wc_detachTimeGestures]; if (_win) _win.timeRegion = nil; return; }
    if (_timeView == tv) { if (_win) _win.timeRegion = tv; return; }
    [self wc_detachTimeGestures];
    _timeView = tv;
    _timeGestures = [self wc_gesturesForView:tv];
    tv.userInteractionEnabled = YES;
    if (_win) _win.timeRegion = tv;
}

/// 定时复查：真视图丢失/重建后重新挂载，并同步放行区域
- (void)wc_reprobeTimeTarget {
    @try {
        [self wc_attachTimeView];
    } @catch (NSException *e) { }
}

#pragma mark 诊断 dump

- (id)wc_kvcSafe:(id)obj key:(NSString *)key {
    if (!obj) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

- (void)wc_dumpLayer:(CALayer *)layer depth:(NSInteger)depth out:(NSMutableString *)out {
    if (!layer) return;
    NSString *cls = NSStringFromClass([layer class]);
    NSString *nm = layer.name ?: @"";
    NSString *txt = @"";
    if ([layer isKindOfClass:[CATextLayer class]]) {
        id s = [(CATextLayer *)layer string];
        if ([s isKindOfClass:[NSString class]]) txt = s;
    }
    if (!txt.length) {
        id sv = [self wc_kvcSafe:layer key:@"text"];
        if ([sv isKindOfClass:[NSString class]]) txt = sv;
    }
    if (!txt.length) {
        id av = [self wc_kvcSafe:layer key:@"attributedText"];
        if ([av isKindOfClass:[NSAttributedString class]]) txt = [(NSAttributedString *)av string];
    }
    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [line appendString:@"  "];
    [line appendFormat:@"[L]%@%@%@", cls,
        nm.length ? [NSString stringWithFormat:@" name=%@", nm] : @"",
        txt.length ? [NSString stringWithFormat:@" text=%@", txt] : @""];
    [out appendFormat:@"%@\n", line];
    for (CALayer *sl in layer.sublayers) [self wc_dumpLayer:sl depth:depth + 1 out:out];
}

- (void)wc_dumpView:(UIView *)v depth:(NSInteger)depth out:(NSMutableString *)out {
    if (!v) return;
    NSString *cls = NSStringFromClass([v class]);
    NSString *txt = [v isKindOfClass:[UILabel class]] ? ((UILabel *)v).text : @"";
    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [line appendString:@"  "];
    [line appendFormat:@"%@ frame=(%.0f,%.0f,%.0f,%.0f) hidden=%d a=%.2f",
        cls, v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height, v.hidden, v.alpha];
    if (txt.length) [line appendFormat:@" text=%@", txt];
    [out appendFormat:@"%@\n", line];
    [self wc_dumpLayer:v.layer depth:depth + 1 out:out];
    for (UIView *sub in v.subviews) [self wc_dumpView:sub depth:depth + 1 out:out];
}

- (NSString *)wc_objDesc:(id)obj {
    if (!obj) return @"nil";
    if ([obj isKindOfClass:[UIView class]]) {
        UIView *v = obj;
        NSString *t = [v isKindOfClass:[UILabel class]] ? [(UILabel *)v text] : @"";
        return [NSString stringWithFormat:@"%@ frame=(%.0f,%.0f,%.0f,%.0f) hidden=%d a=%.2f%@",
            NSStringFromClass([v class]), v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height, v.hidden, v.alpha,
            t.length ? [NSString stringWithFormat:@" text=%@", t] : @""];
    }
    if ([obj isKindOfClass:[CALayer class]]) {
        CALayer *l = obj;
        return [NSString stringWithFormat:@"[L]%@", NSStringFromClass([l class])];
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSMutableString *s = [NSMutableString stringWithFormat:@"array(%lu): ", (unsigned long)[(NSArray *)obj count]];
        for (id x in (NSArray *)obj) [s appendFormat:@"[%@] ", x ? NSStringFromClass([x class]) : @"nil"];
        return s;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSMutableString *s = [NSMutableString stringWithFormat:@"dict(%lu): ", (unsigned long)[(NSDictionary *)obj count]];
        for (id k in [(NSDictionary *)obj allKeys]) { id x = [(NSDictionary *)obj objectForKey:k]; [s appendFormat:@"%@=%@ ", k, x ? NSStringFromClass([x class]) : @"nil"]; }
        return s;
    }
    return NSStringFromClass([obj class]);
}

- (void)wc_collectBarViews:(UIView *)v out:(NSMutableArray *)out seen:(NSMutableSet *)seen {
    if (!v) return;
    NSString *cls = NSStringFromClass([v class]);
    if ([cls containsString:@"StatusBar"]) {
        NSValue *key = [NSValue valueWithPointer:(__bridge const void *)v];
        if (![seen containsObject:key]) { [seen addObject:key]; [out addObject:v]; }
    }
    for (UIView *s in v.subviews) [self wc_collectBarViews:s out:out seen:seen];
}

- (void)wc_inspectStatusBarItems:(NSMutableString *)out {
    NSArray *containerKeys = @[@"items", @"itemControllers", @"statusBarItems", @"currentItems",
        @"itemsByIdentifier", @"itemControllersByIdentifier", @"timeItem", @"layoutStatusBar",
        @"foregroundView", @"_statusBarItems", @"statusBar"];
    NSArray *itemKeys = @[@"contentView", @"view", @"labelView", @"_contentView", @"_labelView",
        @"_label", @"_timeLabel", @"associatedView", @"subitemViews", @"titleView", @"textLabel",
        @"stringView", @"_stringView", @"_titleLabel"];
    NSMutableArray *bars = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in [(UIWindowScene *)scene windows]) [self wc_collectBarViews:w out:bars seen:seen];
    }
    [out appendFormat:@"\n===== status bar KVC inspect: %lu bar views =====\n", (unsigned long)bars.count];
    for (id bar in bars) {
        [out appendFormat:@"[BAR] %@\n", [self wc_objDesc:bar]];
        for (NSString *key in containerKeys) {
            id val = [self wc_kvcSafe:bar key:key];
            if (!val) continue;
            [out appendFormat:@"  kvc %@ -> %@\n", key, [self wc_objDesc:val]];
            NSArray *elems = nil;
            if ([val isKindOfClass:[NSArray class]]) elems = val;
            else if ([val isKindOfClass:[NSDictionary class]]) elems = [(NSDictionary *)val allValues];
            if (elems) {
                for (id it in elems) {
                    if (!it) continue;
                    [out appendFormat:@"    item %@\n", [self wc_objDesc:it]];
                    for (NSString *ik in itemKeys) {
                        id iv = [self wc_kvcSafe:it key:ik];
                        if (iv) [out appendFormat:@"      item.%@ -> %@\n", ik, [self wc_objDesc:iv]];
                    }
                }
            } else if (![val isKindOfClass:[UIView class]] && ![val isKindOfClass:[CALayer class]]) {
                for (NSString *ik in itemKeys) {
                    id iv = [self wc_kvcSafe:val key:ik];
                    if (iv) [out appendFormat:@"      val.%@ -> %@\n", ik, [self wc_objDesc:iv]];
                }
            }
        }
    }
}

- (void)wc_dumpHierarchy {
    NSMutableString *out = [NSMutableString string];
    [out appendString:@"\n===== WC hierarchy dump =====\n"];
    NSSet *scenes = [UIApplication sharedApplication].connectedScenes;
    for (UIScene *scene in scenes) {
        NSString *scls = NSStringFromClass([scene class]);
        [out appendFormat:@"scene %@ state=%ld\n", scls, (long)scene.activationState];
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                [out appendFormat:@"  window %@ frame=(%.0f,%.0f,%.0f,%.0f)\n",
                    NSStringFromClass([w class]), w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height];
                [self wc_dumpView:w depth:2 out:out];
            }
        }
    }
    UIView *hit = [self wc_locateTimeView];
    [out appendFormat:@"locateTimeView -> %@\n", hit ? NSStringFromClass([hit class]) : @"NOT FOUND"];

    // 探测状态栏私有类是否存在（静态类名探测）
    NSArray *cands = @[@"SBStatusBar", @"SBStatusBarTimeItemView", @"SBMainDisplaySceneLayoutStatusBarView",
        @"SBDigitalClockView", @"SBStatusBarTimeItem", @"_UIStatusBarTimeItem", @"UIStatusBar_Modern",
        @"SBStatusBarContainerView", @"SBStatusBarReusePoolWindow"];
    for (NSString *cn in cands) {
        Class c = NSClassFromString(cn);
        [out appendFormat:@"cand %@ -> %@\n", cn, c ? @"EXISTS" : @"no"];
    }
    [self wc_inspectStatusBarItems:out];
    wc_debug_write(out);
}

#pragma mark 方向判断

/// 当前是否处于横屏（横屏下状态栏布局不同，卡片定位会错乱，屏蔽呼出）
/// 注：插件注入 SpringBoard，connectedScenes 是 SB 自身场景，读不到前台 App 的界面方向，
/// 因此以设备物理朝向为主信号，再叠加窗口/场景/屏幕宽高比交叉印证。
- (BOOL)wc_isLandscape {
    @try {
        // 1) 设备物理朝向（横握手机即命中）
        UIDeviceOrientation od = [UIDevice currentDevice].orientation;
        if (od == UIDeviceOrientationLandscapeLeft || od == UIDeviceOrientationLandscapeRight) return YES;

        // 2) 窗口 / 场景 / 屏幕宽高比：横屏宽 > 高
        if (_win) {
            CGRect b = _win.bounds;
            if (b.size.width > b.size.height) return YES;
        }
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)s;
            CGRect b = ws.coordinateSpace.bounds;
            if (b.size.width > b.size.height) return YES;
            if (UIInterfaceOrientationIsLandscape(ws.interfaceOrientation)) return YES;
        }
        CGRect sb = [UIScreen mainScreen].bounds;
        if (sb.size.width > sb.size.height) return YES;

        // 3) 兜底：状态栏方向
        if (UIInterfaceOrientationIsLandscape([UIApplication sharedApplication].statusBarOrientation)) return YES;
        return NO;
    } @catch (NSException *e) { return NO; }
}

/// 按横屏状态禁用时间区触摸（横屏不呼出卡片）
- (void)wc_refreshCatchable {
    BOOL land = [self wc_isLandscape];
    if (_catcher) _catcher.userInteractionEnabled = !land;
}

/// 方向发生变化：转横屏时收起已展开卡片并屏蔽触摸
- (void)orientationChanged {
    [self wc_refreshCatchable];
    [self wc_reprobeTimeTarget];
}

#pragma mark 点击

- (void)handleTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (![WCPPrefs boolForKey:kWCEnabled default:YES]) return;
    if ([self wc_isLandscape]) return;   // 横屏屏蔽呼出
    [self ensureOverlay];
    [self togglePanel];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (![WCPPrefs boolForKey:kWCEnabled default:YES]) return;
    if ([self wc_isLandscape]) return;
    [self ensureOverlay];
    [self togglePanel];
}

#pragma mark 卡片

- (void)togglePanel {
    if (_panel && !_panel.hidden) [self hidePanel];
    else [self showPanel];
}

/// 灵动岛热区（屏幕坐标）：居中、贴顶，按屏幕尺寸等比换算，四边各放宽 6pt 便于点中
- (CGRect)wc_islandRect {
    CGRect b = [UIScreen mainScreen].bounds;
    CGFloat W = b.size.width, H = b.size.height;
    if (W <= 0 || H <= 0) return CGRectZero;
    CGFloat iw = MIN(126.0, W * 0.30);
    CGFloat ih = 37.0;
    CGRect r = CGRectMake(b.origin.x + (W - iw) / 2.0, b.origin.y + 11.0, iw, ih);
    return CGRectInset(r, -6.0, -6.0);
}

/// 点空白关闭：观察 sendEvent 触摸事件，不拦截事件，桌面滑动照常放行
- (void)wc_handleOutsideTouch:(UIEvent *)event window:(UIWindow *)window {
    UITouch *t = [event.allTouches anyObject];
    if (!t) return;
    if (!_panel || _panel.hidden) return;
    if (![WCPPrefs boolForKey:kWCTapOutsideDismiss default:YES]) return;
    // 呼出后短时间内不响应外部关闭，避免与呼出点击误冲突
    if (CACurrentMediaTime() - _panelBornAt < 0.25) return;
    // 仅在手指抬起（轻点结束）时判定关闭，避免按下/拖动误触发
    if (t.phase != UITouchPhaseEnded) return;
    CGPoint p = [t locationInView:_win];
    // 转到卡片本地坐标：命中卡片本体或其子视图则不关闭
    CGPoint local = [_panel convertPoint:p fromView:_win];
    UIView *hit = [_panel hitTest:local withEvent:event];
    if (!hit) [self hidePanel];
}

/// App 进程里的「空白轻点」经 Darwin 通知回到这里：条件满足就收起卡片
- (void)wc_handleRemoteTapBlank {
    if (!_panel || _panel.hidden) return;
    if (![WCPPrefs boolForKey:kWCTapOutsideDismiss default:YES]) return;
    if (CACurrentMediaTime() - _panelBornAt < 0.25) return;   // 与呼出点击错开
    [self hidePanel];
}

/// 交换 UIWindow sendEvent:，在事件正常分发后观察外部点击（不阻断事件传递）
static IMP _origSendEvent = NULL;
static void _wc_sendEvent(id self, SEL _cmd, UIEvent *event) {
    if (_origSendEvent) ((void (*)(id, SEL, UIEvent *))_origSendEvent)(self, _cmd, event);
    @try {
        [[WeatherClockController shared] wc_handleOutsideTouch:event window:(UIWindow *)self];
    } @catch (NSException *e) { }
}

+ (void)wc_installSendEventHook {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method m = class_getInstanceMethod([UIWindow class], @selector(sendEvent:));
        _origSendEvent = method_getImplementation(m);
        method_setImplementation(m, (IMP)_wc_sendEvent);
    });
}

// 卡片可见状态广播：App 内的点按监听据此决定是否上报「点空白」
static void wc_broadcast_card(BOOL shown) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        shown ? CFSTR("com.doubao.weatherclock.CardShown")
              : CFSTR("com.doubao.weatherclock.CardHidden"),
        NULL, NULL, true);
}

/// 灵动岛模式判定
- (BOOL)wc_islandMode {
    return [WCPPrefs boolForKey:kWCDynamicIsland default:NO] && ![self wc_isLandscape];
}

/// 常规位置：轻微放大淡入，不打扰
- (void)wc_playFadeIn {
    if (!_panel) return;
    _panel.transform = CGAffineTransformMakeScale(0.94, 0.94);
    _panel.alpha = 0.0;
    [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self->_panel.transform = CGAffineTransformIdentity;
        self->_panel.alpha = 1.0;
    } completion:^(BOOL finished) {
        self->_panel.transform = CGAffineTransformIdentity;
        self->_panel.alpha = 1.0;
    }];
}

/// 灵动岛式弹出：从灵动岛位置以小尺寸+胶囊圆角弹开，弹性放大到卡片原尺寸
- (void)wc_playIslandPop {
    if (!_panel || !_panel.superview) return;
    @try {
        [_panel.superview layoutIfNeeded];
        CGRect island = [self wc_islandRect];
        CGPoint cScreen = CGPointMake(CGRectGetMidX(island), CGRectGetMidY(island));
        CGPoint cWin = [_win convertPoint:cScreen fromWindow:nil];
        CGPoint cHost = [_panel.superview convertPoint:cWin fromView:_win];
        CGFloat dx = cHost.x - _panel.center.x;
        CGFloat dy = cHost.y - _panel.center.y;

        CALayer *layer = _panel.layer;
        layer.cornerRadius = 18.0;                       // 起手是胶囊形
        _panel.alpha = 0.0;
        _panel.transform = CGAffineTransformConcat(CGAffineTransformMakeTranslation(dx, dy),
                                                   CGAffineTransformMakeScale(0.12, 0.12));

        CABasicAnimation *radius = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
        radius.fromValue = @18.0;
        radius.toValue = @24.0;
        radius.duration = 0.55;
        radius.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [layer addAnimation:radius forKey:@"wc.pop.radius"];

        [UIView animateWithDuration:0.55 delay:0
             usingSpringWithDamping:0.62 initialSpringVelocity:0.6
                              options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                          animations:^{
            self->_panel.transform = CGAffineTransformIdentity;
            self->_panel.alpha = 1.0;
        } completion:^(BOOL finished) {
            layer.cornerRadius = 24.0;
            self->_panel.transform = CGAffineTransformIdentity;
        }];
    } @catch (NSException *e) {
        _panel.alpha = 1.0;
        _panel.transform = CGAffineTransformIdentity;
        _panel.layer.cornerRadius = 24.0;
    }
}

/// 按「灵动岛」开关决定卡片位置：开＝灵动岛正下方水平居中；关＝贴左侧时间区下方
- (void)wc_applyCardPosition {
    if (!_panel || !_cardLeading || !_cardTop) return;
    BOOL island = [WCPPrefs boolForKey:kWCDynamicIsland default:NO] && ![self wc_isLandscape];
    CGRect screen = [UIScreen mainScreen].bounds;
    CGFloat cardW = 190.0;
    CGFloat safeTop = _win.safeAreaInsets.top;
    if (island) {
        // 灵动岛下沿（11+37=48）再留 8pt
        _cardLeading.constant = MAX(8.0, (screen.size.width - cardW) / 2.0);
        _cardTop.constant = 56.0 - safeTop;
    } else {
        _cardLeading.constant = 12.0;
        _cardTop.constant = 6.0;
    }
    [_win layoutIfNeeded];
}

- (void)showPanel {
    @try {
        if ([self wc_isLandscape]) return;  // 横屏不弹出卡片
        UIView *root = _win;
        if (!root) return;

        if (!_panel) {
            _panel = [[WeatherClockView alloc] initWithFrame:CGRectZero];
            _panel.translatesAutoresizingMaskIntoConstraints = NO;
            [root addSubview:_panel];
            _cardLeading = [_panel.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:12];
            _cardTop = [_panel.topAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.topAnchor constant:6];
            [NSLayoutConstraint activateConstraints:@[
                _cardLeading, _cardTop,
                [_panel.widthAnchor constraintEqualToConstant:190],
            ]];
            [self wc_applyCardPosition];
            _win.panelView = _panel;
        }
        [self wc_applyCardPosition];
        _panel.hidden = NO;
        _panelBornAt = CACurrentMediaTime();
        [_panel refreshPreferences];
        [_panel startTicker];
        if ([self wc_islandMode]) [self wc_playIslandPop];
        else [self wc_playFadeIn];
        wc_broadcast_card(YES);   // 通知 App 进程：卡片已显示，可上报点空白
    } @catch (NSException *e) {
        if (_panel) { [_panel stopTicker]; [_panel removeFromSuperview]; _panel = nil; }
    }
}

- (void)hidePanel {
    if (!_panel) return;
    @try {
        if (!_panel.hidden) wc_broadcast_card(NO);   // 通知 App 进程：卡片已收起
        _panel.hidden = YES;
        [_panel stopTicker];
    } @catch (NSException *e) { }
}

- (void)preferencesChanged {
    BOOL enabled = [WCPPrefs boolForKey:kWCEnabled default:YES];
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (!enabled) {
                [self teardown];   // 总开关关闭：释放拦截窗口与面板
                return;
            }
            [self ensureOverlay];
            if (self->_catcher) self->_catcher.frame = [self wc_zoneRect];
            [self wc_refreshZonePreview];
            if (self->_win) self->_win.fallbackEnabled = YES;
            [self wc_rebuildGesture];   // 呼出方式变更后重建手势
            [self wc_attachTimeView];
            if (self->_panel) { [self wc_applyCardPosition]; [self->_panel refreshPreferences]; }
        } @catch (NSException *e) { }
    });
}

@end

#pragma mark - 入口

/// App 进程（WCTap）上报的「空白轻点」回调
static void wc_remote_tap_cb(CFNotificationCenterRef center, void *observer,
                             CFStringRef name, const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [[WeatherClockController shared] wc_handleRemoteTapBlank];
        } @catch (NSException *e) { }
    });
}

__attribute__((constructor))
static void wc_tweak_enter(void) {
    wc_install_crash_guard();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
        NULL, wc_remote_tap_cb, CFSTR("com.doubao.weatherclock.tapBlank"), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[WeatherClockController shared] startup];
    });
}

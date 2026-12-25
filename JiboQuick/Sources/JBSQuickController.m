#import "JBSQuickController.h"

void JBSShowSponsorNoticeIfNeeded(void);

/* 巡检定时器（进程级，一个就够） */
static dispatch_source_t kJBSHandleKeeper = NULL;
#import <notify.h>
#import "JBSRingView.h"
#import "JBSActions.h"
#import "JBSClipStore.h"
#import <objc/message.h>
#import <dlfcn.h>
#import "../Core/JBSRingGeometry.h"
#import "../Core/JBSEdgeHandle.h"   /* JBSEdgeLength/JBSEdgeCenter 复用 JiboSplit 的夹取策略 */

/* 手柄窗口：必须自带 scene，且窗口内的 hitTest 只对短柄本身返回 YES，
 * 其余区域一律穿透回桌面 —— 否则会吞掉桌面滚动/系统边缘手势。 */
/* 短柄颜色：索引来自设置页「短柄颜色」，0 白（默认）到 9 渐变。
 * 这是 SpringBoard 侧的映射，和设置页各写一份 —— 面板进程不能引用这里的符号。 */
static UIColor *JBSHandleUIColor(void) {
    NSInteger idx = JBSQuickPrefInt(@"HandleColorIndex", 0);
    switch (idx) {
        case 1: return [UIColor colorWithWhite:1 alpha:0.95];
        case 2: return [UIColor systemBlueColor];
        case 3: return [UIColor systemGreenColor];
        case 4: return [UIColor systemOrangeColor];
        case 5: return [UIColor systemPinkColor];
        case 6: return [UIColor systemPurpleColor];
        case 7: return [UIColor systemRedColor];
        case 8: return [UIColor colorWithRed:0.36 green:0.42 blue:1.00 alpha:0.96];  /* 蓝紫 */
        case 9: return [UIColor colorWithRed:0.20 green:0.78 blue:0.86 alpha:0.96];  /* 青蓝 */
        default: return [UIColor colorWithWhite:0.16 alpha:0.92];
    }
}

/* 渐变档的两端颜色；纯色档返回 nil。 */
static NSArray<UIColor *> *JBSHandleGradient(void) {
    NSInteger idx = JBSQuickPrefInt(@"HandleColorIndex", 0);
    switch (idx) {
        case 8: return @[[UIColor colorWithRed:0.36 green:0.42 blue:1.00 alpha:1.0],
                         [UIColor colorWithRed:0.62 green:0.30 blue:0.95 alpha:1.0]];
        case 9: return @[[UIColor colorWithRed:0.20 green:0.78 blue:0.86 alpha:1.0],
                         [UIColor colorWithRed:0.22 green:0.45 blue:0.95 alpha:1.0]];
        default: return nil;
    }
}

@interface JBSHandleWindow : UIWindow
@property(nonatomic) BOOL ballMode;
@property(nonatomic) CGFloat ballDiameter;
@property(nonatomic, weak) UIView *hotView;
@end

/* 短柄只在屏幕最外侧这么宽的一条算短柄的，往里一律穿透给 App。
 * 这条带现在可以在设置里调（HandleHotWidth，默认 24）：手指偏一点就落空的人
 * 把它调宽；嫌它挡住 App 边缘按钮的人调窄。夹到 12–96，太窄等于点不中，
 * 太宽会把桌面/App 的贴边按钮整片吞掉。 */
static const CGFloat kJBSHandleEdgeBandDefault = 24.0;
static const CGFloat kJBSHandleEdgeBandMin = 12.0;
static const CGFloat kJBSHandleEdgeBandMax = 96.0;
static CGFloat JBSHandleEdgeBand(void) {
    CGFloat v = JBSQuickPrefDouble(@"HandleHotWidth", kJBSHandleEdgeBandDefault);
    if (v < kJBSHandleEdgeBandMin) v = kJBSHandleEdgeBandMin;
    if (v > kJBSHandleEdgeBandMax) v = kJBSHandleEdgeBandMax;
    return v;
}

/* 前台应用：实现统一在 JBSCommon 的 JBSFrontBundleId()（那边也做了主线程切换），
 * 这里不再留一份 static 副本，免得两份逻辑各自演化。
 * 上层调用点仍写 JBSFrontBundleId()。 */

/* 设置里填的"在这些应用内隐藏短柄"，逗号分隔 bundle id。 */
static BOOL JBSHandleShouldHideForFrontApp(void) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue(CFSTR("HideInApps"),
                                                           CFSTR("com.jiboteng.quick"));
    if (![v isKindOfClass:NSString.class]) return NO;
    NSString *list = [(NSString *)v stringByTrimmingCharactersInSet:
                      NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!list.length) return NO;
    NSString *bid = JBSFrontBundleId();
    if (!bid.length) return NO;
    for (NSString *raw in [list componentsSeparatedByString:@","]) {
        NSString *item = [raw stringByTrimmingCharactersInSet:
                          NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (item.length && [item caseInsensitiveCompare:bid] == NSOrderedSame) return YES;
    }
    return NO;
}

@implementation JBSHandleWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (!v) return nil;
    if (v == self || v == self.rootViewController.view) return nil;   /* 背景穿透 */
    if (!self.hotView) return nil;
    if (!([v isDescendantOfView:self.hotView] || v == self.hotView)) return nil;

    /* 窗口可能只贴在左/右边缘，也可能在拖动时被拉成整条边 ——
     * 两种情况下窗口朝屏幕中心的那一侧就是"里面"，超出设置那条带宽就还给 App。 */
    CGFloat screenW = self.screen.bounds.size.width;
    BOOL right = (self.frame.origin.x + self.frame.size.width * 0.5) > screenW * 0.5;
    CGFloat distFromEdge = right ? (self.frame.size.width - point.x) : point.x;
    CGFloat band = JBSHandleEdgeBand();
    /* 球贴边半隐时，屏上露出来的就是半个球：允许带至少盖住这半个球，
     * 否则球一大（>48pt）整颗都点不动 —— 用户会觉得"换样式后点不开了" */
    if (self.ballMode) {
        CGFloat halfBall = self.ballDiameter * 0.5;
        if (band < halfBall + 6.0) band = halfBall + 6.0;
    }
    if (distFromEdge > band) return nil;
    return v;
}
@end

@interface JBSQuickController () <UIGestureRecognizerDelegate>
@property(nonatomic, strong, nullable) JBSHandleWindow *handleWindow;
@property(nonatomic, strong, nullable) UIView *hotView;      /* 热区（比视觉短柄大） */
@property(nonatomic, strong, nullable) UIView *handleBar;    /* 视觉短柄 */
@property(nonatomic, strong, nullable) UIWindow *ringWindow;
@property(nonatomic, strong, nullable) JBSRingView *ring;
@property(nonatomic) CGSize lastScreenSize;
@property(nonatomic) BOOL installed;
@property(nonatomic) BOOL dragging;
@property(nonatomic) BOOL swipeFired;   /* 本次手势已经当轻扫处理过，别再走拖动/再呼出 */
@property(nonatomic) CGFloat handleCenterY;
@property(nonatomic) BOOL centerLoaded;
@property(nonatomic) CGFloat dragStartY;
@property(nonatomic) BOOL dragStartLoaded;
@property(nonatomic) BOOL lockHintShown;   /* 锁定时只提示一次，免得日志刷屏 */
@property(nonatomic) NSInteger lastChangeCountSeen;
@property(nonatomic, strong, nullable) NSTimer *hideTimer;   /* 隐藏名单轮询 */
@property(nonatomic) BOOL hiddenForShot;                     /* 截图期间临时收起短柄 */
@property(nonatomic) BOOL screenshotHooksInstalled;
@end

@implementation JBSQuickController

+ (instancetype)shared {
    static JBSQuickController *c = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [JBSQuickController new]; });
    return c;
}

- (BOOL)ringVisible { return self.ring != nil; }

#pragma mark - 安装

- (void)install {
    if (self.installed) return;
    self.installed = YES;
    JBSQuickSeedDefaults();          /* 先播种，再读偏好 —— 顺序不能反 */
    self.centerLoaded = NO;

    /* 剪贴板监控只在这里启动一次（内部有 started 守卫） */
    [JBSClipStore.shared startMonitoring];

    [self refreshHandle];
    [self scheduleHandleWatchdog];
    [self startHandleKeeper];

    /* 场景变化/屏幕尺寸变化都要重排。用通知而不是轮询：
     * 旋转、分屏、外接显示器都会走这些通知。 */
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(sceneChanged:)
               name:UISceneDidActivateNotification object:nil];
    [nc addObserver:self selector:@selector(sceneChanged:)
               name:UISceneDidDisconnectNotification object:nil];
    /* 旋转走 UIDevice 通知，分屏/拖窗口走状态栏方向通知：这两个常量从 iOS 15 到 17
     * 都在，UIWindowSceneGeometryPreferences* 那套名字在不同 SDK 里对不上，编译期就过不去。 */
    [nc addObserver:self selector:@selector(sceneChanged:)
               name:UIDeviceOrientationDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(sceneChanged:)
               name:UIApplicationDidChangeStatusBarOrientationNotification object:nil];
    [nc addObserver:self selector:@selector(appChanged:)
               name:UIApplicationDidBecomeActiveNotification object:nil];
    [nc addObserver:self selector:@selector(appChanged:)
               name:UIApplicationWillResignActiveNotification object:nil];
    [self refreshHideTimer];
    [self installScreenshotHooks];
    JBSInstallRecordingHookCapture();
    JBSQuickLog(@"安装完成 屏=%.0fx%.0f", self.lastScreenSize.width, self.lastScreenSize.height);
    /* 未激活时首启弹一次赞助说明（只弹一次，SponsorNoticeShown 记住）。
     * 放在 install 里而不是 constructor：那会儿 scene 还没起来，窗口挂不上去。 */
    JBSShowSponsorNoticeIfNeeded();
}

/* 注销/冷启后这一帧 SpringBoard 的 scene 往往还没激活：install 里那次 refreshHandle
 * 直接"没有可用 scene，跳过"，之后就再没有任何东西回来补 —— 用户看到的就是
 * "注销后短柄不见了，得去设置里把开关关一次再开"。三只看门狗专门兜这段时序。 */
- (void)scheduleHandleWatchdog {
    NSArray<NSNumber *> *delays = @[@1.5, @4.0, @8.0];
    for (NSNumber *d in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            BOOL missing = (!self.handleWindow || self.handleWindow.hidden
                            || self.handleWindow.alpha < 0.5);
            if (!missing) return;
            JBSQuickLog(@"短柄：看门狗补建（%.1fs）", d.doubleValue);
            [self refreshHandle];
            [self updateHandleVisibility];
        });
    }
}

/* 常驻巡检：每 8 秒看一次"短柄该在却在不在"。
 * 为什么需要它：锁屏/解锁、注销、切 App 之后，只要有一次判断误伤或者那帧
 * scene 未就绪，短柄就会一直藏着，而下一个能救它的事件可能永远不来
 * （1.3.17 的看门狗只看前 8 秒，1.3.18 的解锁重试只覆盖解锁瞬间）。
 * 只在"Enabled 且未锁屏 且 窗口缺失/隐藏/alpha 低"时动手，平时只读一次状态。 */
- (void)startHandleKeeper {
    if (kJBSHandleKeeper) return;
    dispatch_queue_t q = dispatch_get_main_queue();
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    if (!t) return;
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 8ull * NSEC_PER_SEC),
                              8ull * NSEC_PER_SEC, 1ull * NSEC_PER_SEC);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(t, ^{
        __strong typeof(weakSelf) self2 = weakSelf;
        if (!self2) return;
        if (!JBSQuickPrefBool(@"Enabled", YES)) return;
        if (JBSDeviceLocked()) return;
        BOOL missing = (!self2.handleWindow || self2.handleWindow.hidden
                        || self2.handleWindow.alpha < 0.5);
        if (!missing) return;
        JBSQuickLog(@"短柄：巡检补建");
        [self2 refreshHandle];
        if (self2.handleWindow) {
            self2.handleWindow.alpha = 1.0;
            [self2 layoutHandle];
        }
        [self2 updateHandleVisibility];
    });
    kJBSHandleKeeper = t;
    dispatch_resume(t);
}

- (void)reloadPreferences {
    if (!JBSQuickPrefBool(@"Enabled", YES)) {
        [self teardownHandle];
        return;
    }
    [self refreshHandle];
    [self refreshHideTimer];
}

/* ---- 截图时收起短柄 ----
 * 短柄是独立窗口，hidden 掉就等于从屏幕上消失，截出来的图是干净的。
 * 两个入口都走这里：
 *   1) 面板里的「截屏」动作；
 *   2) 系统截图服务（电源键 + 音量上）—— 在 install 时把 takeScreenshot
 *      一类方法换成本函数，调用原实现之前先隐藏一帧。
 * 设置里 HideOnScreenshot 关掉就整段跳过，行为回到以前。 */
- (BOOL)screenshotHidingEnabled {
    return JBSQuickPrefBool(@"HideOnScreenshot", YES);
}

- (void)hideHandleForRegionShot {
    [self dismissRing];
    if (self.handleWindow && !self.handleWindow.hidden) {
        self.handleWindow.alpha = 0.0;
        JBSQuickLog(@"区域截图：收起短柄");
    }
}

- (void)restoreHandleAfterRegionShot {
    if (self.handleWindow) self.handleWindow.alpha = 1.0;
    [self updateHandleVisibility];
    JBSQuickLog(@"区域截图：恢复短柄");
}

- (void)beginScreenshotHiding {
    if (![self screenshotHidingEnabled]) return;
    if (self.hiddenForShot) return;
    self.hiddenForShot = YES;
    [self dismissRing];
    if (self.handleWindow && !self.handleWindow.hidden) {
        self.handleWindow.alpha = 0.0;
        JBSQuickLog(@"截图：收起短柄");
    }
}

- (void)endScreenshotHiding {
    if (!self.hiddenForShot) return;
    self.hiddenForShot = NO;
    if (self.handleWindow) self.handleWindow.alpha = 1.0;
    [self updateHandleVisibility];
    JBSQuickLog(@"截图：恢复短柄");
}

/* 给系统截图方法用的包装：先藏、等一帧、截图、再把短柄放回来。 */
static void JBSWrapScreenshotCall(id target, SEL cmd, IMP original) {
    JBSQuickController *c = [JBSQuickController shared];
    BOOL hiding = [c screenshotHidingEnabled];
    if (hiding) [c beginScreenshotHiding];
    /* 0.22s 足够让窗口从合成层撤掉；不留这段延迟，截出来的图里还带着短柄 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @try {
            ((void (*)(id, SEL))original)(target, cmd);
        } @catch (id e) {
            JBSQuickLog(@"截图：原方法抛异常 %@", e);
        }
        if (!hiding) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[JBSQuickController shared] endScreenshotHiding];
        });
    });
}

/* 把一个类上的方法换掉；类或方法不在就安静跳过（不同系统版本差异很大）。 */
static void JBSHookScreenshotMethod(Class cls, NSString *selName,
                                    void (**store)(id, SEL, IMP)) {
    SEL s = NSSelectorFromString(selName);
    if (!cls || !selName.length) return;
    if (![cls instancesRespondToSelector:s]) return;
    Method m = class_getInstanceMethod(cls, s);
    if (!m) return;
    IMP orig = method_getImplementation(m);
    IMP hook = imp_implementationWithBlock(^(id target, SEL cmd) {
        JBSWrapScreenshotCall(target, cmd, orig);
    });
    method_setImplementation(m, hook);
    if (store) *store = (void (*)(id, SEL, IMP))orig;
    JBSQuickLog(@"截图：已接管 %s -%@", class_getName(cls), selName);
}

- (void)installScreenshotHooks {
    if (self.screenshotHooksInstalled) return;
    self.screenshotHooksInstalled = YES;
    Class shotter = objc_getClass("SBScreenShotter");
    @try {
        if (shotter && [shotter instancesRespondToSelector:NSSelectorFromString(@"saveScreenshot")])
            JBSHookScreenshotMethod(shotter, @"saveScreenshot", NULL);
        if (shotter && [shotter instancesRespondToSelector:NSSelectorFromString(@"takeScreenshot")])
            JBSHookScreenshotMethod(shotter, @"takeScreenshot", NULL);
    } @catch (id e) {
        JBSQuickLog(@"截图：接管 SBScreenShotter 抛异常 %@", e);
    }
    Class capturer = objc_getClass("SSScreenCapturer");
    @try {
        if (!capturer) {
            dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
                   RTLD_NOW);
            capturer = objc_getClass("SSScreenCapturer");
        }
        if (capturer && [capturer instancesRespondToSelector:NSSelectorFromString(@"takeScreenshot")])
            JBSHookScreenshotMethod(capturer, @"takeScreenshot", NULL);
        if (capturer && [capturer instancesRespondToSelector:NSSelectorFromString(@"_takeScreenshot")])
            JBSHookScreenshotMethod(capturer, @"_takeScreenshot", NULL);
    } @catch (id e) {
        JBSQuickLog(@"截图：接管 SSScreenCapturer 抛异常 %@", e);
    }
    if (!shotter && !capturer) JBSQuickLog(@"截图：没找到系统截图类，跳过接管");
}

#pragma mark - 场景

- (nullable UIWindowScene *)frontScene {
    /* 第 0 层兜底：我们自己已经建过的窗口最可靠 */
    if (self.ringWindow.windowScene) return self.ringWindow.windowScene;
    if (self.handleWindow.windowScene) return self.handleWindow.windowScene;
    UIWindowScene *fallback = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (!fallback && ws.activationState == UISceneActivationStateForegroundInactive) fallback = ws;
    }
    return fallback;
}

- (void)sceneChanged:(NSNotification *)n {
    /* scene 变了：环和短柄窗口都要重建（旧窗口的 windowScene 是粘住的） */
    dispatch_async(dispatch_get_main_queue(), ^{
        [self dismissRing];
        [self teardownHandle];
        [self refreshHandle];
    });
}

- (void)appChanged:(NSNotification *)n {
    /* 前台应用变化时更新短柄可见性。不做重建，只改 hidden，
     * 否则每次切应用都重建窗口会闪。 */
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateHandleVisibility];
    });
}

/* 短柄只在"桌面可见"时显示。判断方式：前台 scene 的窗口里有没有桌面窗口。
 * 不要用 SBApplicationController 私有接口 —— 那要额外的 entitlement。 */
/* 锁屏判断：直接读 com.apple.springboard.lockstate 的 Darwin state。
 * 不要用 SBLockScreenManager 那套私有接口 —— 之前给它发锁屏请求把系统截图
 * 组合键都卡死过；读状态用 notify state 最干净，也不依赖任何私有类。 */
static BOOL JBSDeviceLocked(void) {
    /* 两路都取，且要求"两边都说锁了"才算锁屏。
     * 1.3.18 只看 notify state：SpringBoard 刚启动/刚解锁时该 state 会抖动，
     * 解锁后建好的短柄立刻被判成"锁屏中"藏掉，表现就是"锁屏再解锁，短柄没了"。
     * SBLockScreenManager 只读 isUILocked，绝不发锁屏请求（那个写接口会卡死截图键）。 */
    BOOL managerKnown = NO, viaManager = NO;
    Class mgr = objc_getClass("SBLockScreenManager");
    if (mgr) {
        SEL shared = NSSelectorFromString(@"sharedInstanceIfExists");
        if ([mgr respondsToSelector:shared]) {
            id inst = ((id (*)(id, SEL))objc_msgSend)((id)mgr, shared);
            SEL q = NSSelectorFromString(@"isUILocked");
            if (inst && [inst respondsToSelector:q]) {
                viaManager = ((BOOL (*)(id, SEL))objc_msgSend)(inst, q);
                managerKnown = YES;
            }
        }
    }
    BOOL notifyKnown = NO, viaNotify = NO;
    static int token = 0;
    static BOOL registered = NO;
    if (!registered) {
        registered = YES;
        notify_register_check("com.apple.springboard.lockstate", &token);
    }
    if (token) {
        uint64_t state = 0;
        if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) {
            viaNotify = (state != 0);
            notifyKnown = YES;
        }
    }
    if (!managerKnown && !notifyKnown) return NO;
    if (managerKnown && notifyKnown) return viaManager && viaNotify;
    return managerKnown ? viaManager : viaNotify;
}

/* 锁屏/解锁统一入口。解锁那一帧 scene 常常还没激活，refreshHandle 会
 * "没有可用 scene，跳过"，之后就没人补 —— 所以解锁必须带重试。 */
- (void)handleLockStateChanged {
    BOOL locked = JBSDeviceLocked();
    /* 一次锁/解锁系统会连发好几条通知（日志里能看到一次状态变 3~4 条），
     * 每条都重建窗口+补建一轮就是布局风暴。0.35s 内同状态只处理一次。 */
    static BOOL lastState = NO;
    static NSTimeInterval lastAt = 0;
    NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
    if (now - lastAt < 0.35 && locked == lastState) return;
    lastAt = now;
    lastState = locked;
    JBSQuickLog(@"锁屏状态：%@", locked ? @"已锁定" : @"已解锁");
    if (locked) {
        [self dismissRing];
        /* 只藏不拆：锁屏时把窗口 hidden，解锁后能立刻 unhide 回来。
         * 早先这里直接 teardownHandle，解锁那帧 scene 还没激活，
         * refreshHandle 走"没有可用 scene"就跳过，短柄再也回不来。 */
        self.handleWindow.hidden = YES;
        return;
    }
    [self refreshHandle];
    [self retryHandleAfterUnlock];
}

- (void)retryHandleAfterUnlock {
    /* 四档改三档：0.5 那档常常是"scene 还没起来"必然失败，白排一次布局。 */
    NSArray<NSNumber *> *delays = @[@0.8, @2.0, @4.0];
    for (NSNumber *d in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (JBSDeviceLocked()) return;
            if (self.handleWindow && !self.handleWindow.hidden
                && self.handleWindow.alpha > 0.5) return;
            JBSQuickLog(@"短柄：解锁后补建（%.1fs）", d.doubleValue);
            [self refreshHandle];
            /* refreshHandle 可能因 scene 未就绪/误判锁屏而没把窗恢复，
             * 这里再强制拉一次可见性，别让"窗口在但藏起来"这种状态留到下一次事件。 */
            if (self.handleWindow) {
                self.handleWindow.alpha = 1.0;
                self.handleWindow.hidden = !JBSQuickPrefBool(@"Enabled", YES);
                [self layoutHandle];
            }
            [self updateHandleVisibility];
        });
    }
}

- (BOOL)homeVisible {
    UIWindowScene *scene = [self frontScene];
    if (!scene) return NO;
    for (UIWindow *w in scene.windows) {
        NSString *name = NSStringFromClass(w.class);
        if ([name containsString:@"HomeScreen"] || [name containsString:@"Icon"])
            return !w.hidden && w.alpha > 0.01;
    }
    return NO;
}

- (void)updateHandleVisibility {
    if (!self.handleWindow) return;
    BOOL shouldShow = JBSQuickPrefBool(@"Enabled", YES);
    /* 环打开时必须让短柄保持可见，否则环失去了锚点参照 */
    if (self.ring) shouldShow = YES;
    /* 用户在设置里指定了"这些应用内不显示短柄"（默认相机），
     * 进到这些应用就把短柄藏掉，免得挡住取景框/全屏内容。 */
    if (shouldShow && JBSHandleShouldHideForFrontApp()) shouldShow = NO;
    if (shouldShow && JBSDeviceLocked()) {
        shouldShow = NO;
        JBSQuickLog(@"短柄：判定为锁屏，收起");
    }
    BOOL wasHidden = self.handleWindow.hidden;
    self.handleWindow.hidden = !shouldShow;
    if (shouldShow) {
        /* alpha 也要拉回来：区域截屏是拿 alpha 收短柄的，中途被打断会留下 0 */
        self.handleWindow.alpha = 1.0;
        /* 只有"刚由隐藏变可见"才重排。以前每次轮询都重排一遍，
         * 1.2 秒一刀地改短柄 frame，主线程一直在抖。 */
        if (wasHidden) [self layoutHandle];
    }
}

/* 隐藏名单非空时启一个轻量轮询：App 之间来回切时 SpringBoard 不会收
 * 到自己的 active 通知，只靠通知会漏。1.2s 一次，读一次偏好 + 一次私有取前台。 */
- (void)refreshHideTimer {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue(CFSTR("HideInApps"),
                                                           CFSTR("com.jiboteng.quick"));
    BOOL hasList = [v isKindOfClass:NSString.class] &&
                   [(NSString *)v stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    if (!hasList) {
        [self.hideTimer invalidate];
        self.hideTimer = nil;
        return;
    }
    if (self.hideTimer) return;
    __weak typeof(self) weak = self;
    self.hideTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer *t) {
        [weak updateHandleVisibility];
    }];
}

#pragma mark - 短柄

- (void)refreshHandle {
    /* 锁屏/解锁一次会连发三四条通知，每条都拆建一次窗口 —— 那几帧的卡顿
     * 就是这么攒出来的（日志里能看到连续好几条"短柄：窗口已建"）。
     * 350ms 内的重复调用合并成一次。 */
    static NSTimeInterval lastRefresh = 0;
    static BOOL pendingRefresh = NO;
    NSTimeInterval now = CACurrentMediaTime();
    if (now - lastRefresh < 0.35) {
        /* 1.3.31：以前这里直接 return，滑块改完长度刚好撞进 0.35 秒的合并窗口时
         * 这一次重排就被吞了，表现是"拖了滑块但短柄没变，只有没生效的错觉"。
         * 现在补一次延迟执行，保证最后一次一定落地。 */
        if (!pendingRefresh) {
            pendingRefresh = YES;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.36 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                pendingRefresh = NO;
                [weakSelf refreshHandle];
            });
        }
        return;
    }
    lastRefresh = now;

    if (!JBSQuickPrefBool(@"Enabled", YES)) { [self teardownHandle]; return; }
    /* 锁屏期间一根短柄都不该存在：锁屏界面是系统的，短柄压在上面既难看也挡手势。
     * 解锁会走 com.apple.springboard.lockstate，那时再重建。 */
    if (JBSDeviceLocked()) {
        [self teardownHandle];
        JBSQuickLog(@"短柄：锁屏中，不建窗");
        return;
    }
    UIWindowScene *scene = [self frontScene];
    if (!scene) {
        JBSQuickLog(@"短柄：没有可用 scene，跳过");
        return;
    }

    CGRect bounds = scene.coordinateSpace.bounds;
    CGSize screen = bounds.size;
    BOOL sizeChanged = JBSRingNeedsRelayout(self.lastScreenSize.width, self.lastScreenSize.height,
                                            screen.width, screen.height);
    self.lastScreenSize = screen;

    /* 窗口必须重建的情况：没有窗口、scene 变了、屏幕尺寸变了 */
    BOOL needRebuild = (!self.handleWindow
                        || self.handleWindow.windowScene != scene
                        || sizeChanged);
    if (needRebuild) {
        [self teardownHandle];           /* 先拆干净再建，不要"改"旧窗口 */

        JBSHandleWindow *w = [[JBSHandleWindow alloc] initWithWindowScene:scene];
        w.windowLevel = UIWindowLevelNormal + 100.0;
        w.backgroundColor = UIColor.clearColor;
        w.hidden = NO;
        UIViewController *vc = [UIViewController new];
        vc.view.backgroundColor = UIColor.clearColor;
        w.rootViewController = vc;

        UIView *hot = [[UIView alloc] initWithFrame:CGRectZero];
        hot.backgroundColor = UIColor.clearColor;

        UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
        /* 整条短柄就是选中颜色，不再是"深色底 + 一条彩色内芯" */
        bar.backgroundColor = JBSHandleUIColor();
        bar.layer.borderWidth = 0.5;
        bar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.30].CGColor;
        bar.userInteractionEnabled = NO;   /* 触摸交给 hot */
        [hot addSubview:bar];

        /* 视觉上的白色竖条：和 JiboSplit 的短柄同一套语言，用户不用重新学 */
        UIView *inner = [[UIView alloc] initWithFrame:CGRectZero];
        inner.backgroundColor = [UIColor colorWithWhite:1 alpha:0.42];
        inner.layer.cornerRadius = 1.5;
        inner.tag = 801;
        inner.userInteractionEnabled = NO;
        [bar addSubview:inner];

        [vc.view addSubview:hot];
        w.hotView = hot;

        self.handleWindow = w;
        self.hotView = hot;
        self.handleBar = bar;

        if (!self.centerLoaded) {
            /* 优先用上次拖出来的位置；没有就用 46% 高度 */
            id saved = (__bridge_transfer id)CFPreferencesCopyAppValue(
                CFSTR("HandleCenterY"), CFSTR("com.jiboteng.quick"));
            if ([saved isKindOfClass:NSNumber.class]) {
                CGFloat y = [saved doubleValue];
                if (y > 60.0 && y < screen.height - 60.0) self.handleCenterY = y;
                else self.handleCenterY = screen.height * 0.46;
            } else {
                self.handleCenterY = screen.height * 0.46;
            }
            self.centerLoaded = YES;
        }

        /* 手势：点按 = 开环；纵向拖动 = 调高度；长按 = 换边 */
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(handleTapped:)];
        tap.delegate = self;
        tap.cancelsTouchesInView = NO;
        [hot addGestureRecognizer:tap];

        /* 轻扫呼出不用 UISwipeGestureRecognizer：它要求更直的滑动、还会被
         * 同一视图上的 pan 抢先后，真机上基本识别不到。改成在 pan 里按
         * "向内侧的水平位移/速度"判（见 handlePanned:），触摸一定是我们的。 */

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(handlePanned:)];
        pan.delegate = self;
        pan.cancelsTouchesInView = NO;
        [hot addGestureRecognizer:pan];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                        action:@selector(handleLongPressed:)];
        /* 0.42s 太短，点得稍慢就被当成"长按换边"，用户感觉就是点了没反应 */
        lp.minimumPressDuration = 0.58;
        lp.delegate = self;
        [hot addGestureRecognizer:lp];

        JBSQuickLog(@"短柄：窗口已建 层=%.0f 尺寸=%.0fx%.0f",
                    w.windowLevel, screen.width, screen.height);
    }
    [self layoutHandle];
    [self updateHandleVisibility];
    [self refreshHideTimer];
}

/* 软注销：把插件自己从头载一次 —— 重读偏好、拆掉旧短柄、重新建窗、
 * 重开剪贴板监控，但 SpringBoard 进程不动（不黑屏、日志不断）。
 * 改完设置想立刻看到效果、或换包后不想整机 respring 时用它。 */
- (void)softReload {
    JBSQuickLog(@"注销：插件重载开始（SpringBoard 进程保留）");
    [self dismissRing];
    JBSQuickSeedDefaults();          /* 缺键补齐，再读偏好 */
    self.centerLoaded = NO;
    [self teardownHandle];           /* 旧窗口整个拆掉，别复用半死状态 */
    [self refreshHandle];
    [self layoutHandle];
    [self updateHandleVisibility];
    [self refreshHideTimer];
    [JBSClipStore.shared startMonitoring];
    JBSQuickLog(@"注销：完成 短柄=%@ 历史=%ld 条",
                self.handleWindow ? @"有" : @"无",
                (long)JBSClipStore.shared.count);
}

- (void)teardownHandle {
    [self.hideTimer invalidate];
    self.hideTimer = nil;
    [self.ring removeFromSuperview];
    self.ring = nil;
    self.ringWindow.hidden = YES;
    self.ringWindow = nil;
    [self.hotView removeFromSuperview];
    self.hotView = nil;
    self.handleBar = nil;
    self.handleWindow.hidden = YES;
    self.handleWindow = nil;
}

- (void)layoutHandle {
    UIWindow *w = self.handleWindow;
    if (!w || !w.windowScene) return;
    if (JBSQuickPrefDouble(@"HandleStyle", 0) >= 0.5) {
        [self layoutBall];
        return;
    }
    CGRect screen = w.windowScene.coordinateSpace.bounds;
    UIEdgeInsets safe = w.rootViewController.view.safeAreaInsets;

    BOOL right = JBSQuickPrefBool(@"HandleEdgeRight", YES);
    ((JBSHandleWindow *)w).ballMode = NO;
    ((JBSHandleWindow *)w).ballDiameter = 0;

    CGFloat len = JBSQuickPrefDouble(@"HandleLength", 140.0);
    len = JBSEdgeLength(len);                     /* 复用 JiboSplit 的夹取策略 */

    CGFloat scale = MIN(screen.size.width, screen.size.height) / 844.0;
    scale = MAX(0.90, MIN(1.25, scale));

    /* 热区要比视觉上的竖条宽得多：52pt 时手指稍微偏一点就落空，
     * 表现为"点了没反应"。视觉条仍然只有 7pt，宽出来的透明区域
     * 只负责接住手指。 */
    /* 热区宽度只是"窗口"宽度，真正让不让点由 hitTest 的 24pt 边缘带决定。
     * 之前热区做宽到 68pt 又全部放行，结果把 App 靠边的按钮一起吞了。 */
    /* 呼出触摸宽度：设置里那条带宽 + 32pt 余量做窗口，最小 56。
     * 不乘 scale —— 设置里写 24，屏幕上那条带就该是 24。 */
    CGFloat band = JBSHandleEdgeBand();
    CGFloat hotW = MAX(56.0, band + 32.0);
    /* 长度按 pt 直接用，不再乘屏幕缩放：设置里写 140，屏幕上就该是 140。
     * 以前 hotH 和视觉条都乘了 scale（430 宽的机器上 ×0.9），数字和眼睛看到的永远差一截。 */
    CGFloat hotH = len + 20.0;              /* 上下各留 10pt 误差 */
    CGFloat cy = JBSEdgeCenter(self.handleCenterY, screen.size.height,
                               safe.top, safe.bottom, hotH);
    /* 夹取后回写：用户拖到边界、之后屏幕变小时仍然有效 */
    self.handleCenterY = cy;

    CGFloat edgeX = right ? screen.size.width - hotW : 0.0;
    if (self.dragging) {
        /* 拖动时把窗口拉成整条边缘：手指纵向滑出短柄范围也还在窗口里，
         * 不会半路丢触摸（这是长柄拖动的经典坑）。 */
        w.frame = CGRectMake(edgeX, 0, hotW, screen.size.height);
        self.hotView.frame = CGRectMake(0, cy - hotH * 0.5, hotW, hotH);
    } else {
        w.frame = CGRectMake(edgeX, cy - hotH * 0.5, hotW, hotH);
        self.hotView.frame = CGRectMake(0, 0, hotW, hotH);
    }

    CGFloat barW = 7.0 * scale;
    /* 视觉条长度 = 设置里那个数。
     * 老写法 MIN(64, len*0.46)*scale 有两个毛病：
     *   1) 64pt 封顶 → 140 和 200 两档算出来完全一样长，拨了数字看不出变化；
     *   2) 再乘 0.9 缩放 → 140 只画成 126。
     * 现在直接取 len，档位之间差异一眼看得出，数字也就是真实长度。 */
    CGFloat barH = MIN(len, hotH - 4.0);
    /* 只在关键尺寸真变了才记日志：以前每次 layoutHandle 都写一行，
     * 隐藏名单的 1.2 秒轮询会把日志刷成一屏"短柄：布局"，
     * 用户贴日志时真正有用的"环：点击 / 启动："全被挤没了。 */
    static CGFloat lastLen = -1, lastBand = -1, lastHotH = -1;
    if (fabs(len - lastLen) > 0.5 || fabs(band - lastBand) > 0.5 ||
        fabs(hotH - lastHotH) > 0.5) {
        lastLen = len; lastBand = band; lastHotH = hotH;
        JBSQuickLog(@"短柄：布局 len=%.0f barH=%.0f hotH=%.0f 触摸带宽=%.0f hotW=%.0f",
                    len, barH, hotH, band, hotW);
    }
    self.handleBar.frame = CGRectMake(right ? hotW - barW - 3.0 : 3.0,
                                      (hotH - barH) * 0.5, barW, barH);
    self.handleBar.layer.cornerRadius = barW * 0.5;
    UIView *inner = [self.handleBar viewWithTag:801];
    /* 每次排布都按当前偏好重刷一次：设置页改完颜色，回到桌面立刻就是新颜色 */
    UIColor *barColor = JBSHandleUIColor();
    self.handleBar.backgroundColor = barColor;
    /* 渐变档：铺一层 CAGradientLayer，纯色档把它摘掉 */
    NSArray<UIColor *> *grad = JBSHandleGradient();
    CAGradientLayer *gradLayer = (CAGradientLayer *)[self.handleBar.layer valueForKey:@"jbsGrad"];
    if (grad.count == 2) {
        if (![gradLayer isKindOfClass:CAGradientLayer.class]) {
            gradLayer = [CAGradientLayer layer];
            gradLayer.startPoint = CGPointMake(0.5, 0.0);
            gradLayer.endPoint = CGPointMake(0.5, 1.0);
            gradLayer.cornerRadius = barW * 0.5;
            gradLayer.masksToBounds = YES;
            [self.handleBar.layer insertSublayer:gradLayer atIndex:0];
            [self.handleBar.layer setValue:gradLayer forKey:@"jbsGrad"];
        }
        gradLayer.frame = self.handleBar.bounds;
        gradLayer.cornerRadius = barW * 0.5;
        gradLayer.colors = @[(id)grad[0].CGColor, (id)grad[1].CGColor];
    } else if ([gradLayer isKindOfClass:CAGradientLayer.class]) {
        [gradLayer removeFromSuperlayer];
        [self.handleBar.layer setValue:nil forKey:@"jbsGrad"];
    }
    /* 同色光晕：短柄像贴着边缘发一条光，夜里辨识度高，也不刺眼 */
    self.handleBar.layer.shadowColor = barColor.CGColor;
    self.handleBar.layer.shadowOpacity = 0.45;
    self.handleBar.layer.shadowRadius = 8.0;
    self.handleBar.layer.shadowOffset = CGSizeZero;
    self.handleBar.layer.masksToBounds = NO;
    if (inner) inner.backgroundColor = [UIColor colorWithWhite:1 alpha:0.42];
    if (inner) {
        inner.frame = CGRectMake((barW - 2.5) * 0.5, 9.0 * scale,
                                 2.5, MAX(8.0, barH - 18.0 * scale));
        inner.layer.cornerRadius = 1.5;   /* 球模式会把它改成圆点，切回来要还原 */
    }
}

/* 悬浮球布局：和短柄共用同一个窗口、同一套手势，只换外形。
 * 平时把窗口一半推出屏幕 → 球贴边露出半颗；拖动时整颗回到屏内，能看清落点。 */
- (void)layoutBall {
    UIWindow *w = self.handleWindow;
    if (!w || !w.windowScene) return;
    CGRect screen = w.windowScene.coordinateSpace.bounds;
    UIEdgeInsets safe = w.rootViewController.view.safeAreaInsets;
    BOOL right = JBSQuickPrefBool(@"HandleEdgeRight", YES);

    CGFloat D = JBSQuickPrefDouble(@"BallSize", 44.0);
    if (D < 28.0) D = 28.0;
    if (D > 64.0) D = 64.0;
    ((JBSHandleWindow *)w).ballMode = YES;
    ((JBSHandleWindow *)w).ballDiameter = D;

    CGFloat hotW = D;
    CGFloat hotH = D + 24.0;              /* 上下各 12pt 触摸余量，手指压偏也能拖 */
    CGFloat cy = JBSEdgeCenter(self.handleCenterY, screen.size.height,
                               safe.top, safe.bottom, hotH);
    self.handleCenterY = cy;

    CGFloat fullX = right ? screen.size.width - D : 0.0;
    CGFloat halfX = right ? screen.size.width - D * 0.5 : -D * 0.5;

    if (self.dragging) {
        w.frame = CGRectMake(fullX, 0, hotW, screen.size.height);
        self.hotView.frame = CGRectMake(0, cy - hotH * 0.5, hotW, hotH);
    } else {
        w.frame = CGRectMake(halfX, cy - hotH * 0.5, hotW, hotH);
        self.hotView.frame = CGRectMake(0, 0, hotW, hotH);
    }

    UIView *ball = self.handleBar;
    if (!ball) return;
    ball.frame = CGRectMake(0, (hotH - D) * 0.5, D, D);
    ball.layer.cornerRadius = D * 0.5;
    ball.layer.cornerCurve = kCACornerCurveContinuous;
    ball.layer.borderWidth = 1.0;
    ball.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.50].CGColor;

    UIColor *c = JBSHandleUIColor();
    /* 半透明：球是"玻璃珠"，压在页面上也要能隐约看见底下的字 */
    ball.backgroundColor = [c colorWithAlphaComponent:0.55];
    ball.layer.shadowColor = c.CGColor;
    ball.layer.shadowOpacity = 0.50;
    ball.layer.shadowRadius = 10.0;
    ball.layer.shadowOffset = CGSizeZero;
    ball.layer.masksToBounds = NO;

    NSArray<UIColor *> *grad = JBSHandleGradient();
    CAGradientLayer *gradLayer = (CAGradientLayer *)[ball.layer valueForKey:@"jbsGrad"];
    if (grad.count == 2) {
        if (![gradLayer isKindOfClass:CAGradientLayer.class]) {
            gradLayer = [CAGradientLayer layer];
            gradLayer.startPoint = CGPointMake(0.2, 0.0);
            gradLayer.endPoint = CGPointMake(0.8, 1.0);
            [ball.layer insertSublayer:gradLayer atIndex:0];
            [ball.layer setValue:gradLayer forKey:@"jbsGrad"];
        }
        gradLayer.frame = ball.bounds;
        gradLayer.cornerRadius = D * 0.5;
        gradLayer.masksToBounds = YES;
        gradLayer.colors = @[(id)[grad[0] colorWithAlphaComponent:0.60].CGColor,
                             (id)[grad[1] colorWithAlphaComponent:0.42].CGColor];
    } else if ([gradLayer isKindOfClass:CAGradientLayer.class]) {
        [gradLayer removeFromSuperlayer];
        [ball.layer setValue:nil forKey:@"jbsGrad"];
    }

    /* 中心高光点：原来竖条里那条白色内芯，球模式改成一个圆点，
     * 让"透明玻璃"有个视觉重心，也不至于空成一片 */
    UIView *inner = [ball viewWithTag:801];
    if (inner) {
        CGFloat d2 = D * 0.24;
        inner.frame = CGRectMake((D - d2) * 0.5, (D - d2) * 0.5, d2, d2);
        inner.layer.cornerRadius = d2 * 0.5;
        inner.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    }

    static CGFloat lastD = -1;
    if (fabs(D - lastD) > 0.5) {
        lastD = D;
        JBSQuickLog(@"悬浮球：布局 D=%.0f hotW=%.0f hotH=%.0f 边=%@ 贴边=%@",
                    D, hotW, hotH, right ? @"右" : @"左",
                    self.dragging ? @"整颗" : @"半隐");
    }
}

#pragma mark - 手势

- (void)handleTapped:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (JBSQuickPrefBool(@"SwipeToOpen", NO)) {
        /* 用户选了"轻扫呼出"：点按不弹，避免边缘误触。
         * 长按换边、上下拖动调位置仍然可用。 */
        JBSQuickLog(@"短柄：点按忽略（当前是轻扫呼出）");
        return;
    }
    [self presentRingFromHandle];
}


- (void)handlePanned:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.handleWindow];
    CGRect screen = self.handleWindow.windowScene.coordinateSpace.bounds;
    UIEdgeInsets safe = self.handleWindow.rootViewController.view.safeAreaInsets;
    CGFloat hotH = self.hotView.bounds.size.height;

    /* 轻扫呼出的判据全放在这里：pan 是唯一一定能拿到触摸的手势，
     * 而且热区只有 56pt 宽，用"向内水平位移"比系统 swipe 稳得多。 */
    BOOL swipeOn = JBSQuickPrefBool(@"SwipeToOpen", NO);
    BOOL rightEdge = JBSQuickPrefBool(@"HandleEdgeRight", YES);
    CGFloat inward = rightEdge ? -t.x : t.x;          /* 往屏幕里为正 */

    if (g.state == UIGestureRecognizerStateBegan) {
        self.swipeFired = NO;
        self.lockHintShown = NO;
        /* 这里不能马上进入拖动：一进入就会把短柄窗口拉成整条边缘，
         * 布局变化会把同时进行的 tap 取消掉 —— 这正是"点一下经常没反应"的主因。 */
        return;
    }
    if (g.state == UIGestureRecognizerStateChanged) {
        /* 轻扫：向内划够距离就呼出。位移 26pt 起步，或者划得快（>550pt/s）
         * 只要 12pt 也算 —— 手轻的人不用把手指拖到屏幕中间。 */
        if (swipeOn && !self.swipeFired && !self.dragging) {
            CGPoint v = [g velocityInView:self.handleWindow];
            CGFloat inwardV = rightEdge ? -v.x : v.x;
            if (inward > fabs(t.y) * 1.2 &&
                (inward > 26.0 || (inward > 12.0 && inwardV > 550.0))) {
                self.swipeFired = YES;
                JBSQuickLog(@"短柄：轻扫呼出 inward=%.0f dy=%.0f v=%.0f", inward, t.y, inwardV);
                UIImpactFeedbackGenerator *fb =
                    [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
                [fb impactOccurred];
                [self presentRingFromHandle];
                return;
            }
        }
        if (self.swipeFired) return;
        /* 「固定短柄位置」打开后，纵向拖动一律不认 —— 轻扫呼出仍然照常，
         * 只是不再挪地方。想改位置先去设置里关掉这个开关。 */
        if (JBSQuickPrefBool(@"HandleLocked", NO)) {
            if (fabs(t.y) > fabs(t.x) && fabs(t.y) > 6.0 && !self.lockHintShown) {
                self.lockHintShown = YES;
                JBSQuickLog(@"短柄：位置已固定，忽略拖动");
            }
            return;
        }
        /* 只在明显纵向移动时才当"调位置"，否则留给别的动作 */
        if (fabs(t.y) > fabs(t.x) && fabs(t.y) > 6.0) {
            if (!self.dragging) {
                self.dragging = YES;
                self.dragStartLoaded = NO;
                [self layoutHandle];
            }
            /* 用拖动起点 + 总位移，而不是每次累加 delta：
             * 累加会因为夹取截断而漂移，手一松短柄就跑到别的地方。 */
            if (!self.dragStartLoaded) {
                self.dragStartY = self.handleCenterY;
                self.dragStartLoaded = YES;
            }
            self.handleCenterY = JBSEdgeCenter(self.dragStartY + t.y, screen.size.height,
                                               safe.top, safe.bottom, hotH);
            [self layoutHandle];
        }
        return;
    }
    if (g.state == UIGestureRecognizerStateEnded) {
        BOOL wasDrag = self.dragging;
        self.dragging = NO;
        self.dragStartLoaded = NO;
        [self layoutHandle];
        /* 没真拖动就别写 HandleCenterY：每划一下都写一次会让
         * 偏好通知刷屏，SpringBoard 跟着白重排一次。 */
        if (wasDrag) JBSQuickSetPref(@"HandleCenterY", @((double)self.handleCenterY));
        self.swipeFired = NO;
    } else if (g.state == UIGestureRecognizerStateCancelled ||
               g.state == UIGestureRecognizerStateFailed) {
        /* 被系统边缘手势抢走触摸时会收到 Cancelled：位移够就补一次呼出，
         * 否则用户会觉得"划了但没反应"。 */
        if (swipeOn && !self.swipeFired && !self.dragging &&
            inward > 30.0 && inward > fabs(t.y)) {
            self.swipeFired = YES;
            JBSQuickLog(@"短柄：轻扫呼出（Cancelled 兜底）inward=%.0f", inward);
            [self presentRingFromHandle];
        }
        self.dragging = NO;
        self.dragStartLoaded = NO;
        [self layoutHandle];
        self.swipeFired = NO;
    }
}

- (void)handleLongPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    /* 位置固定时长按不再换边，只给一下轻震表示"收到但锁着" */
    if (JBSQuickPrefBool(@"HandleLocked", NO)) {
        JBSQuickLog(@"短柄：位置已固定，长按不换边");
        UIImpactFeedbackGenerator *fb =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [fb impactOccurred];
        return;
    }
    /* 长按换边 —— 和 JiboSplit 一致，用户已有肌肉记忆 */
    BOOL right = JBSQuickPrefBool(@"HandleEdgeRight", YES);
    JBSQuickSetPref(@"HandleEdgeRight", @(!right));
    UIImpactFeedbackGenerator *fb =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [fb impactOccurred];
    [self layoutHandle];
    JBSQuickLog(@"短柄：换到%@边缘", !right ? @"右" : @"左");
}

#pragma mark - 环

- (void)presentRingFromHandle {
    /* 自定义槽填的是 App 显示名时，提前在后台把名字解析好：
     * 等用户从呼出到点下去这一两秒过去，点的时候就是直接拉起，不再卡。 */
    JBSWarmCustomTargets();

    if (self.ring) { [self dismissRing]; return; }
    UIWindowScene *scene = [self frontScene];
    if (!scene) { JBSQuickLog(@"环：没有前台 scene"); return; }
    /* 设置页里的"立即呼出"是在 Preferences 前台时发通知过来的，
     * 那种情况下 SpringBoard 的 scene 不是前台，往非前台 scene 塞一个
     * Normal+200 的窗口既画不出来也容易把 SB 送走 —— 直接跳过并记日志。 */
    if (scene.activationState != UISceneActivationStateForegroundActive) {
        JBSQuickLog(@"环：scene 非前台（state=%ld），忽略", (long)scene.activationState);
        return;
    }

    CGRect screen = scene.coordinateSpace.bounds;
    UIEdgeInsets safe = self.handleWindow.rootViewController.view.safeAreaInsets;

    BOOL right = JBSQuickPrefBool(@"HandleEdgeRight", YES);
    CGFloat hotW = self.hotView.bounds.size.width ?: 52.0;
    /* 环心安在短柄中心 —— 环从手柄"长出来"，视觉上就是手柄张开 */
    CGPoint anchor = CGPointMake(right ? screen.size.width - hotW * 0.5 : hotW * 0.5,
                                self.handleCenterY);

    NSArray<JBSQuickAction *> *actions = JBSDefaultQuickActions();
    if (actions.count == 0) {
        JBSQuickLog(@"环：没有启用任何动作");
        return;
    }

    JBSRingView *ring = [[JBSRingView alloc] initWithAnchor:anchor
                                                 edgeRight:right
                                                safeInsets:safe
                                                     items:actions];
    ring.tapSelectEnabled = YES;
    JBSQuickLog(@"环：展开 %lu 行 anchor=(%.0f,%.0f) 右侧=%d 主题=%ld",
                (unsigned long)actions.count, anchor.x, anchor.y, (int)right,
                (long)JBSQuickPrefInt(@"PanelTheme", 0));
    __weak typeof(self) weak = self;

    ring.onItemSelected = ^(JBSQuickAction *a) {
        typeof(self) s = weak;
        if (!s) return;
        /* 打开 App 的行不再等收起动画：动作先发出去，面板同时收。
         * 以前是"播完 0.1 秒收起动画再启动"，白等一截，用户感受到的就是卡。 */
        BOOL launchesApp = [a.identifier hasPrefix:@"custom"] || a.urlSchemes.count > 0;
        if (launchesApp) {
            /* 顺序很重要：先把面板收掉（纯 UI，立刻有反馈），再发启动请求。
             * 反过来的话，只要启动那一步慢一点，用户看到的就是"面板点住不动"。 */
            [s dismissRing];
            BOOL ok = JBSRunQuickAction(a);
            JBSQuickLog(@"环：动作 %@ 立即执行 结果=%d", a.identifier, ok);
            return;
        }
        [s dismissRingCompletion:^{
            BOOL ok = JBSRunQuickAction(a);
            JBSQuickLog(@"环：动作 %@ 执行结果=%d", a.identifier, ok);
        }];
    };
    ring.onCancel = ^{
        typeof(self) s = weak;
        [s dismissRing];
    };
    /* 长按 = 副动作。只给两行做，别把长按铺满整张面板：
     *   截屏 → 区域截屏（这两件事本来就是一家人）
     *   剪贴板 → 清空历史（历史攒多了只能进设置清，太绕） */
    ring.onItemLongPressed = ^(JBSQuickAction *a) {
        typeof(self) s = weak;
        if (!s) return;
        if ([a.identifier isEqualToString:@"screenshot"]) {
            /* 区域截屏已经是「截屏」的长按副动作，面板里不再单列一行，
             * 所以这里直接调选区入口，不再依赖某个动作是否启用。 */
            JBSQuickLog(@"环：长按截屏 -> 区域截屏");
            [s dismissRingCompletion:^{
                JBSHapticNotify(YES);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    if (!JBSQuickRegionShotOpen()) {
                        JBSQuickLog(@"区域截屏：打不开选区");
                        JBSHapticNotify(NO);
                    }
                });
            }];
            return;
        }
        /* 主副配对的动作（扫一扫：点拨微信/长按支付宝；付款码：点拨支付宝/长按微信）。
         * 副动作走的就是这条通用路，不再逐行写特判。 */
        if (a.altSchemes.count) {
            JBSQuickAction *alt = [JBSQuickAction actionWithIdentifier:a.identifier
                                                                 title:a.title
                                                                symbol:a.symbol];
            alt.urlSchemes = a.altSchemes;
            JBSQuickLog(@"环：长按 %@ -> 副动作（%lu 条）", a.identifier,
                        (unsigned long)a.altSchemes.count);
            [s dismissRingCompletion:^{
                JBSHapticImpact(2);
                JBSRunQuickAction(alt);
            }];
            return;
        }
        if ([a.identifier isEqualToString:@"clipboard"]) {
            JBSQuickLog(@"环：长按剪贴板 -> 清空历史");
            [s dismissRingCompletion:^{
                [JBSClipStore.shared clearAll];
                JBSHapticNotify(YES);
                JBSQuickLog(@"环：剪贴板历史已清空");
            }];
            return;
        }
        JBSQuickLog(@"环：长按 %@ 没有副动作", a.identifier);
        [s dismissRing];
    };

    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    /* 比短柄高，比系统 alert 低 —— 这样"允许粘贴"这类系统提示会盖在环上面 */
    w.windowLevel = UIWindowLevelNormal + 200.0;
    w.backgroundColor = UIColor.clearColor;
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    w.rootViewController = vc;
    /* 显式给尺寸：容器是 0 尺寸时子视图照样能画出来，
     * 但 hitTest 走不进去 —— 表现就是"环看得见、点它没反应"。 */
    vc.view.frame = screen;
    ring.frame = screen;
    [vc.view addSubview:ring];
    w.hidden = NO;

    self.ringWindow = w;
    self.ring = ring;

    /* 展开动画：0→1 一次性播完。点按式没有"拖出"过程，
     * 所以直接给满进度，靠 ease 的过冲来表现"弹出"。 */
    ring.alpha = 0.0;
    [UIView animateWithDuration:0.001 animations:^{ ring.alpha = 1.0; } completion:^(BOOL f) {
        [ring revealWithProgress:1.0];
    }];
    /* 展开即读一次系统状态：手电开着、已静音、正在录屏那几行会亮起来 */
    [ring refreshActiveStates];
    JBSHapticImpact(0);
    JBSQuickLog(@"环：已展开 %lu 个动作 anchor=(%.0f,%.0f) edge=%@",
                (unsigned long)actions.count, anchor.x, anchor.y, right ? @"右" : @"左");
}

- (void)dismissRing {
    [self dismissRingCompletion:nil];
}

- (void)dismissRingCompletion:(void (^)(void))completion {
    JBSRingView *ring = self.ring;
    UIWindow *w = self.ringWindow;
    self.ring = nil;
    self.ringWindow = nil;
    if (!ring) {
        /* 环可能已经被谁拆掉了，但窗口必须自己收干净：
         * 真机上出现过"点了截图，屏幕上留一块空面板"就是这个窗口没关。 */
        if (w) {
            [ring removeFromSuperview];
            w.hidden = YES;
            w.rootViewController = nil;
        }
        if (completion) completion();
        return;
    }
    [ring dismissWithSelection:YES completion:^{
        [ring removeFromSuperview];
        w.hidden = YES;
        w.rootViewController = nil;
        if (completion) completion();
    }];
}

@end
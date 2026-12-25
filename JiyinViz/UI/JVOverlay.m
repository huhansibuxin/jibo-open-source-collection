// JVOverlay.m — 悬浮层管理（图标 + 频谱 + 面板 + 开关 + 自动大小）
// 作者：季伯腾
#import "JVOverlay.h"
#import "JVOverlayWindow.h"
#import "JVBadgeView.h"
#import "../Render/JVVizView.h"
#import "JVPanel.h"
#import "JVTapWatcher.h"
#import "../Support/JVPrefs.h"

#define JV_LOG(fmt, ...) NSLog(@"[Jiyin] " fmt, ##__VA_ARGS__)

@interface JVOverlay () <JVVizViewDelegate>
@end

@implementation JVOverlay {
    JVOverlayWindow *_win;
    JVVizView *_viz;
    JVPanel *_panel;
    JVBadgeView *_badge;
    BOOL _locked;
    BOOL _visible;
    CGFloat _widthFrac;
}

+ (instancetype)shared {
    static JVOverlay *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JVOverlay new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _locked = JVPrefsBool(@"locked", NO);
        _visible = JVPrefsBool(@"visible", YES);   /* 默认开着，装上就能看到 */
        _widthFrac = JVPrefsFloat(@"width", 0.94f);
    }
    return self;
}

- (BOOL)attached { return _win != nil; }
- (BOOL)visible { return _visible; }
- (BOOL)locked { return _locked; }
- (CGFloat)widthFraction { return _widthFrac; }

#pragma mark - 宿主窗口

- (UIWindow *)hostWindow {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (ws.activationState != UISceneActivationStateForegroundActive &&
                ws.activationState != UISceneActivationStateForegroundInactive) continue;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) return w;
            }
            for (UIWindow *w in ws.windows) {
                if (w.windowLevel == UIWindowLevelNormal && w.rootViewController) return w;
            }
        }
        return nil;
    }
    return [UIApplication sharedApplication].keyWindow;
}

#pragma mark - 挂载

- (void)attach {
    if (_win) return;
    UIWindow *host = [self hostWindow];
    if (!host) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!self->_win) [self attach];
        });
        return;
    }

    UIScreen *screen = host.screen ?: [UIScreen mainScreen];
    CGRect bounds = screen.bounds;
    CGSize S = bounds.size;

    _win = [[JVOverlayWindow alloc] initWithFrame:bounds];
    _win.backgroundColor = [UIColor clearColor];
    _win.windowLevel = UIWindowLevelNormal + 1.0;
    _win.userInteractionEnabled = YES;
    _win.opaque = NO;
    _win.hidden = NO;

    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = [UIColor clearColor];
    vc.view.frame = bounds;
    _win.rootViewController = vc;
    if (@available(iOS 13.0, *)) {
        if (host.windowScene) _win.windowScene = host.windowScene;
    }
    [_win makeKeyAndVisible];
    [host makeKeyWindow];   /* 把 keyWindow 还给抖音，避免键盘/输入异常 */

    /* ---- 频谱 ---- */
    _viz = [[JVVizView alloc] initWithFrame:CGRectZero];
    _viz.delegate = self;
    _viz.palette = JVPrefsInt(@"palette", 0);
    _viz.sensitivity = JVPrefsFloat(@"sensitivity", 1.0f);
    _viz.widthFraction = _widthFrac;
    _viz.locked = _locked;
    _viz.hidden = !_visible;
    [vc.view addSubview:_viz];

    CGPoint nc = CGPointMake(JVPrefsFloat(@"nx", 0.5f), JVPrefsFloat(@"ny", 0.40f));
    [_viz applyNormCenter:nc inBounds:S];
    if (_visible) [_viz start];

    /* ---- 悬浮图标 ---- */
    _badge = [[JVBadgeView alloc] initWithFrame:CGRectMake(0, 0, 46, 46)];
    __weak typeof(self) weakSelf = self;
    _badge.onTap = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s toggleVisible];
    };
    _badge.onMoved = ^(CGPoint nc2) {
        JVPrefsSetFloat(@"badgeX", (float)nc2.x);
        JVPrefsSetFloat(@"badgeY", (float)nc2.y);
    };
    [vc.view addSubview:_badge];

    CGFloat bx = JVPrefsFloat(@"badgeX", 0.88f);
    CGFloat by = JVPrefsFloat(@"badgeY", 0.72f);
    _badge.center = CGPointMake(bx * S.width, by * S.height);
    [_badge setActive:_visible];
    [_badge setLocked:_locked];

    /* 只允许频谱和图标接触摸，其余全部穿透给抖音 */
    _win.interactiveViews = @[ _viz, _badge ];

    /* ---- 手势 ---- */
    JVTapWatcher *watcher = [JVTapWatcher shared];
    watcher.onThreeFingerDoubleTap = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s toggleVisible];
    };
    watcher.onFourFingerLongPress = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s showSettings];
    };
    [watcher start];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];

    JV_LOG(@"悬浮层已挂载 %.0fx%.0f 频谱=%@ 图标=(%.0f,%.0f)",
           S.width, S.height, _visible ? @"开" : @"关", bx * S.width, by * S.height);
}

- (void)appDidBecomeActive:(NSNotification *)n {
    if (!_win) return;
    if (!_viz.window) {
        [self detach];
        [self attach];
        return;
    }
    if (_visible) [_viz start];
}

- (void)detach {
    [_viz stop];
    [_viz removeFromSuperview];
    _viz = nil;
    [_badge removeFromSuperview];
    _badge = nil;
    [_panel removeFromSuperview];
    _panel = nil;
    _win.interactiveViews = nil;
    _win.hidden = YES;
    _win.rootViewController = nil;
    _win = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - 开关

- (void)toggleVisible {
    [self setVisible:!_visible];
}

- (void)setVisible:(BOOL)visible {
    _visible = visible;
    JVPrefsSetBool(@"visible", visible);
    if (!_win) return;

    _viz.hidden = !visible;
    if (visible) {
        [_viz start];
    } else {
        [_viz stop];
    }
    [_badge setActive:visible];
    if (!visible && _panel) [self hideSettings];
    JV_LOG(@"频谱 %@", visible ? @"显示" : @"隐藏");
}

#pragma mark - 设置

- (void)setPalette:(NSInteger)palette {
    JVPrefsSetInt(@"palette", (int)palette);
    if (_viz) _viz.palette = palette;
}

- (void)setSensitivity:(CGFloat)sensitivity {
    JVPrefsSetFloat(@"sensitivity", (float)sensitivity);
    if (_viz) _viz.sensitivity = sensitivity;
}

- (void)setWidthFraction:(CGFloat)fraction {
    _widthFrac = fraction;
    JVPrefsSetFloat(@"width", (float)fraction);
    if (_viz && _viz.superview) {
        [_viz applyNormCenter:_viz.normCenter inBounds:_viz.superview.bounds.size];
    }
}

- (void)setLocked:(BOOL)locked {
    _locked = locked;
    JVPrefsSetBool(@"locked", locked);
    if (_viz) _viz.locked = locked;
    [_badge setLocked:locked];
    [_panel setLocked:locked];
}

- (void)applyAutoSize {
    if (!_win || !_viz) return;
    CGSize S = _win.bounds.size;
    if (S.width < 2) return;

    CGFloat frac;
    if (S.width < 380.f) frac = 0.98f;
    else if (S.width < 430.f) frac = 0.94f;
    else frac = 0.86f;

    _widthFrac = frac;
    JVPrefsSetFloat(@"width", (float)frac);
    _viz.widthFraction = frac;

    CGPoint nc = CGPointMake(0.5f, 0.40f);
    JVPrefsSetFloat(@"nx", nc.x);
    JVPrefsSetFloat(@"ny", nc.y);
    [_viz applyNormCenter:nc inBounds:S];
    JV_LOG(@"自动大小 %.0f%% 位置居中偏上", frac * 100);
}

- (void)resetPosition {
    if (!_viz || !_viz.superview) return;
    CGPoint nc = CGPointMake(0.5f, 0.40f);
    JVPrefsSetFloat(@"nx", nc.x);
    JVPrefsSetFloat(@"ny", nc.y);
    [_viz applyNormCenter:nc inBounds:_viz.superview.bounds.size];
}

#pragma mark - 面板

- (void)showSettings {
    if (!_win || _panel) return;
    _panel = [[JVPanel alloc] initWithSize:_win.bounds.size];
    [_panel setLocked:_locked];
    [_win.rootViewController.view addSubview:_panel];
    _win.interactiveViews = @[ _panel, _viz, _badge ];
    JV_LOG(@"设置面板已打开");
}

- (void)hideSettings {
    if (!_panel) return;
    [_panel removeFromSuperview];
    _panel = nil;
    _win.interactiveViews = @[ _viz, _badge ];
}

#pragma mark - JVVizViewDelegate

- (void)vizViewDidTap:(JVVizView *)view {
    if (_panel) [self hideSettings];
    else [self showSettings];
}

- (void)vizView:(JVVizView *)view didMoveToCenter:(CGPoint)normCenter {
    JVPrefsSetFloat(@"nx", (float)normCenter.x);
    JVPrefsSetFloat(@"ny", (float)normCenter.y);
}

- (void)vizView:(JVVizView *)view didChangeWidthFraction:(CGFloat)fraction {
    _widthFrac = fraction;
    JVPrefsSetFloat(@"width", (float)fraction);
    [_panel syncWidth:fraction];
}

@end
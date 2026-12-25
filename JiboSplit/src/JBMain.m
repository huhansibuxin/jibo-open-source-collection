// 季伯分屏（从零重写）
// 思路来自「优雅分屏」已验证的做法：不动 App 的 scene settings，也不自造 FBScene，
// 而是向这个 App 的 SBSceneHandle 再申请一个 sceneView 呈现（同一 scene 允许多呈现）。
// 这样画面实时、App 不注销、内容不裁切；我们只对自己这层窗口做等比缩放。
//
// 0.1.0 目标：先把「能被注入」「短柄能收触摸」「小窗能出画面」这三件事跑通，
// 其余（上下分屏、收纳条、组卡片）后续版本再加。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

#define JBLog(fmt, ...) [JBLogStore append:[NSString stringWithFormat:fmt, ##__VA_ARGS__]]

#pragma mark - 日志

@interface JBLogStore : NSObject
+ (void)append:(NSString *)line;
@end

@implementation JBLogStore
+ (void)append:(NSString *)line {
    static NSString *path = nil;
    if (!path) {
        for (NSString *d in @[@"/var/mobile/Library/JiboSplit", @"/var/jb/var/mobile/Library/JiboSplit"]) {
            if ([[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES
                                                        attributes:nil error:NULL]) {
                path = [d stringByAppendingPathComponent:@"trace.log"];
                break;
            }
        }
    }
    if (!path) return;
    NSString *out = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], line];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) {
        [out writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        return;
    }
    @try {
        [fh seekToEndOfFile];
        [fh writeData:[out dataUsingEncoding:NSUTF8StringEncoding]];
    } @finally {
        [fh closeFile];
    }
}
@end

#pragma mark - 偏好

static NSString *const JBDomain = @"com.jiboteng.split";

static BOOL JBBool(NSString *key, BOOL def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)JBDomain);
    if (!v) return def;
    BOOL r = [(__bridge id)v boolValue];
    CFRelease(v);
    return r;
}

static double JBDouble(NSString *key, double def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)JBDomain);
    if (!v) return def;
    double r = [(__bridge id)v doubleValue];
    CFRelease(v);
    return r;
}

#pragma mark - 系统对象

// 都按「优雅分屏」还原出来的真实类名走，不用私有头文件
static id JBSceneManager(void) {
    Class c = NSClassFromString(@"SBSceneManagerCoordinator");
    if (![c respondsToSelector:@selector(mainDisplaySceneManager)]) return nil;
    return [c performSelector:@selector(mainDisplaySceneManager)];
}

static id JBAppFor(NSString *bundleId) {
    Class c = NSClassFromString(@"SBApplicationController");
    if (![c respondsToSelector:@selector(sharedInstance)]) return nil;
    id ctrl = [c performSelector:@selector(sharedInstance)];
    if (![ctrl respondsToSelector:@selector(applicationWithBundleIdentifier:)]) return nil;
    return [ctrl performSelector:@selector(applicationWithBundleIdentifier:) withObject:bundleId];
}

static id JBLocalizedString(id obj, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (![obj respondsToSelector:s]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, s);
}

static UIImage *JBAppIcon(NSString *bundleId) {
    SEL s = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if (![UIImage respondsToSelector:s]) return nil;
    return ((UIImage *(*)(id, SEL, NSString *, NSInteger, CGFloat))objc_msgSend)(
        [UIImage class], s, bundleId, 2, [UIScreen mainScreen].scale);
}

static NSArray *JBInstalledApps(void) {
    // 用 LSApplicationWorkspace 拿已安装的第三方 App，比遍历 SBApplicationController 稳
    Class ws = NSClassFromString(@"LSApplicationWorkspace");
    id w = [ws respondsToSelector:@selector(defaultWorkspace)] ? [ws performSelector:@selector(defaultWorkspace)] : nil;
    NSArray *all = [w respondsToSelector:@selector(allInstalledApplications)]
        ? [w performSelector:@selector(allInstalledApplications)] : nil;
    NSMutableArray *out = [NSMutableArray array];
    for (id proxy in all) {
        NSString *bid = JBLocalizedString(proxy, @"applicationIdentifier");
        NSString *name = JBLocalizedString(proxy, @"localizedName");
        if (!bid.length) continue;
        // 只留用户装的 App，排除系统
        id type = JBLocalizedString(proxy, @"applicationType");
        if (type && [type respondsToSelector:@selector(description)]) {
            NSString *d = [type description];
            if ([d rangeOfString:@"System"].location != NSNotFound) continue;
        }
        [out addObject:@{@"id": bid, @"name": name.length ? name : bid}];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedStandardCompare:b[@"name"]];
    }];
    return out;
}

#pragma mark - 呈现层

// 这一层只做「画」和「收触摸」：全屏窗口，除自己的子视图外一律不吃触摸
@interface JBRootView : UIView
@end

@implementation JBRootView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    for (UIView *v in self.subviews.reverseObjectEnumerator) {
        if (v.hidden || v.alpha < 0.02 || !v.userInteractionEnabled) continue;
        CGPoint p = [v convertPoint:point fromView:self];
        if (CGRectContainsPoint(v.bounds, p)) {
            UIView *hit = [v hitTest:p withEvent:event];
            if (hit) return hit;
        }
    }
    return nil;
}
@end

@interface JBWindow : UIWindow
@end

@implementation JBWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self.rootViewController.view) ? nil : v;
}
@end

#pragma mark - 主控

@interface JBSplit : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic) BOOL booted;
@property (nonatomic) CGSize screenSize;
// 常驻层
@property (nonatomic, strong) JBWindow *rootWindow;
@property (nonatomic, strong) JBRootView *rootView;
@property (nonatomic, strong) UIView *edgeHot;       // 屏幕右缘热区
@property (nonatomic, strong) UIView *chooser;       // 选应用卡片
@property (nonatomic, strong) UIScrollView *chooserScroll;
// 小窗层
@property (nonatomic, strong) JBWindow *paneWindow;
@property (nonatomic, strong) UIView *paneClip;
@property (nonatomic, strong) UIView *sceneView;
@property (nonatomic, strong) UIView *topLine;
@property (nonatomic, strong) UIView *corner;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic) id sceneHandle;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic) NSInteger pollTicks;
@property (nonatomic) CGFloat paneScale;
@property (nonatomic) NSTimer *pollTimer;
@end

@implementation JBSplit

+ (instancetype)shared {
    static JBSplit *s;
    if (!s) s = [JBSplit new];
    return s;
}

- (UIWindowScene *)windowScene {
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        if (s.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)s;
    }
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) return (UIWindowScene *)s;
    }
    // 兜底：向 scene manager 要它自己的 windowScene
    id mgr = JBSceneManager();
    if ([mgr respondsToSelector:@selector(windowScene)]) {
        id ws = [mgr performSelector:@selector(windowScene)];
        if ([ws isKindOfClass:[UIWindowScene class]]) return ws;
    }
    return nil;
}

#pragma mark 启动

- (void)boot {
    if (self.booted) return;
    self.booted = YES;
    self.screenSize = [UIScreen mainScreen].bounds.size;
    self.paneScale = MAX(0.4, MIN(0.95, JBDouble(@"PaneScale", 0.66)));
    JBLog(@"启动 0.1.0 屏幕 %.0fx%.0f", self.screenSize.width, self.screenSize.height);
    [self buildRootWindow];
    [self buildEdge];
    [self flashBanner];
    if (!self.rootWindow) JBLog(@"启动失败：拿不到 windowScene");
}

- (void)buildRootWindow {
    UIWindowScene *ws = [self windowScene];
    if (!ws) return;
    self.rootWindow = [[JBWindow alloc] initWithWindowScene:ws];
    self.rootWindow.frame = [UIScreen mainScreen].bounds;
    self.rootWindow.windowLevel = UIWindowLevelStatusBar + 5;
    self.rootWindow.backgroundColor = UIColor.clearColor;
    UIViewController *vc = [UIViewController new];
    self.rootView = [[JBRootView alloc] initWithFrame:self.rootWindow.bounds];
    self.rootView.backgroundColor = UIColor.clearColor;
    self.rootView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    vc.view = self.rootView;
    self.rootWindow.rootViewController = vc;
    self.rootWindow.hidden = NO;
    JBLog(@"常驻层已建 windowScene=%@", NSStringFromClass([ws class]));
}

// 启动横幅：注入成功与否一眼可见
- (void)flashBanner {
    if (!self.rootView) return;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, 0, self.screenSize.width - 32, 72)];
    l.text = @"季伯分屏 0.1.0 已加载\n点屏幕右侧短柄呼出";
    l.numberOfLines = 2;
    l.textAlignment = NSTextAlignmentCenter;
    l.textColor = UIColor.whiteColor;
    l.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.88];
    l.layer.cornerRadius = 14;
    l.layer.borderWidth = 1.5;
    l.layer.borderColor = [UIColor colorWithRed:0.24 green:0.55 blue:1 alpha:1].CGColor;
    l.clipsToBounds = YES;
    l.center = CGPointMake(self.screenSize.width / 2, self.screenSize.height * 0.42);
    [self.rootView addSubview:l];
    [UIView animateWithDuration:0.25 animations:^{ l.alpha = 1; }];
    [l performSelector:@selector(removeFromSuperview) withObject:nil afterDelay:6.0];
}

#pragma mark 短柄

- (void)buildEdge {
    if (!self.rootView) return;
    self.edgeHot = [[UIView alloc] initWithFrame:CGRectMake(self.screenSize.width - 44,
                                                            self.screenSize.height * 0.5,
                                                            44, 160)];
    self.edgeHot.backgroundColor = UIColor.clearColor;
    self.edgeHot.userInteractionEnabled = YES;

    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(31, 52, 5, 56)];
    pill.backgroundColor = [UIColor colorWithWhite:1 alpha:0.62];
    pill.layer.cornerRadius = 2.5;
    pill.layer.borderWidth = 0.5;
    pill.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.25].CGColor;
    pill.userInteractionEnabled = NO;
    pill.tag = 7001;
    [self.edgeHot addSubview:pill];

    [self.edgeHot addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(edgeTapped:)]];
    [self.edgeHot addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(edgePanned:)]];
    [self.rootView addSubview:self.edgeHot];
    JBLog(@"短柄已挂到常驻层");
}

- (void)refreshEdge {
    BOOL show = JBBool(@"Enabled", YES) && JBBool(@"ShowHandle", YES);
    self.edgeHot.hidden = !show;
}

- (void)edgeTapped:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    JBLog(@"短柄：轻点");
    [self toggleChooser];
}

- (void)edgePanned:(UIPanGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [g translationInView:self.rootView];
        [g setTranslation:CGPointZero inView:self.rootView];
        CGRect f = self.edgeHot.frame;
        f.origin.y = MIN(MAX(f.origin.y + t.y, 90), self.screenSize.height - 220);
        self.edgeHot.frame = f;
    }
}

#pragma mark 选应用

- (void)toggleChooser {
    if (self.chooser) {
        [self.chooser removeFromSuperview];
        self.chooser = nil;
        self.chooserScroll = nil;
        JBLog(@"选应用：收起");
        return;
    }
    NSArray *apps = JBInstalledApps();
    JBLog(@"选应用：%lu 个", (unsigned long)apps.count);

    CGFloat w = MIN(self.screenSize.width - 48, 360);
    CGFloat h = MIN(self.screenSize.height * 0.62, 520);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((self.screenSize.width - w) / 2,
                                                            (self.screenSize.height - h) / 2, w, h)];
    card.backgroundColor = [UIColor colorWithWhite:0.10 alpha:0.96];
    card.layer.cornerRadius = 20;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(18, 14, w - 36, 24)];
    title.text = @"选一个应用，以小窗打开";
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [card addSubview:title];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(w - 46, 8, 38, 34);
    [close setTitle:@"✕" forState:UIControlStateNormal];
    [close setTitleColor:[UIColor colorWithWhite:1 alpha:0.7] forState:UIControlStateNormal];
    [close addTarget:self action:@selector(closeChooser) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 46, w, h - 46)];
    sv.alwaysBounceVertical = YES;
    CGFloat y = 6;
    NSInteger idx = 0;
    for (NSDictionary *app in apps) {
        UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
        row.frame = CGRectMake(10, y, w - 20, 56);
        row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        row.layer.cornerRadius = 12;
        row.tag = idx++;
        UIImage *icon = JBAppIcon(app[@"id"]);
        UIImageView *iv = [[UIImageView alloc] initWithImage:icon];
        iv.frame = CGRectMake(12, 10, 36, 36);
        iv.layer.cornerRadius = 9;
        iv.clipsToBounds = YES;
        iv.userInteractionEnabled = NO;
        [row addSubview:iv];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(60, 0, w - 90, 56)];
        name.text = app[@"name"];
        name.textColor = UIColor.whiteColor;
        name.font = [UIFont systemFontOfSize:15];
        name.userInteractionEnabled = NO;
        [row addSubview:name];
        objc_setAssociatedObject(row, "bid", app[@"id"], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row addTarget:self action:@selector(appRowTapped:) forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:row];
        y += 62;
    }
    sv.contentSize = CGSizeMake(w, y + 8);
    [card addSubview:sv];

    [self.rootView addSubview:card];
    self.chooser = card;
    self.chooserScroll = sv;
}

- (void)closeChooser {
    [self.chooser removeFromSuperview];
    self.chooser = nil;
    self.chooserScroll = nil;
}

- (void)appRowTapped:(UIButton *)btn {
    NSString *bid = objc_getAssociatedObject(btn, "bid");
    JBLog(@"选应用：点了 %@", bid);
    [self closeChooser];
    [self openApp:bid];
}

#pragma mark 打开小窗

- (void)openApp:(NSString *)bundleId {
    if (!bundleId.length) return;
    if (self.bundleId) [self killPane];
    self.bundleId = bundleId;

    id mgr = JBSceneManager();
    id app = JBAppFor(bundleId);
    if (!mgr || !app) { JBLog(@"打开失败：manager=%@ app=%@", mgr ? @"有" : @"无", app ? @"有" : @"无"); return; }

    id identity = [mgr performSelector:@selector(sceneIdentityForApplication:) withObject:app];
    id handle = identity ? [mgr performSelector:@selector(existingSceneHandleForSceneIdentity:) withObject:identity] : nil;
    if (!handle && identity) {
        Class rc = NSClassFromString(@"SBApplicationSceneHandleRequest");
        if ([rc respondsToSelector:@selector(defaultRequestForApplication:sceneIdentity:displayIdentity:)]) {
            id display = [mgr performSelector:@selector(displayIdentity)];
            id req = ((id (*)(id, SEL, id, id, id))objc_msgSend)(
                [rc class], @selector(defaultRequestForApplication:sceneIdentity:displayIdentity:), app, identity, display);
            if (req && [mgr respondsToSelector:@selector(fetchOrCreateApplicationSceneHandleForRequest:)]) {
                handle = ((id (*)(id, SEL, id))objc_msgSend)(
                    mgr, @selector(fetchOrCreateApplicationSceneHandleForRequest:), req);
            }
        }
    }
    if (!handle) { JBLog(@"打开失败：拿不到 scene handle"); return; }
    self.sceneHandle = handle;
    JBLog(@"handle=%@", NSStringFromClass([handle class]));

    if ([handle respondsToSelector:@selector(sceneIfExists)] && [handle performSelector:@selector(sceneIfExists)]) {
        [self attachSceneView];
        return;
    }
    [self launchSuspended:bundleId];
    self.pollTicks = 0;
    [self.pollTimer invalidate];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.3 target:self selector:@selector(pollScene) userInfo:nil repeats:YES];
}

- (void)launchSuspended:(NSString *)bundleId {
    Class sc = NSClassFromString(@"FBSOpenApplicationService");
    id service = [sc respondsToSelector:@selector(serviceWithDefaultShellEndpoint)]
        ? [sc performSelector:@selector(serviceWithDefaultShellEndpoint)] : nil;
    Class oc = NSClassFromString(@"FBSOpenApplicationOptions");
    id options = [oc respondsToSelector:@selector(optionsWithDictionary:)]
        ? [oc performSelector:@selector(optionsWithDictionary:) withObject:@{@"__ActivateSuspended": @YES}] : nil;
    if (!service || !options) { JBLog(@"挂起启动不可用"); return; }
    SEL s = NSSelectorFromString(@"openApplication:withOptions:completion:");
    if (![service respondsToSelector:s]) { JBLog(@"挂起启动选择器缺失"); return; }
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(service, s, bundleId, options, nil);
    JBLog(@"已下发挂起启动");
}

- (void)pollScene {
    self.pollTicks++;
    id scene = nil;
    if (self.sceneHandle && [self.sceneHandle respondsToSelector:@selector(sceneIfExists)])
        scene = [self.sceneHandle performSelector:@selector(sceneIfExists)];
    if (scene) {
        [self.pollTimer invalidate];
        self.pollTimer = nil;
        JBLog(@"scene 就绪（%.1f 秒）", self.pollTicks * 0.3);
        [self attachSceneView];
        return;
    }
    if (self.pollTicks > 40) {
        [self.pollTimer invalidate];
        self.pollTimer = nil;
        JBLog(@"等 scene 超时");
    }
}

- (void)attachSceneView {
    id handle = self.sceneHandle;
    if (!handle) return;
    CGSize full = self.screenSize;
    id requester = [NSObject new];
    UIView *sv = nil;
    SEL s1 = NSSelectorFromString(@"newSceneViewWithReferenceSize:contentOrientation:containerOrientation:hostRequester:");
    SEL s2 = NSSelectorFromString(@"newSceneViewWithReferenceSize:orientation:hostRequester:");
    if ([handle respondsToSelector:s1]) {
        sv = ((UIView *(*)(id, SEL, CGSize, NSInteger, NSInteger, id))objc_msgSend)(
            handle, s1, full, (NSInteger)1, (NSInteger)1, requester);
    } else if ([handle respondsToSelector:s2]) {
        sv = ((UIView *(*)(id, SEL, CGSize, NSInteger, id))objc_msgSend)(handle, s2, full, (NSInteger)1, requester);
    }
    if (!sv) { JBLog(@"这个系统不支持 newSceneView"); return; }
    SEL show = NSSelectorFromString(@"setDisplayMode:animationFactory:completion:");
    if ([sv respondsToSelector:show]) {
        ((void (*)(id, SEL, NSInteger, id, id))objc_msgSend)(sv, show, (NSInteger)4, nil, nil);
    }
    JBLog(@"sceneView 已拿到 %@", NSStringFromClass([sv class]));
    [self buildPaneWithSceneView:sv];
}

- (void)buildPaneWithSceneView:(UIView *)sv {
    [self ensurePaneWindow];
    if (!self.paneWindow) { JBLog(@"小窗层建不起来"); return; }

    self.sceneView = sv;
    sv.frame = CGRectMake(0, 0, self.screenSize.width, self.screenSize.height);
    [self.paneClip addSubview:sv];

    CGFloat w = self.screenSize.width * self.paneScale;
    CGFloat h = w * (self.screenSize.height / self.screenSize.width);
    self.paneWindow.frame = CGRectMake(24, self.screenSize.height * 0.22, w, h);
    self.paneClip.frame = self.paneWindow.bounds;
    [self layoutSceneTransform];
    self.paneWindow.hidden = NO;
    JBLog(@"小窗已显示 %.0fx%.0f", w, h);
}

- (void)ensurePaneWindow {
    if (self.paneWindow) return;
    UIWindowScene *ws = [self windowScene];
    if (!ws) return;
    JBWindow *win = [[JBWindow alloc] initWithWindowScene:ws];
    win.windowLevel = UIWindowLevelStatusBar + 20;
    win.backgroundColor = UIColor.clearColor;
    win.layer.shadowColor = UIColor.blackColor.CGColor;
    win.layer.shadowOpacity = 0.30;
    win.layer.shadowRadius = 14;
    win.layer.shadowOffset = CGSizeMake(0, 6);

    UIViewController *vc = [UIViewController new];
    UIView *host = [[UIView alloc] initWithFrame:win.bounds];
    host.backgroundColor = UIColor.clearColor;
    host.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    vc.view = host;
    win.rootViewController = vc;

    UIView *clip = [[UIView alloc] initWithFrame:host.bounds];
    clip.backgroundColor = UIColor.systemBackgroundColor;
    clip.layer.cornerRadius = 16;
    clip.layer.cornerCurve = kCACornerCurveContinuous;
    clip.clipsToBounds = YES;
    clip.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [host addSubview:clip];
    self.paneClip = clip;
    self.paneWindow = win;

    // 窗顶横线：拖动移窗、点一下弹顶栏
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(12, 0, 60, 4)];
    line.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.85];
    line.layer.cornerRadius = 2;
    line.userInteractionEnabled = YES;
    [line addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(lineDragged:)]];
    [line addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(lineTapped:)]];
    [host addSubview:line];
    self.topLine = line;

    // 右下角缩放热区（不画东西）
    UIView *corner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 56, 56)];
    corner.backgroundColor = UIColor.clearColor;
    corner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [corner addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(cornerDragged:)]];
    [host addSubview:corner];
    self.corner = corner;

    // 左上关闭按钮
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    x.frame = CGRectMake(6, 6, 30, 30);
    x.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    x.layer.cornerRadius = 15;
    [x setTitle:@"✕" forState:UIControlStateNormal];
    [x setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    x.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    [x addTarget:self action:@selector(closePane) forControlEvents:UIControlEventTouchUpInside];
    [host addSubview:x];

    win.hidden = YES;
}

- (void)layoutSceneTransform {
    if (!self.sceneView || !self.paneClip) return;
    CGRect f = self.paneWindow ? self.paneWindow.bounds : self.paneClip.bounds;
    CGFloat s = f.size.width / self.screenSize.width;
    self.sceneView.transform = CGAffineTransformMakeScale(s, s);
    self.sceneView.center = CGPointMake(f.size.width / 2, f.size.height / 2);
    if (self.topLine) {
        self.topLine.center = CGPointMake(f.size.width / 2, 12);
    }
    if (self.corner) {
        self.corner.frame = CGRectMake(f.size.width - 56, f.size.height - 56, 56, 56);
    }
}

- (void)lineDragged:(UIPanGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [g translationInView:self.paneWindow];
        [g setTranslation:CGPointZero inView:self.paneWindow];
        CGRect f = self.paneWindow.frame;
        f.origin.x += t.x;
        f.origin.y += t.y;
        self.paneWindow.frame = f;
        JBLog(@"移窗 %.0f,%.0f", f.origin.x, f.origin.y);
    }
}

- (void)lineTapped:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    JBLog(@"窗顶横线：点击");
}

- (void)cornerDragged:(UIPanGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [g translationInView:self.paneWindow];
        [g setTranslation:CGPointZero inView:self.paneWindow];
        CGRect f = self.paneWindow.frame;
        f.size.width = MAX(140, MIN(self.screenSize.width, f.size.width + t.x));
        f.size.height = f.size.width * (self.screenSize.height / self.screenSize.width);
        self.paneWindow.frame = f;
        self.paneClip.frame = CGRectMake(0, 0, f.size.width, f.size.height);
        [self layoutSceneTransform];
    } else if (g.state == UIGestureRecognizerStateEnded) {
        self.paneScale = self.paneWindow.frame.size.width / self.screenSize.width;
        CFPreferencesSetAppValue(CFSTR("PaneScale"), (__bridge CFPropertyListRef)@(self.paneScale),
                                 (__bridge CFStringRef)JBDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)JBDomain);
        JBLog(@"缩放到 %.2f", self.paneScale);
    }
}

- (void)closePane {
    JBLog(@"关闭小窗");
    [self killPane];
}

- (void)killPane {
    if (self.sceneHandle) {
        SEL s = NSSelectorFromString(@"setDisplayMode:animationFactory:completion:");
        if (self.sceneView && [self.sceneView respondsToSelector:s]) {
            ((void (*)(id, SEL, NSInteger, id, id))objc_msgSend)(self.sceneView, s, (NSInteger)0, nil, nil);
        }
        SEL inv = NSSelectorFromString(@"invalidate");
        if ([self.sceneView respondsToSelector:inv]) ((void (*)(id, SEL))objc_msgSend)(self.sceneView, inv);
    }
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    [self.sceneView removeFromSuperview];
    self.sceneView = nil;
    self.sceneHandle = nil;
    self.bundleId = nil;
    if (self.paneWindow) {
        self.paneWindow.hidden = YES;
        [self.paneWindow resignKeyWindow];
        self.paneWindow = nil;
        self.paneClip = nil;
        self.topLine = nil;
        self.corner = nil;
    }
}

@end

#pragma mark - 注入

__attribute__((constructor)) static void JiboInit(void) {
    @autoreleasepool {
        [[JBSplit shared] performSelector:@selector(boot) withObject:nil afterDelay:2.0];
        [[JBSplit shared] performSelector:@selector(refreshEdge) withObject:nil afterDelay:3.0];
    }
}

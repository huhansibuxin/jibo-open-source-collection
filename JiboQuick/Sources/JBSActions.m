#import "JBSRingView.h"
#import "JBSActions.h"
#import "JBScreenRecorder.h"
#import "JBAngel.h"

void JBSToastShow(NSString *text);
#import "JBSQuickController.h"
#include <string.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>
#include <stdlib.h>
#include <spawn.h>
#include <fcntl.h>
#include <unistd.h>
#include <signal.h>
#import "JBSQuick.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

extern char **environ;

#pragma mark - scheme 探测

/* LSApplicationWorkspace 是私有类，但它是最可靠的"有没有应用能处理这个 scheme"来源。
 * canOpenURL: 在 iOS 15+ 对未登记 scheme 恒返回 NO（LSApplicationQueriesSchemes 限制），
 * 在 SpringBoard 里虽然带 no-sandbox 不受该限制，但仍不如直接问 LaunchServices 准。 */
static BOOL JBSSchemeIsAvailableUncached(NSString *lower);

static id JBSSSharedWorkspace(void) {
    Class cls = objc_getClass("LSApplicationWorkspace");
    if (!cls) return nil;
    SEL sel = NSSelectorFromString(@"defaultWorkspace");
    if (![cls respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, sel);
}

/* scheme → 是否装了：每次展开面板都会问一遍，不缓存的话一屏 11 个动作
 * 要打十几次 LaunchServices，面板展开的那一下也被拖慢。
 * 只在本进程里缓存；新装的应用在这个进程重启前可能识别不到，
 * 表现是多留一个点了没反应的入口，不崩不影响别的。 */
static NSMutableDictionary<NSString *, NSNumber *> *gJBSSchemeCache;

BOOL JBSSchemeIsAvailable(NSString *scheme) {
    if (!scheme.length) return NO;
    NSString *lower = scheme.lowercaseString;
    NSNumber *cached = gJBSSchemeCache[lower];
    if (cached) return cached.boolValue;
    BOOL available = JBSSchemeIsAvailableUncached(lower);
    if (!gJBSSchemeCache) gJBSSchemeCache = [NSMutableDictionary dictionary];
    gJBSSchemeCache[lower] = @(available);
    return available;
}

static BOOL JBSSchemeIsAvailableUncached(NSString *lower) {
    /* 核心动作（扫码/付款/乘车）不靠探测结果决定是否显示 ——
     * 探测失败时宁可留着入口让用户点（失败弹提示），
     * 也不要因为探测不准把最常用的入口藏掉。 */
    id ws = JBSSSharedWorkspace();
    if (ws) {
        SEL sel = NSSelectorFromString(@"applicationIsInstalled:");
        if ([ws respondsToSelector:sel]) {
            BOOL (*fn)(id, SEL, NSString *) = (BOOL (*)(id, SEL, NSString *))objc_msgSend;
            @try {
                if (fn(ws, sel, lower)) return YES;
            } @catch (id e) { }
        }
        SEL canSel = NSSelectorFromString(@"canOpenApplication:");
        if ([ws respondsToSelector:canSel]) {
            NSString *probe = [lower stringByAppendingString:@"://"];
            BOOL (*fn2)(id, SEL, NSString *) = (BOOL (*)(id, SEL, NSString *))objc_msgSend;
            @try {
                if (fn2(ws, canSel, probe)) return YES;
            } @catch (id e) { }
        }
    }
    return NO;
}

#pragma mark - 打开

/* 三级回落：
 *   1) LSApplicationWorkspace -openURL:withOptions:（SpringBoard 里最直接，无 alert）
 *   2) LSApplicationWorkspace -openSensitiveURL:withOptions:（部分 scheme 需要它）
 *   3) UIApplication openURL:options:completionHandler:
 * 不要用 openApplicationWithBundleID: —— 那是按 bundle 开应用，不是走 scheme 的深链。 */
static BOOL JBSSpringBoardOpen(NSURL *url) {
    /* 最后一层兜底：SpringBoardServices 的 C 函数。极少数 IPT 限制下
     * LSApplicationWorkspace 的两个方法都返回 NO，但这条还通。 */
    typedef BOOL (*JBSSBSOpenFn)(CFURLRef, Boolean);
    static JBSSBSOpenFn fn = NULL;
    static BOOL looked = NO;
    if (!looked) {
        looked = YES;
        fn = (JBSSBSOpenFn)dlsym(RTLD_DEFAULT, "SBSOpenSensitiveURLAndUnlock");
    }
    if (fn) {
        @try {
            if (fn((__bridge CFURLRef)url, true)) return YES;
        } @catch (id e) { }
    }
    return NO;
}

#pragma mark - 收款码图片

static void JBSHideMyQRImage(void);

/* 关图只需要一个 target，给它一个常驻单例，别让 window 自己去管生命周期。 */
@interface JBSQRDismisser : NSObject
+ (instancetype)shared;
- (void)dismiss;
@end

@implementation JBSQRDismisser
+ (instancetype)shared {
    static JBSQRDismisser *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JBSQRDismisser new]; });
    return s;
}
- (void)dismiss { JBSHideMyQRImage(); }
@end

/* 收款码图片放哪：先看偏好指定的路径，再依次找插件目录里的约定文件名。
 * 用户用 Filza 丢一张图进去就能用，不需要填路径。 */
/* 收款码图可能落在好几个"同一路径、不同命名空间"的地方：
 *  - 隐根下 SpringBoard 在 jbroot 命名空间里，/var/mobile/... 会被重定向进 jbroot；
 *  - 设置页（Preferences）没有重定向，写的是真实 /var/mobile/...；
 *  - 有时又存在 /var/containers/Bundle/Application/.jbroot-XXXX/var/mobile/... 真身。
 * 所以读的时候把所有可能的目录都找一遍，谁能读到用谁。 */
static NSArray<NSString *> *JBSMyQRImageDirs(void) {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    [dirs addObject:@"/var/mobile/Library/JiboQuick"];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *root in @[@"/var/containers/Bundle/Application", @"/"]) {
        NSArray *names = [fm contentsOfDirectoryAtPath:root error:NULL];
        for (NSString *n in names) {
            if (![n hasPrefix:@".jbroot-"]) continue;
            NSString *d = [root stringByAppendingPathComponent:
                           [n stringByAppendingPathComponent:@"var/mobile/Library/JiboQuick"]];
            if (![dirs containsObject:d]) [dirs addObject:d];
        }
    }
    return dirs;
}

static NSString *JBSMyQRImagePath(void) {
    NSString *custom = JBSQuickPrefString(@"MyQRImagePath", @"");
    if (custom.length && [[NSFileManager defaultManager] fileExistsAtPath:custom]) return custom;
    for (NSString *dir in JBSMyQRImageDirs()) {
        for (NSString *n in @[@"myqr.png", @"myqr.jpg", @"myqr.jpeg", @"收款码.png", @"收款码.jpg"]) {
            NSString *p = [dir stringByAppendingPathComponent:n];
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
        }
    }
    JBSQuickLog(@"收款码：所有候选目录都没有码图 → %@", JBSMyQRImageDirs());
    return nil;
}

static UIWindow *gJBSQRLocalWindow = nil;

/* 全屏亮出本地收款码。点任意位置关。
 * 必须是独立 window 且层级高于短柄（短柄在 100）：挂在 rootViewController 上
 * 会被短柄那个全屏窗口吃掉点击 —— 更新弹窗踩过这个坑。 */
static BOOL JBSShowMyQRImage(void) {
    NSString *path = JBSMyQRImagePath();
    if (!path.length) { JBSQuickLog(@"收款码：没有本地码图，改走微信"); return NO; }
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img) { JBSQuickLog(@"收款码：图读不出来 %@", path); return NO; }

    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (((UIWindowScene *)s).activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)s;
            break;
        }
    }
    if (!scene) { JBSQuickLog(@"收款码：没有前台 scene"); return NO; }

    if (gJBSQRLocalWindow) { gJBSQRLocalWindow.hidden = YES; gJBSQRLocalWindow = nil; }
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = 1000.0;
    w.backgroundColor = [UIColor colorWithWhite:0 alpha:0.92];

    UIImageView *iv = [[UIImageView alloc] initWithImage:img];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.layer.cornerRadius = 14;
    iv.clipsToBounds = YES;
    iv.backgroundColor = UIColor.whiteColor;
    [w addSubview:iv];

    UILabel *tip = [[UILabel alloc] init];
    tip.text = @"收款码 · 点任意处关闭";
    tip.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    tip.textColor = [UIColor colorWithWhite:1 alpha:0.75];
    tip.textAlignment = NSTextAlignmentCenter;
    tip.translatesAutoresizingMaskIntoConstraints = NO;
    [w addSubview:tip];

    [NSLayoutConstraint activateConstraints:@[
        [iv.centerXAnchor constraintEqualToAnchor:w.centerXAnchor],
        [iv.centerYAnchor constraintEqualToAnchor:w.centerYAnchor constant:-20],
        [iv.widthAnchor constraintEqualToAnchor:w.widthAnchor multiplier:0.74],
        [iv.heightAnchor constraintEqualToAnchor:iv.widthAnchor],
        [tip.centerXAnchor constraintEqualToAnchor:w.centerXAnchor],
        [tip.topAnchor constraintEqualToAnchor:iv.bottomAnchor constant:16],
    ]];

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:[JBSQRDismisser shared]
                                                action:@selector(dismiss)];
    [w addGestureRecognizer:tap];

    w.hidden = NO;
    gJBSQRLocalWindow = w;
    JBSQuickLog(@"收款码：亮出本地图 %@", path.lastPathComponent);
    return YES;
}

static void JBSHideMyQRImage(void) {
    if (!gJBSQRLocalWindow) return;
    gJBSQRLocalWindow.hidden = YES;
    gJBSQRLocalWindow = nil;
    JBSQuickLog(@"收款码：已关闭");
}

/* 只发一次跳转请求。
 * 关键教训（1.0.2 真机）：返回值不可信 —— openURL:withOptions: 对 weixin:// 常返 NO
 * 但其实已经拉起微信了，于是我们接着调 openSensitiveURL 又拉一次、SBS 函数再拉一次，
 * 用户看到的就是"扫一扫要打开三次"。所以这里只调一个最可靠的入口，
 * 成败都不再换第二个方法。 */
/* 哪个 App 认这个 scheme —— 只为落地校验日志服务，认不出就返回 nil。 */
static void JBSOpenSchemes(NSArray<NSString *> *schemes, NSString *ident);

static NSString *JBSBundleIdForScheme(NSString *scheme) {
    if ([scheme hasPrefix:@"weixin://"] || [scheme hasPrefix:@"wxwork://"]) return @"com.tencent.xin";
    if ([scheme hasPrefix:@"alipay"]) return @"com.eg.android.AlipayGphone";
    return nil;
}

static BOOL JBSOpenURLString(NSString *urlString) {
    if (!urlString.length) return NO;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { JBSQuickLog(@"动作：URL 非法 %@", urlString); return NO; }

    id ws = JBSSSharedWorkspace();
    SEL sel = NSSelectorFromString(@"openSensitiveURL:withOptions:");
    if (ws && [ws respondsToSelector:sel]) {
        BOOL (*fn)(id, SEL, NSURL *, id) = (BOOL (*)(id, SEL, NSURL *, id))objc_msgSend;
        @try {
            BOOL ok = fn(ws, sel, url, @{});
            JBSQuickLog(@"动作：openSensitiveURL %@ -> %d", urlString, ok);
            if (ok) return YES;
        } @catch (id e) {
            JBSQuickLog(@"动作：openSensitiveURL 抛异常 %@ %@", urlString, e);
        }
    }

    if (JBSSpringBoardOpen(url)) {
        JBSQuickLog(@"动作：SBSOpenSensitiveURLAndUnlock 打开 %@", urlString);
        return YES;
    }
    JBSQuickLog(@"动作：没打开 %@", urlString);
    return NO;
}



/* 失败时说一句人话，而不是继续静默。 */
static void JBSAlert(NSString *title, NSString *text) {
    JBSQuickLog(@"提示：%@ %@", title, text);
    @try {
        UIWindow *k = UIApplication.sharedApplication.keyWindow;
        UIViewController *vc = k.rootViewController;
        if (!vc) return;
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                                  message:text
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"知道了"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
    } @catch (NSException *e) {}
}


/* 注销：点一下就这么走，不再弹确认。
 *
 * 这里的"注销"是软注销——不杀 SpringBoard 进程，也不关任何 App：
 * 先铺一层全屏黑幕 + 转圈（跟系统注销同一个观感），同时把插件从头
 * 重新载入（偏好重读、短柄拆了重建、剪贴板监控重开），约 1 秒后黑幕淡出。
 * 所以用户的感受是"黑一下、回来、新配置生效"，而 pid 一直没变。
 *
 * 之所以不 kill(getpid())/_relaunchSpringBoardNow：那是真的重启
 * SpringBoard，App 和日志全断，代价太大，也不是作者要的效果。 */
static UIWindow *gJBSReloadMask = nil;

/* 拿当前前台活跃的 scene 来铺黑幕；拿不到就退化成只重载。 */
static UIWindowScene *JBSActiveWindowScene(void) {
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        if (sc.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)sc;
        }
    }
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.windowScene) return w.windowScene;
    }
    return nil;
}

static void JBSTeardownReloadMask(void) {
    UIWindow *m = gJBSReloadMask;
    if (!m) return;
    gJBSReloadMask = nil;
    [UIView animateWithDuration:0.22 animations:^{
        m.alpha = 0.0;
    } completion:^(BOOL f) {
        m.hidden = YES;
        m.rootViewController = nil;
    }];
}

/* 黑幕 + 转圈：让"注销"这件事看得见，也盖住短柄重建/进程重启的那一帧。
 * 软注销、killall、ldrestart 三种方式共用这一层。 */
static void JBSSetupReloadMask(void) {
    if (!gJBSReloadMask) {
        UIWindowScene *scene = JBSActiveWindowScene();
        if (scene) {
            UIWindow *m = [[UIWindow alloc] initWithWindowScene:scene];
            m.windowLevel = UIWindowLevelAlert + 100.0;
            m.frame = scene.coordinateSpace.bounds;
            m.backgroundColor = UIColor.blackColor;
            UIViewController *vc = [UIViewController new];
            vc.view.backgroundColor = UIColor.blackColor;
            UIActivityIndicatorView *sp =
                [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:
                 UIActivityIndicatorViewStyleLarge];
            sp.color = UIColor.whiteColor;
            sp.center = CGPointMake(vc.view.bounds.size.width * 0.5,
                                    vc.view.bounds.size.height * 0.5);
            sp.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                  UIViewAutoresizingFlexibleRightMargin |
                                  UIViewAutoresizingFlexibleTopMargin |
                                  UIViewAutoresizingFlexibleBottomMargin;
            [vc.view addSubview:sp];
            [sp startAnimating];
            m.rootViewController = vc;
            m.hidden = NO;
            m.alpha = 0.0;
            [UIView animateWithDuration:0.15 animations:^{ m.alpha = 1.0; }];
            gJBSReloadMask = m;
            JBSQuickLog(@"注销：黑幕已铺上");
        } else {
            JBSQuickLog(@"注销：没拿到 windowScene，跳过黑幕");
        }
    }
}

static void JBSSoftReloadNow(void) {
    JBSQuickLog(@"注销：开始（软注销，进程不退出）");
    [[JBSQuickController shared] dismissRing];

    /* 1) 黑幕 + 转圈。 */
    JBSSetupReloadMask();

    /* 2) 黑幕挡住的那半秒里重载插件本体。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[JBSQuickController shared] softReload];
    });

    /* 3) 再放一个人能感知的停顿，然后淡出，回到正常桌面。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.95 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        JBSTeardownReloadMask();
        JBSHapticNotify(YES);
        JBSQuickLog(@"注销：完成，黑幕已淡出");
    });
}

#pragma mark - 注销方式

/* 隐根设备上工具在 jbroot 里，普通越狱就在根上。
 * libroothide 导出 jbroot()，用它把系统路径翻进 jbroot；翻不到就用原路径。 */
static NSString *JBSJailbreakPath(NSString *p) {
    typedef const char *(*JBRootFn)(const char *);
    JBRootFn fn = (JBRootFn)dlsym(RTLD_DEFAULT, "jbroot");
    if (!fn) return p;
    const char *r = NULL;
    @try { r = fn(p.UTF8String); } @catch (id e) { r = NULL; }
    if (!r) return p;
    NSString *s = [NSString stringWithUTF8String:r];
    return s.length ? s : p;
}

static BOOL JBSSpawnTool(NSString *path, NSString *arg1) {
    if (!path.length || access(path.UTF8String, X_OK) != 0) return NO;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
    const char *argv[3] = { path.UTF8String, NULL, NULL };
    if (arg1.length) argv[1] = arg1.UTF8String;
    pid_t pid = 0;
    int rc = posix_spawn(&pid, path.UTF8String, &fa, NULL, (char *const *)argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    if (rc != 0) {
        JBSQuickLog(@"注销：起 %@ 失败 rc=%d", path, rc);
        return NO;
    }
    JBSQuickLog(@"注销：已起 %@ %@ pid=%d", path, arg1 ?: @"", (int)pid);
    return YES;
}

/* 搬 CCRespring 的做法：posix_spawn 一个 killall SpringBoard 出去，
 * SpringBoard 由 launchd 拉起，几秒后回到桌面（真注销，App 全断）。 */
static void JBSKillSpringBoardNow(void) {
    NSString *p = JBSJailbreakPath(@"/usr/bin/killall");
    if (JBSSpawnTool(p, @"SpringBoard")) return;
    if (![p isEqualToString:@"/usr/bin/killall"] &&
        JBSSpawnTool(@"/usr/bin/killall", @"SpringBoard")) return;
    if (JBSSpawnTool(@"/bin/killall", @"SpringBoard")) return;
    /* killall 全都起不来：先退插件级软重载，至少"按了注销有反应"；
     * 黑幕已经在 JBSSetupReloadMask 里铺上了，软重载会自己淡出。 */
    JBSQuickLog(@"注销：killall 起不来，回退软重载");
    JBSSoftReloadNow();
}

static void JBSLdRestartNow(void) {
    NSString *p = JBSJailbreakPath(@"/usr/bin/ldrestart");
    if (JBSSpawnTool(p, nil)) return;
    if (![p isEqualToString:@"/usr/bin/ldrestart"] && JBSSpawnTool(@"/usr/bin/ldrestart", nil)) return;
    JBSQuickLog(@"注销：没有 ldrestart，退回 killall SpringBoard");
    JBSKillSpringBoardNow();
}

/* 注销总入口。RespringMode：0 彻底注销（killall SpringBoard，默认）
 * 1 ldrestart（用户空间整体重启，最彻底也最慢）
 * 「软重载」已经从选项里去掉，只留作 killall 起不来时的兜底，
 * 保证按了注销不会什么都不发生。 */
void JBSRespringNow(void) {
    NSInteger mode = JBSQuickPrefInt(@"RespringMode", 0);
    JBSQuickLog(@"注销：开始（方式=%ld）", (long)mode);
    [[JBSQuickController shared] dismissRing];
    JBSSetupReloadMask();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (mode == 1) JBSLdRestartNow();
        else JBSKillSpringBoardNow();
    });
}

/* 手电开关状态：以前是 handler 里的局部 static，面板拿不到，
 * 没法在图标上标"已开"。提到文件级，供 JBSActionIsOn 查询。 */
static BOOL gJBSTorchOn = NO;

BOOL JBSRunQuickAction(JBSQuickAction *action) {
    if (!action) return NO;
    if (action.handler) {
        if (!NSThread.isMainThread) {
            dispatch_async(dispatch_get_main_queue(), action.handler);
        } else {
            action.handler();
        }
        return YES;
    }
    JBSQuickLog(@"动作：执行 %@（%@）", action.identifier, action.title);
    JBSOpenSchemes(action.urlSchemes, action.identifier);
    return YES;
}

/* 按顺序试一组 scheme。跳转放到后台队列：
 * openURL 是同步 XPC，微信/支付宝冷启动时会把主线程按住几百毫秒，
 * 环的收起动画正卡在这一帧 —— 用户感受就是"点了半天没反应"。
 * 后台线程发跳转，主线程动画一路顺滑，应用该多久起来就多久起来。 */
static void JBSOpenSchemes(NSArray<NSString *> *schemes, NSString *ident) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (NSString *scheme in schemes) {
            if (JBSOpenURLString(scheme)) {
                JBSQuickLog(@"动作：成功 %@", scheme);
                /* openSensitiveURL 常返 YES 但只把 App 拉到首页（微信 8.0.8x
                 * 的 dl 系列地址就这样）。1.2 秒回头看一眼前台是谁，把"受理"和
                 * "真到位"分开写进日志 —— 用户贴日志就能知道哪条链有效。 */
                NSString *want = JBSBundleIdForScheme(scheme);
                if (want.length) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                                 (int64_t)(1.2 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        NSString *front = JBSFrontBundleId();
                        if ([front isEqualToString:want]) {
                            JBSQuickLog(@"动作：%@ 已到前台", scheme);
                        } else {
                            JBSQuickLog(@"动作：%@ 只受理未到位（前台=%@）",
                                        scheme, front ?: @"无");
                        }
                    });
                }
                return;
            }
        }
        JBSQuickLog(@"动作：失败 %@ —— 没有应用接受这些 scheme", ident);
    });
}

#pragma mark - 截屏

/* 截屏：iOS 15 是 SBScreenShotter，iOS 16 起换成了 ScreenshotService 的
 * SSScreenCapturer（-takeScreenshot 内部走 _UIRenderDisplay）。
 * 只猜 SBScreenShotter 在 16/17 上必然什么都不会发生 —— 这正是"截屏无效"的原因。 */
static NSMutableString *JBSDumpMethods(Class cls) {
    NSMutableString *out = [NSMutableString string];
    unsigned int n = 0;
    Method *ms = class_copyMethodList(object_getClass(cls), &n);
    [out appendString:@"类方法 "];
    for (unsigned int i = 0; i < n; i++) [out appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
    if (ms) free(ms);
    [out appendString:@"| 实例方法 "];
    n = 0;
    ms = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n; i++) [out appendFormat:@"%s ", sel_getName(method_getName(ms[i]))];
    if (ms) free(ms);
    return out;
}

static id JBSSingleton(Class cls) {
    if (!cls) return nil;
    for (NSString *name in @[@"sharedInstance", @"mainScreenCapturer", @"sharedScreenCapturer",
                             @"sharedScreenShotter", @"defaultScreenShotter"]) {
        SEL s = NSSelectorFromString(name);
        if ([cls respondsToSelector:s]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(cls, s);
            if (v) {
                JBSQuickLog(@"截屏：%s 单例来自 +%@", class_getName(cls), name);
                return v;
            }
        }
    }
    SEL n = NSSelectorFromString(@"new");
    if ([cls respondsToSelector:n]) {
        id v = ((id (*)(id, SEL))objc_msgSend)(cls, n);
        JBSQuickLog(@"截屏：%s 单例为空，改用 +new", class_getName(cls));
        return v;
    }
    return nil;
}

static BOOL JBSTryCapture(Class cls) {
    id target = JBSSingleton(cls);
    if (!target) {
        JBSQuickLog(@"截屏：%s 拿不到实例", class_getName(cls));
        return NO;
    }
    for (NSString *name in @[@"takeScreenshot", @"_takeScreenshot", @"saveScreenshot",
                             @"takeScreenshotAndSave", @"captureScreenshot"]) {
        SEL s = NSSelectorFromString(name);
        if (![target respondsToSelector:s]) continue;
        @try {
            ((void (*)(id, SEL))objc_msgSend)(target, s);
            JBSQuickLog(@"截屏：%s 调用 -%@ 完成", class_getName(cls), name);
            return YES;
        } @catch (id e) {
            JBSQuickLog(@"截屏：%s -%@ 抛异常 %@", class_getName(cls), name, e);
        }
    }
    JBSQuickLog(@"截屏：%s 没有可用方法 —— %@", class_getName(cls), JBSDumpMethods(cls));
    return NO;
}

static void JBSTakeScreenshot(void) {
    /* iOS 16/17 是 ScreenshotService 的 SSScreenCapturer，iOS 15 才有 SBScreenShotter。
     * 两个都试；类不存在时由 if (cls) 兜住，JBSTryCapture 内部用 respondsToSelector 探方法。 */
    {
        Class cls = objc_getClass("SSScreenCapturer");
        /* 内部按 respondsToSelector 逐个候选方法探测，不硬发 selector */
        if (cls) { if (JBSTryCapture(cls)) return; }
    }
    {
        Class cls = objc_getClass("SBScreenShotter");
        /* 同上：只有 respondsToSelector 命中的方法才会被调用 */
        if (cls) { if (JBSTryCapture(cls)) return; }
    }
    /* 兜底：ScreenshotService 有的版本要显式 dlopen 才把类注册进来 */
    void *h = dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
                     RTLD_NOW);
    JBSQuickLog(@"截屏：dlopen ScreenshotService=%p", h);
    if (h) {
        Class cls = objc_getClass("SSScreenCapturer");
        /* 依然先 respondsToSelector 再调用 */
        if (cls) { if (JBSTryCapture(cls)) return; }
    }
    JBSQuickLog(@"截屏：全部失败");
}

#pragma mark - 静音

/* 静音（响铃/静音）：真机日志证明 SBSilentMode、SBRingerControl 在 iOS 16.5 上都不存在。
 * 能软改的只剩铃声通道音量：AVSystemController 把 Ringtone 压到 0 就是静音，
 * 恢复时用"切静音前记住的那一档"。状态一律自己记，不靠回读取反
 * （手电那套已经证明这些控制器的回读不可信）。 */

static id JBSSystemController(void) {
    static id cached = nil;
    static BOOL looked = NO;
    if (looked) return cached;
    looked = YES;
    Class cls = objc_getClass("AVSystemController");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/AVFCore.framework/AVFCore", RTLD_LAZY);
        cls = objc_getClass("AVSystemController");
    }
    if (!cls) { JBSQuickLog(@"静音：没有 AVSystemController"); return nil; }
    SEL s = NSSelectorFromString(@"sharedAVSystemController");
    if (![cls respondsToSelector:s]) { JBSQuickLog(@"静音：AVSystemController 没有单例"); return nil; }
    cached = ((id (*)(id, SEL))objc_msgSend)((id)cls, s);
    JBSQuickLog(@"静音：AVSystemController 单例=%p", cached);
    return cached;
}

/* 读铃声通道音量；读不到返回 NO。 */
static BOOL JBSSystemRingVolume(float *out) {
    id c = JBSSystemController();
    if (!c || !out) return NO;
    SEL s = NSSelectorFromString(@"getVolume:forCategory:");
    if ([c respondsToSelector:s]) {
        float v = -1;
        @try {
            BOOL ok = ((BOOL (*)(id, SEL, float *, id))objc_msgSend)(c, s, &v, @"Ringtone");
            if (ok && v >= 0) { *out = v; JBSQuickLog(@"静音：读到铃声音量 %.2f", v); return YES; }
        } @catch (id e) { JBSQuickLog(@"静音：getVolume 抛异常 %@", e); }
    }
    /* 有些版本是 volumeForCategory:error: */
    s = NSSelectorFromString(@"volumeForCategory:error:");
    if ([c respondsToSelector:s]) {
        @try {
            float v = ((float (*)(id, SEL, id, void *))objc_msgSend)(c, s, @"Ringtone", NULL);
            *out = v;
            JBSQuickLog(@"静音：volumeForCategory 读到 %.2f", v);
            return YES;
        } @catch (id e) { JBSQuickLog(@"静音：volumeForCategory 抛异常 %@", e); }
    }
    JBSQuickLog(@"静音：读不到铃声音量");
    return NO;
}

/* 写铃声通道音量。 */
static BOOL JBSSystemSetRingVolume(float want) {
    id c = JBSSystemController();
    if (!c) return NO;
    SEL s = NSSelectorFromString(@"setVolumeTo:forCategory:");
    if (![c respondsToSelector:s]) { JBSQuickLog(@"静音：没有 setVolumeTo:forCategory:"); return NO; }
    @try {
        BOOL ok = ((BOOL (*)(id, SEL, float, id))objc_msgSend)(c, s, want, @"Ringtone");
        JBSQuickLog(@"静音：setVolumeTo %.2f -> %d", want, ok);
        return ok;
    } @catch (id e) {
        JBSQuickLog(@"静音：setVolumeTo 抛异常 %@", e);
        return NO;
    }
}

/* 切换前的铃声音量，恢复时用；0 表示还没记过。 */
static float gJBSRingVolumeBackup = 0.0f;

static BOOL JBSSilentReadState(void) {
    float v = 0;
    if (!JBSSystemRingVolume(&v)) { JBSQuickLog(@"静音：读不到系统状态，按未静音处理"); return NO; }
    BOOL muted = v <= 0.01f;
    if (!muted && gJBSRingVolumeBackup <= 0.01f) gJBSRingVolumeBackup = v;
    JBSQuickLog(@"静音：当前%s", muted ? "静音" : "响铃");
    return muted;
}

static BOOL JBSSilentWriteState(BOOL want) {
    if (want) {
        float v = 0;
        if (gJBSRingVolumeBackup <= 0.01f && JBSSystemRingVolume(&v) && v > 0.01f) {
            gJBSRingVolumeBackup = v;
        }
        if (JBSSystemSetRingVolume(0.0f)) {
            JBSQuickLog(@"静音：已切到静音（记住原音量 %.2f）", gJBSRingVolumeBackup);
            return YES;
        }
        return NO;
    }
    float target = gJBSRingVolumeBackup > 0.01f ? gJBSRingVolumeBackup : 0.5f;
    if (JBSSystemSetRingVolume(target)) {
        JBSQuickLog(@"静音：已恢复响铃（音量 %.2f）", target);
        return YES;
    }
    return NO;
}

#pragma mark - 录屏

/* 录屏：iOS 15/16 的录屏按钮在 SpringBoard 里，服务类名各版本不同，
 * 而且不在 SpringBoard.framework 主二进制里，得先 dlopen 几个私有框架
 * （1.3.8 就是没 dlopen、也没扫类名，直接落到 ReplayKit，第二次点
 *  把 SpringBoard 带崩了 —— 所以这里一律不碰 ReplayKit）。
 * 探测不到任何服务时，把系统里名字带 Record 的类写进日志，下一版按真名接。 */
static BOOL gJBSRecordingOn = NO;
static BOOL gJBSRecordingKnown = NO;
static BOOL gJBSRecordingScanned = NO;

static void JBSOpenRecordingFrameworks(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (NSString *p in @[@"/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices",
                              @"/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices",
                              @"/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI",
                              @"/System/Library/PrivateFrameworks/ControlCenterUIKit.framework/ControlCenterUIKit"]) {
            void *h = dlopen(p.UTF8String, RTLD_LAZY);
            JBSQuickLog(@"录屏：dlopen %@ = %p", p.lastPathComponent, h);
        }
    });
}

/* 拿一个能开/停录制的对象：优先带单例的类，其次类本身（有的类全是类方法）。 */
/* 1.3.9 真机日志的关键线索：iOS 16.5 的录屏气泡是 RecorderBubble 这个 Swift 模块
 * （RecorderBubble.RBManager / SpringBoardHook / RPDaemonProxyHook），
 * 老的 SBScreenRecordingService 那一批类根本不存在。
 * 这里把 RecorderBubble.framework 拉进来、把三个类的方法名写进日志，
 * 同时把 RBManager 当首选服务。 */
static BOOL gJBSProbedBubble = NO;

static void JBSProbeRecorderBubble(void) {
    if (gJBSProbedBubble) return;
    gJBSProbedBubble = YES;
    void *h = dlopen("/System/Library/PrivateFrameworks/RecorderBubble.framework/RecorderBubble",
                     RTLD_LAZY);
    JBSQuickLog(@"录屏探测：dlopen RecorderBubble = %p", h);
    for (NSString *n in @[@"RecorderBubble.RBManager", @"RecorderBubble.SpringBoardHook",
                          @"RecorderBubble.RPDaemonProxyHook"]) {
        Class c = objc_getClass(n.UTF8String);
        if (!c) { JBSQuickLog(@"录屏探测：没有 %@", n); continue; }
        NSMutableString *m = JBSDumpMethods(c);
        if (m.length > 900) m = [NSMutableString stringWithString:[m substringToIndex:900]];
        JBSQuickLog(@"录屏探测：%@ => %@", n, m);
    }
}

static id JBSScreenRecordingService(void) {
    static id cached = nil;
    static BOOL looked = NO;
    if (looked) return cached;
    looked = YES;
    JBSOpenRecordingFrameworks();
    JBSProbeRecorderBubble();
    NSArray<NSString *> *names = @[@"RecorderBubble.RBManager",
                                   @"SBScreenRecordingService", @"SBRecordingManager",
                                   @"SBScreenRecordingManager", @"SBVideoRecordingManager",
                                   @"SBScreenRecorder"];
    for (NSString *name in names) {
        Class c = objc_getClass(name.UTF8String);
        if (!c) continue;
        for (NSString *sel in @[@"sharedInstance", @"sharedInstanceIfExists", @"defaultManager",
                                @"shared", @"manager", @"sharedManager"]) {
            SEL s = NSSelectorFromString(sel);
            if (![c respondsToSelector:s]) continue;
            id v = ((id (*)(id, SEL))objc_msgSend)((id)c, s);
            if (v) { JBSQuickLog(@"录屏：单例来自 %@ +%@", name, sel); cached = v; return cached; }
        }
        JBSQuickLog(@"录屏：%@ 存在但没有单例，按类方法试", name);
        cached = (id)c;
        return cached;
    }
    return nil;
}

/* 一次性把系统里名字带 Record 的类记进日志，用于按真名补实现。 */
static void JBSLogRecordingClassCandidates(void) {
    if (gJBSRecordingScanned) return;
    gJBSRecordingScanned = YES;
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return;
    count = objc_getClassList(classes, count);
    NSMutableString *hits = [NSMutableString string];
    NSInteger n = 0;
    for (int i = 0; i < count && n < 30; i++) {
        const char *nm = class_getName(classes[i]);
        if (!nm) continue;
        NSString *s = [NSString stringWithUTF8String:nm];
        if (!s.length) continue;
        if ([s rangeOfString:@"Record"].location == NSNotFound) continue;
        [hits appendFormat:@"%@ ", s];
        n++;
    }
    free(classes);
    JBSQuickLog(@"录屏：系统里带 Record 的类（%ld 个）：%@", (long)n, hits);
}

static BOOL JBSRecordingReadState(void) {
    id svc = JBSScreenRecordingService();
    if (svc) {
        for (NSString *name in @[@"isRecording", @"recording", @"isScreenRecording"]) {
            SEL s = NSSelectorFromString(name);
            if (![svc respondsToSelector:s]) continue;
            @try {
                BOOL v = ((BOOL (*)(id, SEL))objc_msgSend)(svc, s);
                JBSQuickLog(@"录屏：读状态 %@ = %d", name, v);
                return v;
            } @catch (id e) { }
        }
    }
    return gJBSRecordingOn;
}

/* 自适应兜底：按方法名的字面意思找一个无参的 start/stop 打过去。
 * Swift 类（RecorderBubble.RBManager）的方法名各版本不同，硬编码容易全落空；
 * 只挑无参方法，参数传错的崩溃风险就没了。 */
static BOOL JBSCallNamedRecordingMethod(id target, BOOL wantStart) {
    Class c = object_getClass(target);
    if (!c) return NO;
    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    BOOL ok = NO;
    for (unsigned int i = 0; i < n && !ok; i++) {
        const char *nm = sel_getName(method_getName(ms[i]));
        if (!nm) continue;
        NSString *sel = [NSString stringWithUTF8String:nm];
        if (!sel.length || [sel containsString:@":"]) continue;
        NSString *low = sel.lowercaseString;
        BOOL isStart = [low containsString:@"start"] || [low containsString:@"begin"];
        BOOL isStop = [low containsString:@"stop"] || [low containsString:@"end"];
        if (wantStart ? !isStart : !isStop) continue;
        @try {
            ((void (*)(id, SEL))objc_msgSend)(target, method_getName(ms[i]));
            JBSQuickLog(@"录屏：自适应调用 -%@", sel);
            ok = YES;
        } @catch (id e) {
            JBSQuickLog(@"录屏：自适应 -%@ 抛异常", sel);
        }
    }
    if (ms) free(ms);
    return ok;
}

/* 真机日志（1.3.10）把底牌翻开了：
 *   RecorderBubble.RBManager            —— 纯 Swift 类，ObjC 方法表是空的，调不动
 *   RecorderBubble.RPDaemonProxyHook    —— 真正的录制入口：
 *       -startSystemRecordingWithContextID:windowSize:microphoneEnabled:cameraEnabled:withHandler:
 *       -stopSystemRecordingWithHandler:
 *   RecorderBubble.SpringBoardHook       —— -initWithTarget: / -applicationDidFinishLaunching:
 * 这个 hook 实例是 SpringBoard 启动时自己 new 出来的，没有单例可拿，
 * 于是把它 -initWithTarget: 换掉，谁被创建就把谁记下来。 */
static id gJBSDaemonProxyHook = nil;
static id (*gJBSOrigHookInit)(id, SEL, id) = NULL;

static id JBSHookInitWithTarget(id self, SEL _cmd, id target) {
    id r = gJBSOrigHookInit ? gJBSOrigHookInit(self, _cmd, target) : nil;
    if (r) {
        gJBSDaemonProxyHook = r;
        JBSQuickLog(@"录屏：捕获 RPDaemonProxyHook 实例 %p", r);
    }
    return r;
}

static BOOL gJBSHookCaptureInstalled = NO;

/* 装一次就够；RecorderBubble 还没被 dyld 加载时先不装，等镜像进来再装。
 * 关键：必须赶在 SpringBoard new 出 hook 实例之前换掉 IMP，
 * 否则实例早就建好了，永远抓不到（1.3.11 就是装晚了）。 */
static void JBSCaptureTrySwizzle(void) {
    if (gJBSHookCaptureInstalled) return;
    Class c = objc_getClass("RecorderBubble.RPDaemonProxyHook");
    if (!c) return;
    SEL sel = NSSelectorFromString(@"initWithTarget:");
    Method m = class_getInstanceMethod(c, sel);
    if (!m) { JBSQuickLog(@"录屏：RPDaemonProxyHook 没有 -initWithTarget:"); return; }
    gJBSOrigHookInit = (id (*)(id, SEL, id))method_getImplementation(m);
    method_setImplementation(m, (IMP)JBSHookInitWithTarget);
    gJBSHookCaptureInstalled = YES;
    JBSQuickLog(@"录屏：已接管 RPDaemonProxyHook -initWithTarget:（等待实例创建）");
}

static void JBSImageLoaded(const struct mach_header *mh, intptr_t vmaddr) {
    JBSCaptureTrySwizzle();
}

void JBSInstallRecordingHookCapture(void) {
    static BOOL registered = NO;
    if (!registered) {
        registered = YES;
        /* 每个镜像加载时回调一次：RecorderBubble 一出现就立刻换 IMP。 */
        _dyld_register_func_for_add_image(JBSImageLoaded);
    }
    JBSCaptureTrySwizzle();
}

/* 按方法真实类型编码填参数再 invoke —— 参数个数/类型不对会崩，
 * 所以不用 objc_msgSend 硬拼，交给 NSInvocation 按签名走。 */
static BOOL JBSInvokeDaemonRecording(id hook, BOOL want) {
    if (!hook) return NO;
    SEL sel = NSSelectorFromString(want
        ? @"startSystemRecordingWithContextID:windowSize:microphoneEnabled:cameraEnabled:withHandler:"
        : @"stopSystemRecordingWithHandler:");
    if (![hook respondsToSelector:sel]) return NO;
    Method m = class_getInstanceMethod(object_getClass(hook), sel);
    if (m) JBSQuickLog(@"录屏：%@ encoding=%s", want ? @"start" : @"stop",
                       method_getTypeEncoding(m) ?: "?");
    NSMethodSignature *sig = [hook methodSignatureForSelector:sel];
    if (!sig) return NO;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    inv.target = hook;
    inv.selector = sel;
    NSUInteger total = sig.numberOfArguments;
    for (NSUInteger i = 2; i < total; i++) {
        const char *t = [sig getArgumentTypeAtIndex:i];
        if (!t) return NO;
        if (t[0] == '@' || t[0] == '^') {
            id v = nil;
            [inv setArgument:&v atIndex:i];
        } else if (t[0] == 'I') {
            uint32_t v = 0;
            [inv setArgument:&v atIndex:i];
        } else if (t[0] == 'Q' || t[0] == 'L') {
            uint64_t v = 0;
            [inv setArgument:&v atIndex:i];
        } else if (t[0] == 'i') {
            int32_t v = 0;
            [inv setArgument:&v atIndex:i];
        } else if (t[0] == 'B' || t[0] == 'c') {
            BOOL v = NO;
            [inv setArgument:&v atIndex:i];
        } else if (t[0] == 'd') {
            double v = 0;
            [inv setArgument:&v atIndex:i];
        } else if (t[0] == '{') {
            if (strstr(t, "CGSize")) {
                CGSize v = UIScreen.mainScreen.bounds.size;
                [inv setArgument:&v atIndex:i];
            } else if (strstr(t, "CGRect")) {
                CGRect v = UIScreen.mainScreen.bounds;
                [inv setArgument:&v atIndex:i];
            } else {
                JBSQuickLog(@"录屏：不认识的参数类型 %s", t);
                return NO;
            }
        } else {
            JBSQuickLog(@"录屏：不认识的参数类型 %s", t);
            return NO;
        }
    }
    @try {
        [inv invoke];
    } @catch (id e) {
        JBSQuickLog(@"录屏：invoke 抛异常 %@", e);
        return NO;
    }
    JBSQuickLog(@"录屏：已下发 %@", want ? @"开始" : @"停止");
    return YES;
}

static BOOL JBSRecordingToggle(void) {
    /* —— 首选：真·系统录屏（控制中心那个按钮走的同一条路）——
     * RPScreenRecorder + setSystemRecording:YES
     *                 + startSystemRecordingWithMicrophoneEnabled:handler:
     *                 + stopSystemRecording:（无参 block）
     * 1.3.8 那次"第二次点就重启 SpringBoard"，根因是走了公开的
     * startRecordingWithHandler:：它内部会 present 录屏预览控制器，
     * 而 SpringBoard 里 presentViewController: 是不显示的（还会带崩进程）。
     * 系统录屏这条路径不弹预览，视频由 replayd 直接落相册。
     * 红条交给 ReplayKitAngel（我们不连也照样录，只是没有系统红条）。 */
    /* ReplayKit 在 SpringBoard 进程里默认不加载：objc_getClass("RPScreenRecorder")
     * 直接是 nil，于是每次都跳过系统录屏、掉进兜底，日志里就是
     * "录屏：没找到屏幕录制服务"（群友这次反馈的就是这条）。
     * 控制中心的录屏按钮能work，是因为它那侧早就把框架拉起来了。这里显式 dlopen。 */
    static void *sReplayKitHandle = NULL;
    if (!sReplayKitHandle) {
        sReplayKitHandle = dlopen("/System/Library/PrivateFrameworks/ReplayKit.framework/ReplayKit",
                                  RTLD_LAZY);
        JBSQuickLog(@"录屏：dlopen ReplayKit=%p（%@）", sReplayKitHandle,
                    sReplayKitHandle ? @"成功" : @"失败");
    }
    Class cls = objc_getClass("RPScreenRecorder");
    JBSQuickLog(@"录屏：RPScreenRecorder 类=%p", cls);
    if (cls) {
        JBScreenRecorder *rec = [JBScreenRecorder shared];
        BOOL on = NO;
        @try { on = rec.isRecording; } @catch (id e) { on = NO; }
        if (!on && gJBSRecordingOn && gJBSRecordingKnown) on = YES;

        if (on) {
            JBSQuickLog(@"录屏：停止（系统录屏）");
            gJBSRecordingOn = NO;
            gJBSRecordingKnown = YES;
            [rec stopSystemRecordingWithHandler:^(NSURL *url, NSError *err) {
                if (err) {
                    JBSQuickLog(@"录屏：停止返回错误 %@", err.localizedDescription);
                    JBSToastShow(@"停止录屏出错");
                } else {
                    JBSQuickLog(@"录屏：已停止，视频 %@", url.path.length ? url.path : @"(相册)");
                    JBSToastShow(@"录屏已停止，视频在相册");
                }
            }];
            return YES;
        }

        JBSQuickLog(@"录屏：开始（系统录屏 mic=0）");
        gJBSRecordingOn = YES;
        gJBSRecordingKnown = YES;
        [rec startSystemRecordingWithMicrophone:NO handler:^(NSError *e) {
            if (e) {
                JBSQuickLog(@"录屏：开始失败 %@", e.localizedDescription);
                gJBSRecordingOn = NO;
                JBSToastShow(@"录屏启动失败，稍后再试");
            } else {
                JBSQuickLog(@"录屏：已开始，红条=%@",
                            [JBAngel shared].connected ? @"已接管" : @"未连上");
                JBSToastShow(@"开始录屏，点录屏按钮停止");
            }
        }];
        return YES;
    }

    /* —— 兜底：老的 RecorderBubble.RPDaemonProxyHook 探测 —— */
    JBSInstallRecordingHookCapture();
    if (!gJBSRecordingKnown) {
        gJBSRecordingOn = JBSRecordingReadState();
        gJBSRecordingKnown = YES;
    }
    BOOL want = !gJBSRecordingOn;
    if (gJBSDaemonProxyHook && JBSInvokeDaemonRecording(gJBSDaemonProxyHook, want)) {
        gJBSRecordingOn = want;
        gJBSRecordingKnown = YES;
        return YES;
    }
    if (!sReplayKitHandle) {
        dlopen("/System/Library/PrivateFrameworks/ReplayKit.framework/ReplayKit", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/ReplayKitUI.framework/ReplayKitUI", RTLD_LAZY);
    }
    id svc = JBSScreenRecordingService();
    if (!svc) {
        JBSLogRecordingClassCandidates();
        JBSQuickLog(@"录屏：没找到屏幕录制服务");
        return NO;
    }
    BOOL isClass = object_isClass(svc);
    NSArray<NSString *> *methods = want
        ? @[@"startRecording", @"startRecordingWithHandler:", @"startRecordingWithCompletion:",
            @"toggleRecording"]
        : @[@"stopRecording", @"stopRecordingWithHandler:", @"stopRecordingWithCompletion:",
            @"toggleRecording"];
    for (NSString *name in methods) {
        SEL s = NSSelectorFromString(name);
        BOOL has = isClass ? [(Class)svc respondsToSelector:s]
                           : [svc respondsToSelector:s];
        if (!has) continue;
        @try {
            if ([name hasSuffix:@":"]) {
                ((void (*)(id, SEL, id))objc_msgSend)(svc, s, nil);
            } else {
                ((void (*)(id, SEL))objc_msgSend)(svc, s);
            }
            gJBSRecordingOn = want;
            JBSQuickLog(@"录屏：%@ 走 -%@（%@）", want ? @"开始" : @"停止", name,
                        isClass ? @"类方法" : @"实例方法");
            return YES;
        } @catch (id e) {
            JBSQuickLog(@"录屏：-%@ 抛异常 %@", name, e);
        }
    }
    if (JBSCallNamedRecordingMethod(svc, want)) {
        gJBSRecordingOn = want;
        return YES;
    }
    JBSQuickLog(@"录屏：服务没有可用方法 —— %@",
                JBSDumpMethods(isClass ? (Class)svc : object_getClass(svc)));
    JBSLogRecordingClassCandidates();
    return NO;
}

#pragma mark - 默认动作集


#pragma mark - 自定义槽位

/* 自定义槽位的 target 支持三种写法：
 *   shortcuts://run-shortcut?name=上班打卡   —— 任何 URL/scheme，直接开
 *   微信                                    —— App 显示名，按名字找 bundle id
 *   com.tencent.xin                         —— bundle id，直接用
 * 全部走动态调用，不硬链私有类，缺类时只提示不崩。 */
static id JBSLaunchWorkspace(void) {
    Class wsc = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsc) return nil;
    SEL sel = NSSelectorFromString(@"defaultWorkspace");
    if (![wsc respondsToSelector:sel]) return nil;
    id ws = nil;
    @try { ws = ((id (*)(id, SEL))objc_msgSend)(wsc, sel); } @catch (id e) { ws = nil; }
    return ws;
}

/* 名字 → bundle id 的缓存。
 * allInstalledApplications 在 SpringBoard 里要遍历几百个 LSApplicationProxy，
 * 主线程跑一次就是 1～2 秒白屏 —— 用户看到的就是"点了自定义，卡一会才打开"。
 * 所以：① 名字解析全放后台；② 结果缓起来；③ 面板展开时就后台预解析一次。 */
static NSMutableDictionary<NSString *, NSString *> *gJBSBidByName;
static NSMutableSet<NSString *> *gJBSBidMissed;
static BOOL gJBSWarming;
static BOOL gJBSWarmed;

static NSString *JBSCachedBundleId(NSString *target) {
    if (!target.length) return nil;
    return gJBSBidByName[target];
}
static BOOL JBSBundleIdMissed(NSString *target) {
    return [gJBSBidMissed containsObject:target];
}
static void JBSCacheBundleId(NSString *target, NSString *bid) {
    if (!target.length) return;
    if (!gJBSBidByName) gJBSBidByName = [NSMutableDictionary dictionary];
    if (!gJBSBidMissed) gJBSBidMissed = [NSMutableSet set];
    if (bid.length) {
        gJBSBidByName[target] = bid;
        [gJBSBidMissed removeObject:target];
    } else {
        [gJBSBidMissed addObject:target];
    }
    JBSQuickLog(@"自定义槽：缓存 %@ -> %@", target, bid.length ? bid : @"（没找到）");
}

/* 一次枚举建全表：之后任意"显示名"都是 O(1) 命中。
 * 只在后台队列调用，主线程永远不碰。 */
static void JBSBuildBundleIdTable(void) {
    id ws = JBSLaunchWorkspace();
    if (!ws) return;
    SEL all = NSSelectorFromString(@"allInstalledApplications");
    if (![ws respondsToSelector:all]) return;
    NSArray *apps = nil;
    @try { apps = ((id (*)(id, SEL))objc_msgSend)(ws, all); } @catch (id e) { return; }
    if (![apps isKindOfClass:NSArray.class]) return;
    if (!gJBSBidByName) gJBSBidByName = [NSMutableDictionary dictionary];
    for (id proxy in apps) {
        NSString *name = nil, *bid = nil;
        @try {
            name = [proxy valueForKey:@"localizedName"];
            bid = [proxy valueForKey:@"applicationIdentifier"];
        } @catch (id e) { continue; }
        if (![name isKindOfClass:NSString.class] || ![bid isKindOfClass:NSString.class]) continue;
        if (!name.length || !bid.length) continue;
        if (!gJBSBidByName[name]) gJBSBidByName[name] = bid;
    }
    JBSQuickLog(@"自定义槽：已建应用名表 %lu 条", (unsigned long)gJBSBidByName.count);
}

/* 面板展开时调一次：把自定义槽里填的"显示名"提前解析好。
 * 用户从呼出到点下去通常有一两秒，这点时间足够把表建完，点下去就是直开。 */
static NSString *JBSResolveBundleIdSlow(NSString *target);

/* 定义在下面「启动」那一节；预热要用，先声明。 */
static BOOL JBSSBSLaunchById(NSString *bid, BOOL suspended);

/* 面板展开就先把启动通道摸一遍：dlsym/dlopen 第一次要几十毫秒，
 * 摊到展开时做，点击那一下不用再付。 */
static void JBSPrewarmLaunchChannel(void) {
    static BOOL done = NO;
    if (done) return;
    done = YES;
    void *h = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/"
                     "SpringBoardServices", RTLD_LAZY);
    JBSQuickLog(@"预热：SpringBoardServices %@", h ? @"已载入" : @"没载入");
}

/* 后台挂起启动（suspended）＝把 App 冷启动的代价提前付掉，但不上屏。
 * 这样点下去多半只是"激活一个已经在内存里的进程"，比冷启动快一个数量级。
 * 已经在跑的 App 这里是空操作，不会切前台。 */
static void JBSPrewarmApp(NSString *bid) {
    if (!bid.length) return;
    /* 同样不能在主线程发：SB 自己等自己的 XPC 会把面板冻住 ——
     * 1.3.46 就是这么把"点完卡死"做出来的。这里走后台队列。 */
    NSString *b = [bid copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (JBSSBSLaunchById(b, YES)) {
            JBSQuickLog(@"预热：%@ 已挂起启动", b);
        } else {
            JBSQuickLog(@"预热：%@ 没拉起来（通道不可用）", b);
        }
    });
}

void JBSWarmCustomTargets(void) {
    JBSPrewarmLaunchChannel();

    /* 每次展开都做一次预热（不是一次性）：App 被系统回收后需要重新暖。 */
    if (JBSQuickPrefBool(@"PrewarmCustom", YES)) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            for (NSInteger i = 1; i <= 5; i++) {
                NSString *onKey = [NSString stringWithFormat:@"ActionCustom%ld", (long)i];
                if (!JBSQuickPrefBool(onKey, NO)) continue;
                NSString *tKey = [NSString stringWithFormat:@"Custom%ldTarget", (long)i];
                NSString *t = JBSQuickPrefString(tKey, @"");
                t = [t stringByTrimmingCharactersInSet:
                     NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (!t.length || [t containsString:@"://"]) continue;
                NSString *bid = [t containsString:@"."] ? t : JBSCachedBundleId(t);
                JBSPrewarmApp(bid);
            }
        });
    }

    if (gJBSWarmed || gJBSWarming) return;
    NSMutableArray<NSString *> *need = [NSMutableArray array];
    for (NSInteger i = 1; i <= 5; i++) {
        NSString *onKey = [NSString stringWithFormat:@"ActionCustom%ld", (long)i];
        if (!JBSQuickPrefBool(onKey, NO)) continue;
        NSString *tKey = [NSString stringWithFormat:@"Custom%ldTarget", (long)i];
        NSString *t = JBSQuickPrefString(tKey, @"");
        if (!t.length) continue;
        if ([t containsString:@"://"]) continue;      /* 链接不用解析 */
        if ([t containsString:@"."]) continue;        /* 已经是 bundle id */
        if (JBSCachedBundleId(t) || JBSBundleIdMissed(t)) continue;
        [need addObject:t];
    }
    if (!need.count) { gJBSWarmed = YES; return; }
    gJBSWarming = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        JBSBuildBundleIdTable();
        for (NSString *t in need) {
            NSString *bid = JBSResolveBundleIdSlow(t);
            JBSCacheBundleId(t, bid);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            gJBSWarming = NO;
            gJBSWarmed = YES;
        });
    });
}

/* 只查缓存，绝不枚举：面板建行时在主线程调用。 */
NSString *JBSKnownBundleIdForName(NSString *target) {
    if (!target.length) return nil;
    return JBSCachedBundleId(target);
}

/* App 真实图标。以前只走 LSApplicationProxy 的 iconDataForVariant:，
 * 真机上十有八九返回 nil（那条路依赖 MobileInstallation 的图标缓存，
 * 插件进程里往往没热），结果自定义槽一直顶着 "定" 字。
 * 现在三条路依次试，谁先给图用谁：
 *   1) UIKit 私有的 +_applicationIconImageForBundleIdentifier:format:scale:（SpringBoard 里最灵）
 *   2) LSApplicationProxy 的 iconDataForVariant:（变体 0/1/2 全试，参数是 int）
 *   3) 打开 App 包，按 CFBundleIconFiles 直接读 AppIcon60x60@3x.png
 * 取到的图按 bundle id 缓存 —— 面板每次呼出都要建行，不能每次都读盘。 */
static UIImage *JBSIconViaUIKitPrivate(NSString *bid) {
    Class cls = [UIImage class];
    SEL three = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([cls respondsToSelector:three]) {
        for (unsigned int fmt = 2; fmt <= 5; fmt += 3) {
            UIImage *u = nil;
            @try {
                u = ((id (*)(id, SEL, id, unsigned int, CGFloat))objc_msgSend)(cls, three, bid,
                                                                            fmt, 3.0);
            } @catch (id e) { u = nil; }
            if ([u isKindOfClass:UIImage.class] && u.size.width > 1.0) return u;
        }
    }
    SEL one = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:");
    if ([cls respondsToSelector:one]) {
        UIImage *u = nil;
        @try { u = ((id (*)(id, SEL, id))objc_msgSend)(cls, one, bid); } @catch (id e) { u = nil; }
        if ([u isKindOfClass:UIImage.class] && u.size.width > 1.0) return u;
    }
    return nil;
}

static UIImage *JBSIconViaProxyData(id proxy) {
    SEL sel = NSSelectorFromString(@"iconDataForVariant:");
    if (![proxy respondsToSelector:sel]) return nil;
    for (int v = 0; v <= 2; v++) {
        NSData *d = nil;
        @try { d = ((id (*)(id, SEL, int))objc_msgSend)(proxy, sel, v); } @catch (id e) { d = nil; }
        if (![d isKindOfClass:NSData.class] || !d.length) continue;
        UIImage *u = [UIImage imageWithData:d];
        if (u.size.width > 1.0) return u;
    }
    return nil;
}

static UIImage *JBSIconViaBundleFiles(id proxy) {
    NSURL *bundleURL = nil;
    @try { bundleURL = [proxy valueForKey:@"bundleURL"]; } @catch (id e) { bundleURL = nil; }
    if (![bundleURL isKindOfClass:NSURL.class]) return nil;
    NSBundle *b = [NSBundle bundleWithURL:bundleURL];
    if (!b) return nil;

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSDictionary *icons = [b objectForInfoDictionaryKey:@"CFBundleIcons"];
    id prim = [icons isKindOfClass:NSDictionary.class] ? icons[@"CFBundlePrimaryIcon"] : nil;
    id files = [prim isKindOfClass:NSDictionary.class] ? prim[@"CFBundleIconFiles"] : nil;
    if ([files isKindOfClass:NSArray.class]) {
        for (id f in files) if ([f isKindOfClass:NSString.class] && [(NSString *)f length]) {
            [names addObject:f];
        }
    }
    [names addObject:@"AppIcon60x60"];

    for (NSString *base in [names reverseObjectEnumerator]) {
        for (NSString *suffix in @[@"@3x", @"@2x", @""]) {
            NSString *file = [base stringByAppendingString:suffix];
            NSString *path = [b pathForResource:file ofType:@"png"];
            if (!path) {
                NSString *p = [bundleURL.path stringByAppendingPathComponent:
                               [file stringByAppendingString:@".png"]];
                if ([[NSFileManager defaultManager] fileExistsAtPath:p]) path = p;
            }
            if (!path.length) continue;
            UIImage *u = [UIImage imageWithContentsOfFile:path];
            if (u.size.width > 1.0) return u;
        }
    }
    return nil;
}

UIImage *JBSAppIconImage(NSString *bid) {
    if (!bid.length) return nil;
    static NSMutableDictionary<NSString *, UIImage *> *cache;
    static NSMutableSet<NSString *> *missed;
    if (!cache) cache = [NSMutableDictionary dictionary];
    UIImage *hit = cache[bid];
    if (hit) return hit;
    if ([missed containsObject:bid]) return nil;

    UIImage *img = JBSIconViaUIKitPrivate(bid);

    id proxy = nil;
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    if (!proxyCls) {
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
               RTLD_LAZY);
        proxyCls = NSClassFromString(@"LSApplicationProxy");
    }
    if (proxyCls) {
        SEL pf = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if ([proxyCls respondsToSelector:pf]) {
            @try { proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyCls, pf, bid); }
            @catch (id e) { proxy = nil; }
        }
    }
    if (!img && proxy) img = JBSIconViaProxyData(proxy);
    if (!img && proxy) img = JBSIconViaBundleFiles(proxy);

    if (img) cache[bid] = img;
    else [missed addObject:bid];
    JBSQuickLog(@"自定义槽图标：%@ -> %@", bid, img ? @"取到" : @"没取到");
    return img;
}

/* 自定义槽这一行该显示什么图标：填的是 App（bundle id 或已解析过的显示名）就
 * 用它的真实图标，链接/快捷指令/解析不到就返回 nil，交回 "定" 字兜底。 */
UIImage *JBSAppIconForCustomSlot(NSString *ident) {
    if (![ident hasPrefix:@"custom"]) return nil;
    NSString *idx = [ident substringFromIndex:@"custom".length];
    if (!idx.length) return nil;
    NSString *key = [NSString stringWithFormat:@"Custom%@Target", idx];
    NSString *t = JBSQuickPrefString(key, @"");
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!t.length || [t containsString:@"://"]) return nil;
    NSString *bid = [t containsString:@"."] ? t : JBSKnownBundleIdForName(t);
    if (!bid.length) return nil;
    return JBSAppIconImage(bid);
}

/* 慢路径：只在后台队列上跑。 */
static NSString *JBSResolveBundleIdSlow(NSString *target) {
    if (!target.length) return nil;
    if ([target containsString:@"."]) return target;
    id ws = JBSLaunchWorkspace();
    if (!ws) return nil;
    SEL all = NSSelectorFromString(@"allInstalledApplications");
    if (![ws respondsToSelector:all]) return nil;
    NSArray *apps = nil;
    @try { apps = ((id (*)(id, SEL))objc_msgSend)(ws, all); } @catch (id e) { return nil; }
    if (![apps isKindOfClass:NSArray.class]) return nil;
    /* 按名字建表后直接查，顺带把整张表填满（下次别的名字也命中） */
    if (!gJBSBidByName) gJBSBidByName = [NSMutableDictionary dictionary];
    for (id proxy in apps) {
        NSString *name = nil, *bid = nil;
        @try {
            name = [proxy valueForKey:@"localizedName"];
            bid = [proxy valueForKey:@"applicationIdentifier"];
        } @catch (id e) { continue; }
        if (![name isKindOfClass:NSString.class] || ![bid isKindOfClass:NSString.class]) continue;
        if (!name.length || !bid.length) continue;
        if (!gJBSBidByName[name]) gJBSBidByName[name] = bid;
    }
    NSString *hit = gJBSBidByName[target];
    if (hit.length) return hit;
    /* 名字没命中再试"包含"：用户多半只记得"微信读书"这种简称 */
    for (NSString *name in gJBSBidByName) {
        if ([name containsString:target]) return gJBSBidByName[name];
    }
    return nil;
}


/* 快通道：SBSLaunchApplicationWithIdentifier 是同步但毫秒级的老接口，
 * 返回 0 就是受理了。它比 LS 的 openApplicationWithBundleID: 快一个数量级 ——
 * 后者是"打开并等上屏"的同步语义，实测能把调用线程堵十秒。 */
/* 关键约束：SpringBoard 自己调用启动接口会同步等 XPC，而应答要回到 SpringBoard
 * 主线程来处理 —— 我们在主线程上等，就成了"自己等自己"，整块面板当场冻住。
 * 所以所有启动请求一律走这条后台串行队列，主线程只负责把面板收起来。 */
static dispatch_queue_t JBSLaunchQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.jiboteng.quick.launch", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(q, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    });
    return q;
}

/* 快通道：SBSLaunchApplicationWithIdentifier，返回 0 即受理。
 * 只能在后台线程调（见上）。 */
static BOOL JBSSBSLaunchById(NSString *bid, BOOL suspended) {
    typedef int (*SBSLaunchFn)(CFStringRef, Boolean);
    static SBSLaunchFn fn = NULL;
    static BOOL probed = NO;
    if (!probed) {
        probed = YES;
        void *h = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/"
                         "SpringBoardServices", RTLD_LAZY);
        if (h) fn = (SBSLaunchFn)dlsym(h, "SBSLaunchApplicationWithIdentifier");
        JBSQuickLog(@"启动：SBSLaunchApplicationWithIdentifier %@", fn ? @"有" : @"没有");
    }
    if (!fn) return NO;
    int rc = 1;
    @try { rc = fn((__bridge CFStringRef)bid, suspended ? true : false); }
    @catch (id e) { rc = 1; }
    JBSQuickLog(@"启动：SBSLaunch %@ suspended=%d -> %d", bid, suspended, rc);
    return rc == 0;
}

/* 慢通道兜底：LS 的 openApplicationWithBundleID: 是"打开并等上屏"的同步语义，
 * 后台调用只是慢（可能十几秒），但不会冻界面。 */
static BOOL JBSLSLaunchById(NSString *bid) {
    id ws = JBSLaunchWorkspace();
    SEL open = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (!ws || ![ws respondsToSelector:open]) return NO;
    BOOL ok = NO;
    @try { ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, open, bid); }
    @catch (id e) { ok = NO; }
    JBSQuickLog(@"启动：LS %@ -> %d", bid, ok);
    return ok;
}

static BOOL JBSFrontBoardLaunchById(NSString *bid) {
    Class cls = objc_getClass("FBSSystemService");
    if (!cls) return NO;
    SEL shared = NSSelectorFromString(@"sharedService");
    if (![cls respondsToSelector:shared]) return NO;
    id svc = ((id (*)(id, SEL))objc_msgSend)(cls, shared);
    SEL fbo = NSSelectorFromString(@"openApplication:options:withResult:");
    if (!svc || ![svc respondsToSelector:fbo]) return NO;
    @try {
        NSDictionary *opts = @{ @"__ActivateSuspended": @YES, @"origin": @"springboard" };
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, fbo, bid, opts, ^(NSError *e) {
            JBSQuickLog(@"启动：FrontBoard %@ -> %@", bid, e ?: @"ok");
        });
        return YES;
    } @catch (id e) { return NO; }
}

/* SBSLaunch 返回 0 只代表"受理"，不代表真的上屏 —— 从 SpringBoard 自己
 * 发出去的请求，有时进程起来了却停在后台。所以受理后 1 秒回头看一眼前台
 * 是谁：不是目标 App 就补一次 FrontBoard 激活，再不行才落 LS。
 * 这一步是"点了一定能打开"的兜底，不再靠返回码猜。 */
static void JBSLaunchVerifyOnScreen(NSString *bid) {
    NSString *b = [bid copy];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        NSString *front = JBSFrontBundleId();
        if (front.length && [front isEqualToString:b]) {
            JBSQuickLog(@"启动：%@ 已上屏", b);
            return;
        }
        JBSQuickLog(@"启动：%@ 1 秒后仍未上屏（前台=%@），补 FrontBoard 激活",
                    b, front ?: @"无");
        dispatch_async(JBSLaunchQueue(), ^{
            JBSFrontBoardLaunchById(b);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                NSString *f2 = JBSFrontBundleId();
                if (f2.length && [f2 isEqualToString:b]) {
                    JBSQuickLog(@"启动：%@ 补激活后已上屏", b);
                    return;
                }
                JBSQuickLog(@"启动：%@ 仍未上屏（前台=%@），落 LS", b, f2 ?: @"无");
                dispatch_async(JBSLaunchQueue(), ^{
                    if (!JBSLSLaunchById(b)) {
                        JBSQuickLog(@"启动：%@ 三条路都没上屏", b);
                    }
                });
            });
        });
    });
}

static void JBSLaunchBundleId(NSString *bid, NSString *title) {
    if (!bid.length) return;
    /* 主线程这一步只做纯 UI：把面板收掉，手感立刻有反馈。 */
    [[JBSQuickController shared] dismissRing];

    NSString *b = [bid copy];
    NSString *t = [title copy];
    dispatch_async(JBSLaunchQueue(), ^{
        JBSQuickLog(@"启动：开始 %@（后台队列）", b);
        if (JBSSBSLaunchById(b, NO)) { JBSLaunchVerifyOnScreen(b); return; }
        if (JBSLSLaunchById(b)) { JBSLaunchVerifyOnScreen(b); return; }
        if (JBSFrontBoardLaunchById(b)) { JBSLaunchVerifyOnScreen(b); return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSAlert(t ?: @"自定义槽",
                     [NSString stringWithFormat:@"系统没让拉起 %@", b]);
        });
    });
}


static void JBSLaunchCustomTarget(NSString *target, NSString *title) {
    if (!target.length) {
        JBSAlert(title ?: @"自定义槽", @"还没填目标。去设置里写上 App 名、bundle id 或 URL。");
        return;
    }
    if ([target containsString:@"://"]) {
        NSURL *u = [NSURL URLWithString:target];
        if (!u) { JBSAlert(title ?: @"自定义槽", @"这个链接格式不对。"); return; }
        JBSQuickLog(@"自定义槽：开链接 %@", target);
        if (!JBSOpenURLString(target)) {
            [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }
        return;
    }
    /* 已经是 bundle id：不查表，直开，点下去就走。 */
    NSString *known = [target containsString:@"."] ? target : JBSCachedBundleId(target);
    if (known.length) {
        JBSLaunchBundleId(known, title);
        return;
    }
    if (JBSBundleIdMissed(target)) {
        JBSAlert(title ?: @"自定义槽",
                 [NSString stringWithFormat:@"找不到「%@」。填 App 的显示名、bundle id，或一段 URL。", target]);
        return;
    }

    /* 填的是显示名、缓存里还没有：后台解析，主线程一秒都不占。
     * 面板展开时已经预热过（JBSWarmCustomTargets），正常不会再走到这里。 */
    JBSQuickLog(@"自定义槽：后台解析 %@", target);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *bid = JBSResolveBundleIdSlow(target);
        JBSCacheBundleId(target, bid);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (bid.length) {
                JBSLaunchBundleId(bid, title);
            } else {
                JBSAlert(title ?: @"自定义槽",
                         [NSString stringWithFormat:@"找不到「%@」。填 App 的显示名、bundle id，或一段 URL。", target]);
            }
        });
    });
}

static JBSQuickAction *JBSMakeURL(NSString *ident, NSString *title, NSString *symbol,
                                  NSArray<NSString *> *schemes, BOOL needsInstall) {
    JBSQuickAction *a = [JBSQuickAction actionWithIdentifier:ident title:title symbol:symbol];
    a.urlSchemes = schemes;
    a.requiresAppInstalled = needsInstall;
    return a;
}

NSArray<JBSQuickAction *> *JBSDefaultQuickActions(void) {
    NSMutableArray<JBSQuickAction *> *out = [NSMutableArray array];

    /* 0. 音量 / 亮度滑条 —— 放在最上面，手指刚呼出就够得到。
     * 这两行不是普通动作：点它不发任何请求（点一下就跳到 100% 会吓人），
     * 由行视图自己在轨道上左右拖动直接写系统，轨道中间显示百分比。 */
    if (JBSQuickPrefBool(@"ActionVolume", YES)) {
        JBSQuickAction *vol = [JBSQuickAction actionWithIdentifier:@"volume"
                                                             title:@"音量"
                                                            symbol:@"speaker.wave.2.fill"];
        vol.fallback = @"音";
        [out addObject:vol];
    }
    if (JBSQuickPrefBool(@"ActionBrightness", YES)) {
        JBSQuickAction *br = [JBSQuickAction actionWithIdentifier:@"brightness"
                                                            title:@"亮度"
                                                           symbol:@"sun.max.fill"];
        br.fallback = @"亮";
        [out addObject:br];
    }

    /* 1. 扫码 —— 国内最高频。微信排第一，支付宝兜底。
     * 微信 8.0.8x 上 weixin://dl/scan 会打开微信但落到"对不起，当前页面无法访问"
     * 的错误页（真机反馈），所以 weixin://scanqrcode 放第一位，它才是直开扫一扫。
     * 支付宝：alipays://platformapi/startapp?saId=10000007 是扫一扫（alipayqr 为旧域名）。 */
    if (JBSQuickPrefBool(@"ActionScan", YES)) {
        /* 顺序由设置页「扫一扫优先用微信」决定，另一家留作兜底 */
        NSArray *wxScan = @[@"weixin://scanqrcode", @"weixin://dl/scan"];
        NSArray *aliScan = @[@"alipays://platformapi/startapp?saId=10000007",
                             @"alipayqr://platformapi/startapp?saId=10000007"];
        /* 点 = 微信扫一扫，长按 = 支付宝扫一扫。两边各留对方的前置，
         * 主通道打不开时由 JBSRunQuickAction 内部顺着同一份列表兜底。 */
        /* 点 = 微信扫一扫，长按 = 支付宝扫一扫。写死不跟随任何开关：
         * 用户明确要求"默认微信、长按支付宝"，设置里那组选择项已删。 */
        JBSQuickAction *scan = JBSMakeURL(@"scan", @"扫一扫", @"qrcode.viewfinder",
                                          wxScan, NO);
        scan.altSchemes = aliScan;
        scan.fallback = @"扫";
        [out addObject:scan];
    }

    /* 2. 付款码 —— 每天结账用。
     * 微信：weixin://dl/offlinepay（收付款）
     * 支付宝：alipays://platformapi/startapp?saId=20000056（付款码） */
    if (JBSQuickPrefBool(@"ActionPay", YES)) {
        /* 点 = 微信（按用户要求摆在主位），长按 = 支付宝。
         * 微信这条链按"越新越前"排：iOS 上微信长按图标的「收付款」快捷走的是
         * widget/pay，比老的 dl/offlinepay 更可能命中；都不行才落扫一扫。
         * 命中哪条、有没有真到前台，看 JBSRunQuickAction 的落地校验日志。 */
        NSArray *wxPay = @[@"weixin://widget/pay",
                           @"weixin://dl/offlinepay",
                           @"weixin://scanqrcode"];
        NSArray *aliPay = @[@"alipays://platformapi/startapp?saId=20000056",
                            @"alipayqr://platformapi/startapp?saId=20000056"];
        JBSQuickAction *pay = JBSMakeURL(@"pay", @"付款码", @"creditcard", wxPay, NO);
        pay.altSchemes = aliPay;
        pay.fallback = @"付";
        [out addObject:pay];
    }

    /* 2.5 收款码 —— 别人扫我。微信收款码必须自己亮出来，外部只能尽量直达。
     * 点 = 微信「我的二维码」，长按 = 支付宝收款码（appId=20000123）。
     * 默认不在面板显示，设置里「面板里放「收款码」」打开才出现。 */
    if (JBSQuickPrefBool(@"ActionMyQR", YES)) {
        JBSQuickAction *qr = JBSMakeURL(@"myqr", @"收款码", @"qrcode",
            @[@"weixin://widget/myqr", @"weixin://dl/myqr"], NO);
        qr.altSchemes = @[@"alipays://platformapi/startapp?appId=20000123",
                          @"alipayqr://platformapi/startapp?appId=20000123"];
        /* 点了先看有没有本地码图：有就直接铺在屏幕上给客人扫，
         * 一分钱不依赖微信版本，也不用等它冷启动。
         * 没有本地码图就走微信收款码直达：收款码在微信里没有独立 scheme
         * （weixin:// 全表 326 条已逐个核实，dl/myqr、receivecode 都不存在），
         * 只能从「收付款」页点「收款」进去。所以这里请注入微信进程的
         * JiboQuickWX 替用户点那一下；它没生效时用户就停在收付款页，点一下即可。
         * 先投递请求再拉起微信：冷启动通知会丢，因此同时写一个待处理标记，
         * 微信侧 dylib 起来 6 秒内看到它也会照做。 */
        qr.handler = ^{
            if (JBSShowMyQRImage()) return;
            double now = NSDate.date.timeIntervalSince1970;
            CFPreferencesSetAppValue(CFSTR("WXPendingReceive"),
                                     (__bridge CFStringRef)[NSString stringWithFormat:@"%.3f", now],
                                     CFSTR("com.jiboteng.quick"));
            CFPreferencesAppSynchronize(CFSTR("com.jiboteng.quick"));
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                CFSTR("com.jiboteng.quick.wxreceive"),
                                                NULL, NULL, true);
            JBSQuickLog(@"收款码：已请微信侧直达收款码");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                JBSOpenSchemes(@[@"weixin://dl/offlinepay"], @"myqr");
            });
        };
        qr.fallback = @"收";
        [out addObject:qr];
    }

    /* 3. 乘车码 —— 地铁公交。
     * 支付宝：alipays://platformapi/startapp?saId=200011235（乘车码）；
     * alipayqr 域名在部分版本要冷启动更久，放后面。 */
    if (JBSQuickPrefBool(@"ActionTransit", YES)) {
        JBSQuickAction *transit = JBSMakeURL(@"transit", @"乘车码", @"tram.fill",
            @[@"alipays://platformapi/startapp?saId=200011235",
              @"alipayqr://platformapi/startapp?saId=200011235"], NO);
        transit.fallback = @"乘";
        [out addObject:transit];
    }

    /* 4. 剪贴板历史 —— 本插件自己提供，不需要外部应用。 */
    if (JBSQuickPrefBool(@"ActionClipboard", YES)) {
        JBSQuickAction *clip = [JBSQuickAction actionWithIdentifier:@"clipboard"
                                                             title:@"剪贴板"
                                                            symbol:@"doc.on.clipboard"];
        clip.fallback = @"贴";
        clip.handler = ^{ JBSQuickOpenClipboardHistory(); };
        [out addObject:clip];
    }

    /* 5. 截图 —— 直接调系统截屏，省一次组合键。 */
    if (JBSQuickPrefBool(@"ActionScreenshot", YES)) {
        JBSQuickAction *shot = [JBSQuickAction actionWithIdentifier:@"screenshot"
                                                             title:@"截屏"
                                                            symbol:@"camera.viewfinder"];
        shot.fallback = @"截";
        shot.handler = ^{
            /* 面板先收起、短柄临时藏起来，等一帧再截 —— 不然截图里带着自己和面板 */
            JBSQuickController *c = [JBSQuickController shared];
            BOOL hiding = [c screenshotHidingEnabled];
            if (hiding) [c beginScreenshotHiding];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                JBSTakeScreenshot();
                if (!hiding) return;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [[JBSQuickController shared] endScreenshotHiding];
                });
            });
        };
        [out addObject:shot];
    }

    /* 5b. 长截图 —— 滚动截屏，顶出一条横幅后自己往上滑，完成时拼成一张长图。 */
    if (JBSQuickPrefBool(@"ActionLongShot", YES)) {
        JBSQuickAction *ls = [JBSQuickAction actionWithIdentifier:@"longshot"
                                                            title:@"长截图"
                                                           symbol:@"scroll"];
        ls.fallback = @"长";
        ls.handler = ^{
            JBSQuickController *c = [JBSQuickController shared];
            BOOL hiding = [c screenshotHidingEnabled];
            if (hiding) [c beginScreenshotHiding];
            /* 和「截屏」一样先等一帧：面板收起、短柄撤掉，再开始抓第一帧 */
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (JBSQuickLongShotStart()) return;
                if (hiding) [[JBSQuickController shared] endScreenshotHiding];
                JBSToastShow(@"长截图启动失败：取不到屏幕画面");
            });
        };
        [out addObject:ls];
    }

    /* 区域截屏不再单独占一行：长按「截屏」就直接进选区（见 JBSQuickController
     * 的 onItemLongPressed）。面板少一行，功能一个不少。 */

    /* 6. 手电筒 —— 夜间/找东西。默认关（很多人不用）。 */
    if (JBSQuickPrefBool(@"ActionTorch", NO)) {
        JBSQuickAction *torch = [JBSQuickAction actionWithIdentifier:@"torch"
                                                              title:@"手电"
                                                             symbol:@"flashlight.on.fill"];
        torch.fallback = @"灯";
        torch.handler = ^{
            /* 开关状态由我们自己记，不读硬件。
             * 真机日志已经证明两件事：SBUIFlashlightController 的
             * turnFlashlightOnForReason: 调下去 level 仍为 0.00；而设备上
             * 手电是能亮的（上一版走 AVFlashlight 点亮成功），可 AVFlashlight
             * 的 flashlightLevel 回读也是 0.00。所以"读状态再取反"必然永远算成
             * "要开"，表现就是能打开、关不掉。
             * 现在改成：点一下取反一次，两路控制器都按目标值下发。 */
            BOOL want = !gJBSTorchOn;
            BOOL avOK = NO, sbOK = NO;

            /* 1) AVFlashlight：AVFoundation 私有类，直接和闪光灯服务说话 */
            Class av = objc_getClass("AVFlashlight");
            if (av) {
                SEL sh = sel_registerName("sharedFlashlight");
                id o = nil;
                if (av && [av respondsToSelector:sh]) {
                    o = ((id (*)(id, SEL))objc_msgSend)((id)av, sh);
                }
                SEL setLv = sel_registerName("setFlashlightLevel:error:");
                if (o && [o respondsToSelector:setLv]) {
                    NSError *err = nil;
                    avOK = ((BOOL (*)(id, SEL, float, NSError **))objc_msgSend)(
                        o, setLv, want ? 1.0f : 0.0f, &err);
                    JBSQuickLog(@"手电：AVFlashlight -> %.1f ok=%d err=%@",
                                want ? 1.0 : 0.0, avOK, err.localizedDescription);
                }
            }

            /* 2) SBUIFlashlightController：SpringBoard 自己的状态机，一并设到同一目标，
             *    这样控制中心里的手电图标也跟着对 */
            Class cls = objc_getClass("SBUIFlashlightController");
            if (!cls) {
                dlopen("/System/Library/PrivateFrameworks/SpringBoardUI.framework/SpringBoardUI",
                       RTLD_LAZY);
                cls = objc_getClass("SBUIFlashlightController");
            }
            if (cls) {
                id o = nil;
                SEL shared = sel_registerName("sharedInstance");
                SEL alt = sel_registerName("sharedFlashlightController");
                if (cls && [cls respondsToSelector:shared]) {
                    o = ((id (*)(id, SEL))objc_msgSend)((id)cls, shared);
                }
                if (!o && cls && [cls respondsToSelector:alt]) {
                    o = ((id (*)(id, SEL))objc_msgSend)((id)cls, alt);
                }
                SEL onR = sel_registerName("turnFlashlightOnForReason:");
                SEL offR = sel_registerName("turnFlashlightOffForReason:");
                SEL setLv = sel_registerName("setLevel:");
                if (o && want && [o respondsToSelector:onR]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(o, onR, @"JiboQuick");
                    sbOK = YES;
                } else if (o && !want && [o respondsToSelector:offR]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(o, offR, @"JiboQuick");
                    sbOK = YES;
                } else if (o && [o respondsToSelector:setLv]) {
                    ((void (*)(id, SEL, float))objc_msgSend)(o, setLv, want ? 1.0f : 0.0f);
                    sbOK = YES;
                }
            }

            gJBSTorchOn = want;
            JBSQuickLog(@"手电：切换 -> %@（av=%d sb=%d）", want ? @"开" : @"关", avOK, sbOK);
            if (!avOK && !sbOK) {
                JBSAlert(@"手电筒", @"系统两路手电接口都没接受，可能被别的开关占用");
            }
        };
        [out addObject:torch];
    }

    /* 7. 录屏 —— 系统录制服务（含 dlopen 私有框架 + 类名探测），状态自己记。 */
    if (JBSQuickPrefBool(@"ActionRecord", YES)) {
        JBSQuickAction *record = [JBSQuickAction actionWithIdentifier:@"record"
                                                                title:@"录屏"
                                                               symbol:@"record.circle"];
        record.fallback = @"录";
        record.handler = ^{
            if (!JBSRecordingToggle()) JBSAlert(@"录屏", @"系统没有接受录屏请求，可能这台机器没有这个接口");
        };
        [out addObject:record];
    }

    /* 8. 静音开关 —— 状态自己记，按目标值下发。 */
    if (JBSQuickPrefBool(@"ActionMute", YES)) {
        JBSQuickAction *mute = [JBSQuickAction actionWithIdentifier:@"mute"
                                                              title:@"静音"
                                                             symbol:@"bell.slash.fill"];
        mute.fallback = @"静";
        mute.handler = ^{
            static BOOL stateLoaded = NO;
            static BOOL muted = NO;
            if (!stateLoaded) { muted = JBSSilentReadState(); stateLoaded = YES; }
            BOOL want = !muted;
            if (JBSSilentWriteState(want)) {
                muted = want;
                JBSQuickLog(@"静音：切换 -> %@", want ? @"静音" : @"响铃");
            } else {
                JBSAlert(@"静音", @"系统没接受静音请求，可能这台机器没有这个接口");
            }
        };
        [out addObject:mute];
    }

    /* 9. 设置 —— 兜底项。 */
    if (JBSQuickPrefBool(@"ActionSettings", NO)) {
        JBSQuickAction *set = JBSMakeURL(@"settings", @"设置", @"gearshape.fill",
                                         @[@"prefs:root=General"], YES);
        set.fallback = @"设";
        [out addObject:set];
    }

    /* 9.5 注销 —— 改完设置/换包后让插件重新生效，不用整机 respring。 */
    if (JBSQuickPrefBool(@"ActionRespring", NO)) {
        JBSQuickAction *rs = [JBSQuickAction actionWithIdentifier:@"respring"
                                                            title:@"注销"
                                                           symbol:@"arrow.triangle.2.circlepath"];
        rs.fallback = @"注";
        /* 点一下就注销，不弹确认：这个动作本身不破坏数据，误点最多等 1 秒。 */
        rs.handler = ^{ JBSRespringNow(); };
        [out addObject:rs];
    }

    /* 10–14. 自定义槽位（五个）：填 App 名/bundle id/URL 都行。 */
    NSArray *slotCNNames = @[@"自定义一", @"自定义二", @"自定义三", @"自定义四", @"自定义五"];
    for (NSInteger i = 1; i <= 5; i++) {
        NSString *onKey = [NSString stringWithFormat:@"ActionCustom%ld", (long)i];
        if (!JBSQuickPrefBool(onKey, NO)) continue;
        NSString *tKey = [NSString stringWithFormat:@"Custom%ldTitle", (long)i];
        NSString *gKey = [NSString stringWithFormat:@"Custom%ldTarget", (long)i];
        NSString *ctitle = JBSQuickPrefString(tKey, @"");
        NSString *ctarget = JBSQuickPrefString(gKey, @"");
        ctarget = [ctarget stringByTrimmingCharactersInSet:
                   NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!ctitle.length) ctitle = slotCNNames[(NSUInteger)(i - 1)];
        JBSQuickAction *cu = [JBSQuickAction actionWithIdentifier:
                              [NSString stringWithFormat:@"custom%ld", (long)i]
                                                         title:ctitle
                                                        symbol:@"star.circle.fill"];
        cu.fallback = @"定";
        cu.handler = ^{ JBSLaunchCustomTarget(ctarget, ctitle); };
        [out addObject:cu];
        JBSQuickLog(@"自定义槽%ld：%@ -> %@", (long)i, ctitle, ctarget.length ? ctarget : @"(空)");
    }

    /* 用户自定义顺序：ActionOrder 里列出的按它的先后排，没列到的接在后面。
     * 空字符串 = 用默认顺序。设置页「面板按钮顺序」写这个键。 */
    NSString *order = JBSQuickPrefString(@"ActionOrder", @"");
    if (order.length) {
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        for (NSString *raw in [order componentsSeparatedByString:@","]) {
            NSString *t = [raw stringByTrimmingCharactersInSet:
                           NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (t.length) [ids addObject:t];
        }
        if (ids.count) {
            NSMutableArray<JBSQuickAction *> *sorted = [NSMutableArray array];
            for (NSString *ident in ids) {
                for (JBSQuickAction *act in out) {
                    if ([act.identifier isEqualToString:ident] && ![sorted containsObject:act]) {
                        [sorted addObject:act];
                        break;
                    }
                }
            }
            for (JBSQuickAction *act in out) {
                if (![sorted containsObject:act]) [sorted addObject:act];
            }
            out = sorted;
            JBSQuickLog(@"动作顺序：按自定义排序 %lu 项", (unsigned long)sorted.count);
        }
    }

    return out;
}

/* 当前某个动作是不是"开着"。面板据此把对应那行点亮，
 * 用户一眼就能看出手电开着、已静音、正在录屏。 */
BOOL JBSActionIsOn(NSString *ident) {
    if (!ident.length) return NO;
    if ([ident isEqualToString:@"torch"]) return gJBSTorchOn;
    if ([ident isEqualToString:@"mute"]) {
        float v = 0;
        if (!JBSSystemRingVolume(&v)) return NO;
        return v <= 0.01f;
    }
    if ([ident isEqualToString:@"record"]) {
        @try { return JBScreenRecorder.shared.isRecording; } @catch (id e) { return NO; }
    }
    return NO;
}

#pragma mark - 面板滑条：音量 / 亮度

/* 媒体音量：AVSystemController 的 "Audio/Video" 通道。
 * 铃声通道是给「静音」动作用的，两条互不影响 —— 拖音量条不该把铃声也拽下来。 */
BOOL JBSVolumeGet(float *out) {
    if (!out) return NO;
    id c = JBSSystemController();
    if (!c) return NO;
    SEL s = NSSelectorFromString(@"getVolume:forCategory:");
    if (![c respondsToSelector:s]) {
        JBSQuickLog(@"滑条：AVSystemController 没有 getVolume:forCategory:");
        return NO;
    }
    float v = -1;
    @try {
        BOOL ok = ((BOOL (*)(id, SEL, float *, id))objc_msgSend)(c, s, &v, @"Audio/Video");
        if (ok && v >= 0) { *out = v; return YES; }
    } @catch (id e) {
        JBSQuickLog(@"滑条：读音量抛异常 %@", e);
    }
    return NO;
}

BOOL JBSVolumeSet(float v) {
    if (v < 0) v = 0;
    if (v > 1) v = 1;
    id c = JBSSystemController();
    if (!c) return NO;
    SEL s = NSSelectorFromString(@"setVolumeTo:forCategory:");
    if (![c respondsToSelector:s]) {
        JBSQuickLog(@"滑条：AVSystemController 没有 setVolumeTo:forCategory:");
        return NO;
    }
    @try {
        BOOL ok = ((BOOL (*)(id, SEL, float, id))objc_msgSend)(c, s, v, @"Audio/Video");
        return ok;
    } @catch (id e) {
        JBSQuickLog(@"滑条：写音量抛异常 %@", e);
        return NO;
    }
}

/* ---- 背光 ----
 * 真机反馈：拖亮度条数字会变、屏幕不动。原因是在 SpringBoard 里写
 * UIScreen.brightness 只改了这个对象，没有下发到背光系统。
 * 真正能改屏的是下面这几条路，全部下发一遍（哪条能成就成），
 * 顺序按可靠性排：BrightnessSystemClient（和设置里亮度条同源）→
 * SBBacklightController（SpringBoard 自己的背光控制器）→ DisplayServices → UIScreen。
 * 可用路径只在变化时打一次日志，免得拖动时把日志刷满。 */

/* BKS（BackBoardServices）：控制中心那根亮度条最终就是走它，
 * 比 DisplayServices 更贴近"真的改背光"。真机反馈亮度拖不动的
 * 根因就是一直只在 UIScreen 上改，这一路是补上来的首选。 */
static void *JBSBackBoardServices(void) {
    static void *handle = NULL;
    static BOOL tried = NO;
    if (tried) return handle;
    tried = YES;
    handle = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices",
                    RTLD_LAZY);
    if (!handle) JBSQuickLog(@"亮度：BackBoardServices 打不开");
    return handle;
}

static BOOL JBSBKSBrightnessSet(float v) {
    void *h = JBSBackBoardServices();
    if (!h) return NO;
    typedef void (*SetFn)(float);
    SetFn setf = (SetFn)dlsym(h, "BKSDisplayBrightnessSet");
    if (!setf) { JBSQuickLog(@"亮度：没有 BKSDisplayBrightnessSet"); return NO; }
    @try { setf(v); return YES; } @catch (id e) { JBSQuickLog(@"亮度：BKS 写抛异常 %@", e); return NO; }
}

static BOOL JBSBKSBrightnessGet(float *out) {
    if (!out) return NO;
    void *h = JBSBackBoardServices();
    if (!h) return NO;
    typedef float (*GetFn)(void);
    GetFn getf = (GetFn)dlsym(h, "BKSDisplayBrightnessGetCurrent");
    if (!getf) return NO;
    @try {
        float v = getf();
        if (v < 0.0f || v > 1.0f) return NO;
        *out = v;
        return YES;
    } @catch (id e) { return NO; }
}

static id JBSBrightnessClient(void) {
    static id client = nil;
    static BOOL tried = NO;
    if (tried) return client;
    tried = YES;
    Class cls = objc_getClass("BrightnessSystemClient");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/BrightnessSystem.framework/BrightnessSystem",
               RTLD_LAZY);
        cls = objc_getClass("BrightnessSystemClient");
    }
    if (!cls) { JBSQuickLog(@"亮度：没有 BrightnessSystemClient"); return nil; }
    id obj = nil;
    @try {
        obj = ((id (*)(id, SEL))objc_msgSend)((id)[cls alloc], NSSelectorFromString(@"init"));
    } @catch (id e) {
        JBSQuickLog(@"亮度：BrightnessSystemClient init 抛异常 %@", e);
    }
    if (obj) JBSQuickLog(@"亮度：BrightnessSystemClient 就绪");
    client = obj;
    return client;
}

static BOOL JBSBrightnessBacklight(float v) {
    Class cls = objc_getClass("SBBacklightController");
    if (!cls) {
        dlopen("/System/Library/PrivateFrameworks/SpringBoardUIServices.framework/SpringBoardUIServices",
               RTLD_LAZY);
        cls = objc_getClass("SBBacklightController");
    }
    if (!cls) return NO;
    SEL sh = NSSelectorFromString(@"sharedInstance");
    id inst = [cls respondsToSelector:sh] ? ((id (*)(id, SEL))objc_msgSend)((id)cls, sh) : nil;
    if (!inst) return NO;
    SEL set = NSSelectorFromString(@"setBacklightLevel:");
    if ([inst respondsToSelector:set]) {
        @try { ((void (*)(id, SEL, float))objc_msgSend)(inst, set, v); return YES; }
        @catch (id e) { JBSQuickLog(@"亮度：setBacklightLevel 抛异常 %@", e); }
    }
    SEL set2 = NSSelectorFromString(@"setBacklightLevel:forReason:");
    if ([inst respondsToSelector:set2]) {
        @try { ((void (*)(id, SEL, float, id))objc_msgSend)(inst, set2, v, @"JiboQuick"); return YES; }
        @catch (id e) { JBSQuickLog(@"亮度：setBacklightLevel:forReason 抛异常 %@", e); }
    }
    return NO;
}

/* DisplayServices：主屏 id 各版本符号名不一致，两个都试，拿不到就放弃这条路。 */
static void *gJBSDisplayServices = NULL;
static uint64_t gJBSDisplayId = 0;
static BOOL gJBSDisplayReady = NO;
static BOOL gJBSDisplayTried = NO;

static void JBSResolveDisplayServices(void) {
    if (gJBSDisplayTried) return;
    gJBSDisplayTried = YES;
    gJBSDisplayServices =
        dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
               RTLD_LAZY);
    if (!gJBSDisplayServices) { JBSQuickLog(@"亮度：DisplayServices 打不开"); return; }
    typedef uint64_t (*IdFn)(void);
    IdFn idf = (IdFn)dlsym(gJBSDisplayServices, "DisplayServicesMainDisplayID");
    if (!idf) idf = (IdFn)dlsym(gJBSDisplayServices, "DisplayServicesMainDisplay");
    if (idf) {
        @try { gJBSDisplayId = idf(); } @catch (id e) { gJBSDisplayId = 0; }
        gJBSDisplayReady = (gJBSDisplayId != 0);
        JBSQuickLog(@"亮度：DisplayServices 主屏 id=0x%llx", (unsigned long long)gJBSDisplayId);
    } else {
        JBSQuickLog(@"亮度：DisplayServices 没有主屏 id 符号");
    }
}

static BOOL JBSDisplayServicesSet(float v) {
    JBSResolveDisplayServices();
    if (!gJBSDisplayReady) return NO;
    typedef int (*SetFn)(uint64_t, float);
    SetFn setf = (SetFn)dlsym(gJBSDisplayServices, "DisplayServicesSetBrightness");
    if (!setf) return NO;
    return setf(gJBSDisplayId, v) == 0;
}

static BOOL JBSDisplayServicesGet(float *out) {
    if (!out) return NO;
    JBSResolveDisplayServices();
    if (!gJBSDisplayReady) return NO;
    typedef int (*GetFn)(uint64_t, float *);
    GetFn getf = (GetFn)dlsym(gJBSDisplayServices, "DisplayServicesGetBrightness");
    if (!getf) return NO;
    float b = -1;
    if (getf(gJBSDisplayId, &b) != 0) return NO;
    if (b < 0 || b > 1) return NO;
    *out = b;
    return YES;
}

/* 亮度：读优先 DisplayServices（和系统亮度条同一份值），读不到退回 UIScreen。 */
float JBSBrightnessGet(void) {
    float b = 0;
    if (JBSBKSBrightnessGet(&b)) return b;      /* 真实背光，最可信 */
    if (JBSDisplayServicesGet(&b)) return b;
    return (float)UIScreen.mainScreen.brightness;
}

/* 亮度：四路都下发，返回哪几路接受（位掩码，只用于日志去重）。 */
void JBSBrightnessSet(float v) {
    if (v < 0) v = 0;
    if (v > 1) v = 1;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ JBSBrightnessSet(v); });
        return;
    }

    int mask = 0;
    if (JBSBKSBrightnessSet(v)) mask |= 8;
    id client = JBSBrightnessClient();
    if (client) {
        SEL set = NSSelectorFromString(@"setProperty:forKey:");
        if ([client respondsToSelector:set]) {
            @try {
                BOOL ok = ((BOOL (*)(id, SEL, id, id))objc_msgSend)(
                    client, set, @(v), @"BrightnessLevel");
                if (ok) mask |= 1;
            } @catch (id e) { JBSQuickLog(@"亮度：setProperty 抛异常 %@", e); }
        }
    }
    if (JBSBrightnessBacklight(v)) mask |= 2;
    if (JBSDisplayServicesSet(v)) mask |= 4;
    /* 最后这路至少让控制中心那根条跟着动 */
    UIScreen.mainScreen.brightness = v;

    static int lastMask = -1;
    if (mask != lastMask) {
        lastMask = mask;
        JBSQuickLog(@"亮度：可用路径 mask=%d（1=系统客户端 2=SB背光 4=DisplayServices 8=BKS）", mask);
        if (mask == 0) {
            JBSQuickLog(@"亮度：四路都没接受，灯只能靠 UIScreen 记录，屏幕不会变");
        }
    }
}

BOOL JBSTorchIsOn(void) { return gJBSTorchOn; }

BOOL JBSSilentIsOn(void) {
    float v = 0;
    if (!JBSSystemRingVolume(&v)) return NO;
    return v <= 0.01f;
}

BOOL JBSRecordingIsOn(void) { return gJBSRecordingOn; }

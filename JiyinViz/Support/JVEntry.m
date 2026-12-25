// JVEntry.m — 注入入口（dylib 装载时执行）
//
// 目标：抖音 com.ss.iphone.ugc.Aweme
// 注入方式：TrollFools 直接塞 dylib，或越狱环境由 CydiaSubstrate 按
//          DynamicLibraries/*.plist 加载。两条路都不依赖 substrate 的 hook API，
//          这里只用 fishhook + objc runtime。
//
// 启动纪律（吃过 watchdog 0x8BADF00D 的教训）：
//   1. 构造器里绝不做重活：不扫描类、不遍历窗口、不碰 UI。
//   2. 等首个 viewDidAppear（或 3s 超时兜底）后才挂悬浮层。
//   3. 所有 UI 操作都在主线程。
//
// 作者：季伯腾
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "../UI/JVOverlay.h"
#import "../Audio/JVAudio.h"
#import "../Support/JVPrefs.h"
#include <unistd.h>

#define JV_LOG(fmt, ...) NSLog(@"[Jiyin] " fmt, ##__VA_ARGS__)

static BOOL gJVLaunched = NO;
static BOOL gJVHooksInstalled = NO;

/* ---- 首个 viewDidAppear 之后才挂层 ---- */
static void (*gOrigViewDidAppear)(id, SEL, BOOL);

static void jv_viewDidAppear(id self_, SEL _cmd, BOOL animated) {
    gOrigViewDidAppear(self_, _cmd, animated);

    if (gJVLaunched) return;
    /* 只在有 window 的真实页面触发，避免子控制器抢跑 */
    UIView *v = [(UIViewController *)self_ viewIfLoaded];
    if (!v.window) return;

    gJVLaunched = YES;
    JV_LOG(@"首帧就绪，延时挂载频谱层");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[JVOverlay shared] attach];
    });
}

static void jvInstallAppearHook(void) {
    if (gJVHooksInstalled) return;
    Class vcCls = NSClassFromString(@"UIViewController");
    SEL sel = @selector(viewDidAppear:);
    Method m = vcCls ? class_getInstanceMethod(vcCls, sel) : NULL;
    if (!m) {
        JV_LOG(@"找不到 UIViewController viewDidAppear:，改用定时兜底");
        return;
    }
    gOrigViewDidAppear = (void (*)(id, SEL, BOOL))method_getImplementation(m);
    method_setImplementation(m, (IMP)jv_viewDidAppear);
    gJVHooksInstalled = YES;
    JV_LOG(@"viewDidAppear hook 已装");
}

/* ---- 兜底：3 秒后不管有没有首帧都尝试挂一次 ---- */
static void jvScheduleFallback(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if ([[JVOverlay shared] attached]) return;
        JV_LOG(@"兜底挂载");
        [[JVOverlay shared] attach];
    });
}

/* ---- 托底重试：如果 attach 一直失败（scene 未就绪），每 2 秒试一次，最多 15 次 ---- */
static void jvScheduleRetry(int attempt) {
    if (attempt > 15) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if ([[JVOverlay shared] attached]) return;
        JV_LOG(@"重试挂载 #%d", attempt);
        [[JVOverlay shared] attach];
        jvScheduleRetry(attempt + 1);
    });
}

__attribute__((constructor))
static void jvEntryInit(void) {
    /* 构造器里只登记回调，不做任何重活 */
    dispatch_async(dispatch_get_main_queue(), ^{
        JV_LOG(@"季音 频谱 载入 uid=%d", (int)getuid());

        /* 音频链路：fishhook + runtime，不依赖任何越狱基板 */
        JVAudioInstall();

        jvInstallAppearHook();
        jvScheduleFallback();
        jvScheduleRetry(1);
    });
}
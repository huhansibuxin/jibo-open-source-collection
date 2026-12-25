//
//  JBSAppPaste.m
//  季伯快捷 —— App 侧粘贴助手（JiboPaste.dylib）
//
//  为什么需要单独一个注入目标：短柄面板跑在 SpringBoard 进程里，
//  它没法把手伸进前台 App 的输入框 —— 跨进程没有公开通道。
//  所以这里给普通 App 注入一个极小的 dylib，只干一件事：
//  收到 "com.jiboteng.quick/paste" 这条 Darwin 通知，就把剪贴板里的文本
//  插进当前第一响应者（文本框 / 搜索框 / WebView）。
//
//  设计红线（越狱环境下踩过的坑）：
//    * 不 hook 任何类、不 swizzle 任何方法 —— 只注册一个通知观察者，
//      注入面越窄，App 反越狱检测和崩溃风险越低。
//    * SpringBoard / Preferences 直接 return：这两个进程由主插件自己处理，
//      重复注入等于同一件事做两遍。
//    * 通知回调必须回主线程再碰 UIKit。
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kJBSPasteNotify = @"com.jiboteng.quick/paste";
static NSString *const kJBSPasteDone = @"com.jiboteng.quick/paste.done";
static NSString *const kJBSPasteNone = @"com.jiboteng.quick/paste.none";

static void JBSAppPost(NSString *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)name,
                                         NULL, NULL, true);
}

/* 递归找第一响应者。key window 里通常就是正在编辑的输入框。 */
static UIResponder *JBSFindFirstResponder(UIView *view) {
    if (!view) return nil;
    if (view.isFirstResponder) return (UIResponder *)view;
    for (UIView *sub in view.subviews) {
        UIResponder *r = JBSFindFirstResponder(sub);
        if (r) return r;
    }
    return nil;
}

static UIWindow *JBSKeyWindow(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (!app) return nil;
    /* 面板收起后那一两帧，App 的 scene 可能还停在 Inactive，
     * 以前这里只认 ForegroundActive，于是永远返回 nil —— 粘贴必失败。 */
    for (UIScene *s in app.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive &&
            s.activationState != UISceneActivationStateForegroundInactive) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (w.isKeyWindow) return w;
        }
    }
    for (UIWindow *w in app.windows) {
        if (w.isKeyWindow) return w;
    }
    /* 最后：优先带输入框的窗口，别再随便挑第一个（那可能是键盘/浮层窗） */
    for (UIWindow *w in app.windows) {
        if (!w.hidden && w.alpha > 0.01) return w;
    }
    return app.windows.firstObject;
}

/* 找第一响应者：先 key window，找不到就把所有窗口都翻一遍。
 * 有的 App 把编辑框放在非 key 的自建窗口里（悬浮输入条之类）。 */
static UIResponder *JBSFindTypingResponder(void) {
    UIWindow *key = JBSKeyWindow();
    UIResponder *fr = key ? JBSFindFirstResponder(key) : nil;
    if (fr) return fr;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w == key) continue;
        UIResponder *r = JBSFindFirstResponder(w);
        if (r) return r;
    }
    return nil;
}

/* 取剪贴板文本。
 * 优先走私有 _valueForPasteboardType: —— 公开的 .string 在 iOS 16 上会让
 * 系统弹一次"允许粘贴"确认框（因为内容不是本 App 写的），而私有读法不触发。
 * 拿不到才退回公开属性。 */
static NSString *JBSPasteboardText(void) {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    if (!pb) return nil;
    SEL sel = NSSelectorFromString(@"_valueForPasteboardType:");
    if ([pb respondsToSelector:sel]) {
        id v = nil;
        @try {
            v = ((id (*)(id, SEL, id))objc_msgSend)(pb, sel, @"public.utf8-plain-text");
        } @catch (id e) { v = nil; }
        if ([v isKindOfClass:NSString.class] && [(NSString *)v length]) return v;
    }
    @try {
        return pb.string;
    } @catch (id e) {
        return nil;
    }
}

static void JBSPasteNow(int attempt) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ JBSPasteNow(attempt); });
        return;
    }

    UIApplication *app = UIApplication.sharedApplication;
    /* App 还没回到前台就先等：这时候硬插文本会插进一个不可见的视图，
     * 用户回来发现输入框里多了东西但光标位置是乱的。最多重试 4 次 ≈ 1 秒。 */
    if (app && app.applicationState != UIApplicationStateActive && attempt < 4) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ JBSPasteNow(attempt + 1); });
        return;
    }

    NSString *text = JBSPasteboardText();
    if (!text.length) {
        JBSAppPost(kJBSPasteNone);
        return;
    }

    UIResponder *fr = JBSFindTypingResponder();
    if (!fr && attempt < 4) {
        /* 键盘/输入框还在回来的路上，等一下再找 */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ JBSPasteNow(attempt + 1); });
        return;
    }

    /* 1) 直接 insertText:（等同键盘输入）。
     *    这条不经过系统粘贴授权，iOS 16 上不会弹"允许粘贴"确认框 ——
     *    以前把 paste: 放在第一位，用户看到的是授权弹窗或者干脆没反应。 */
    if (fr && [fr respondsToSelector:@selector(insertText:)]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(fr, @selector(insertText:), text);
            JBSAppPost(kJBSPasteDone);
            return;
        } @catch (id e) { }
    }

    /* 2) 响应链上的标准粘贴命令：WebView / 某些第三方输入框只吃这条。 */
    if (fr && [fr canPerformAction:@selector(paste:) withSender:nil]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(fr, @selector(paste:), nil);
            JBSAppPost(kJBSPasteDone);
            return;
        } @catch (id e) { }
    }

    /* 3) 最后一招：让整个 App 走一遍 paste: 响应链。 */
    if (app) {
        @try {
            BOOL ok = ((BOOL (*)(id, SEL, SEL, id, id, id))objc_msgSend)(
                app, @selector(sendAction:to:from:forEvent:),
                @selector(paste:), nil, nil, nil);
            if (ok) {
                JBSAppPost(kJBSPasteDone);
                return;
            }
        } @catch (id e) { }
    }

    JBSAppPost(kJBSPasteNone);
}

static void JBSPasteNotifyCallback(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object,
                                   CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        JBSPasteNow(0);
    });
}

__attribute__((constructor)) static void JBSAppPasteInit(void) {
    /* 只在"真正的 App 进程"里启用：
     *  - 系统守护进程没有 bundle id，直接跳过；
     *  - SpringBoard / Preferences 由主插件负责，跳过避免重复；
     *  - 没有 UIApplication 的进程（纯后台）跳过。 */
    /* 注入范围收窄到"真正的 App"：这个 dylib 用 Mode=Any 注入所有进程，
     * 意味着 backboardd / runningboardd 这类图形与进程管理守护里也会被加载。
     * 以前只在 constructor 里判 bundleIdentifier，守护进程拿到的是空串才退出；
     * 但反复注入/初始化 daemon 进程本身就是卡顿与崩溃的常见来源
     * （群友反馈"锁屏解开卡住三分钟进安全模式"就在排查这条）。
     * 现在按 bundle 路径硬卡：只认 App 容器和 /Applications，其余一律不动。 */
    NSString *path = [NSBundle mainBundle].bundlePath ?: @"";
    BOOL inAppContainer = [path hasPrefix:@"/var/containers/Bundle/Application/"]
                       || [path hasPrefix:@"/private/var/containers/Bundle/Application/"];
    BOOL inSystemApps   = [path hasPrefix:@"/Applications/"];
    if (!inAppContainer && !inSystemApps) return;

    NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
    if (!bid.length) return;
    if ([bid isEqualToString:@"com.apple.springboard"]) return;
    if ([bid hasPrefix:@"com.apple.Preferences"]) return;
    if (!NSClassFromString(@"UIApplication")) return;

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL, JBSPasteNotifyCallback,
                                    (__bridge CFStringRef)kJBSPasteNotify,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}

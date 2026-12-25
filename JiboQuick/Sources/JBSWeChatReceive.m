/* 微信收款码直达（注入 com.tencent.xin 的小 dylib）
 *
 * 背景（已核实）：微信没有收款码的独立 URL scheme，全表 326 条 weixin:// 里
 * 不存在 dl/myqr、receivecode 之类入口；收款码只能进「收付款」页再点「收款」。
 * 所以这里做两件事：
 *   1) 收到 SpringBoard 发来的 Darwin 通知（或冷启动时发现有待处理请求），
 *      先把微信自己拉到 weixin://dl/offlinepay（收付款页）；
 *   2) 页起来后在这台设备的微信进程里找到收付款 VC，按「收款」那次点击的
 *      同一条代码路径触发它 —— 对用户就是零点击直达收款码。
 *
 * 类名/选择器全部自适应模糊匹配：微信版本一动就用旧的写死名字必然失效，
 * 匹配不到就安静停在收付款页（用户点一下「收款」，不会卡住也不会崩）。
 */
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>

#define JBSWXLog(fmt, ...) NSLog(@"[JiboQuickWX] " fmt, ##__VA_ARGS__)

static NSString *const kJBSWXNotify = @"com.jiboteng.quick.wxreceive";
static NSString *const kJBSWXDomain = @"com.jiboteng.quick";
static NSString *const kJBSWXPendingKey = @"WXPendingReceive";

#pragma mark - 找收付款页

static BOOL JBSWXClassLooksOfflinePay(Class cls) {
    if (!cls) return NO;
    NSString *n = NSStringFromClass(cls);
    if (!n.length) return NO;
    NSString *lower = n.lowercaseString;
    if (![lower containsString:@"offlinepay"]) return NO;
    /* 排除 logic / config / model 这类非 VC */
    if ([lower containsString:@"logic"] || [lower containsString:@"config"] ||
        [lower containsString:@"model"] || [lower containsString:@"report"]) return NO;
    return [cls isSubclassOfClass:UIViewController.class] || [n containsString:@"View"];
}

static UIViewController *JBSWXFindOfflinePayVC(void) {
    NSMutableArray<UIViewController *> *stack = [NSMutableArray array];
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.rootViewController) [stack addObject:w.rootViewController];
    }
    NSInteger guard = 0;
    while (stack.count && guard++ < 400) {
        UIViewController *vc = stack.firstObject;
        [stack removeObjectAtIndex:0];
        if (JBSWXClassLooksOfflinePay([vc class])) return vc;
        if (vc.presentedViewController) [stack addObject:vc.presentedViewController];
        if ([vc isKindOfClass:UINavigationController.class]) {
            [stack addObjectsFromArray:((UINavigationController *)vc).viewControllers];
        }
        [stack addObjectsFromArray:vc.childViewControllers];
    }
    return nil;
}

#pragma mark - 找收付款逻辑对象

static id JBSWXMainLogic(UIViewController *vc) {
    if (!vc) return nil;
    /* ① 先按 ivar 名里带 mainlogic 找：微信各版本这个属性名变过两三次，
     *    但都离不开 mainlogic 这个词 */
    unsigned int n = 0;
    Ivar *ivars = class_copyIvarList([vc class], &n);
    id found = nil;
    for (unsigned int i = 0; i < n && !found; i++) {
        const char *name = ivar_getName(ivars[i]);
        if (!name) continue;
        NSString *s = [[NSString stringWithUTF8String:name] lowercaseString];
        if (![s containsString:@"mainlogic"]) continue;
        @try {
            id o = object_getIvar(vc, ivars[i]);
            if (o) found = o;
        } @catch (__unused id e) { }
    }
    if (ivars) free(ivars);
    if (found) return found;

    /* ② 再试常见 getter */
    for (NSString *g in @[@"mOfflinePayMainLogic", @"offlinePayMainLogic", @"mainLogic"]) {
        SEL sel = NSSelectorFromString(g);
        if (![vc respondsToSelector:sel]) continue;
        @try {
            id o = ((id (*)(id, SEL))objc_msgSend)(vc, sel);
            if (o) return o;
        } @catch (__unused id e) { }
    }
    return nil;
}

#pragma mark - 触发「收款」

/* 只在 logic 自己的类链上找，不碰父类，避免误触 UIView 的同名方法 */
static BOOL JBSWXFireReceive(id logic) {
    if (!logic) return NO;
    Class cls = [logic class];
    while (cls && cls != NSObject.class) {
        unsigned int n = 0;
        Method *ms = class_copyMethodList(cls, &n);
        for (unsigned int i = 0; i < n; i++) {
            NSString *name = NSStringFromSelector(method_getName(ms[i])).lowercaseString;
            if (![name containsString:@"receive"] || ![name containsString:@"money"]) continue;
            if (method_getNumberOfArguments(ms[i]) != 2) continue;   /* 无参 */
            SEL sel = method_getName(ms[i]);
            @try {
                ((void (*)(id, SEL))objc_msgSend)(logic, sel);
                if (ms) free(ms);
                JBSWXLog(@"已触发 -%@", NSStringFromSelector(sel));
                return YES;
            } @catch (__unused id e) { }
        }
        if (ms) free(ms);
        cls = class_getSuperclass(cls);
    }
    SEL fallback = NSSelectorFromString(@"ReceiveClickLogic");
    if ([logic respondsToSelector:fallback]) {
        @try {
            ((void (*)(id, SEL))objc_msgSend)(logic, fallback);
            JBSWXLog(@"已退一档触发 ReceiveClickLogic");
            return YES;
        } @catch (__unused id e) { }
    }
    return NO;
}

#pragma mark - 主流程

static void JBSWXOpenOfflinePayPage(void) {
    NSURL *url = [NSURL URLWithString:@"weixin://dl/offlinepay"];
    if (!url) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
        JBSWXLog(@"已在微信内打开收付款页");
    });
}

/* 收付款页是异步起的，轮询若干次找 VC；找到就点收款 */
static void JBSWXPollAndFire(void) {
    static const NSInteger kTries = 14;
    static const double kStep = 0.25;
    for (NSInteger i = 0; i < kTries; i++) {
        int64_t when = (int64_t)((0.35 + kStep * (double)i) * (double)NSEC_PER_SEC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, when), dispatch_get_main_queue(), ^{
            UIViewController *vc = JBSWXFindOfflinePayVC();
            if (!vc) return;
            id logic = JBSWXMainLogic(vc);
            if (!logic) {
                JBSWXLog(@"找到收付款页但没找到 logic，停在收付款页");
                return;
            }
            if (JBSWXFireReceive(logic)) {
                JBSWXLog(@"收款码已直达");
            } else {
                JBSWXLog(@"logic 上没找到收款点击方法，停在收付款页");
            }
        });
    }
}

/* 冷启动/热启动都走这条：先确保自己在收付款页，再点收款 */
static void JBSWXRunReceiveFlow(BOOL needOpenPage) {
    if (needOpenPage) JBSWXOpenOfflinePayPage();
    JBSWXPollAndFire();
}

#pragma mark - 通知与启动

static void JBSWXOnNotify(CFNotificationCenterRef center, void *observer, CFStringRef name,
                          const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        CFPreferencesSetAppValue((__bridge CFStringRef)kJBSWXPendingKey, NULL,
                                 (__bridge CFStringRef)kJBSWXDomain);
        JBSWXLog(@"收到收款码请求");
        /* 通知到达说明微信已经在跑，把前台拉起来再点 */
        JBSWXRunReceiveFlow(YES);
    });
}

/* 冷启动兜底：SpringBoard 先投递请求再拉微信时，通知会丢；
 * dylib 起来时看 5 秒内有没有待处理请求。 */
static void JBSWXCheckPending(void) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue(
        (__bridge CFStringRef)kJBSWXPendingKey, (__bridge CFStringRef)kJBSWXDomain);
    double stamp = [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0;
    if (stamp <= 0) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)kJBSWXPendingKey, NULL,
                             (__bridge CFStringRef)kJBSWXDomain);
    double now = NSDate.date.timeIntervalSince1970;
    if (now - stamp > 6.0) {
        JBSWXLog(@"待处理请求已过期（%.1fs）", now - stamp);
        return;
    }
    JBSWXLog(@"冷启动发现待处理收款码请求");
    /* 冷启动时人已经落到微信里了，但大概率还在首页 —— 主动开收付款页 */
    JBSWXRunReceiveFlow(YES);
}

__attribute__((constructor)) static void JBSWXLoad(void) {
    @autoreleasepool {
        NSString *bid = NSBundle.mainBundle.bundleIdentifier;
        if (![bid isEqualToString:@"com.tencent.xin"]) return;   /* 只认微信 */
        JBSWXLog(@"载入 微信 %@", [[NSBundle mainBundle]
                                    objectForInfoDictionaryKey:@"CFBundleVersion"]);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, JBSWXOnNotify,
                                        (__bridge CFStringRef)kJBSWXNotify, NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        /* 等微信自己把窗口搭起来再看待处理请求 */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ JBSWXCheckPending(); });
    }
}

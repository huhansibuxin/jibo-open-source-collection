#import "JBSQuick.h"
#import "JBSQuickController.h"
#import "JBSClipStore.h"
#import <CoreFoundation/CoreFoundation.h>
#import <sys/sysctl.h>

/* 赞助解锁：未授权时主 dylib 不注册通知、不挂短柄与面板。 */
extern BOOL JBSLicenseIsUnlocked(void);

/* 偏好变更：Darwin 通知从设置页发过来，立刻重读并重排。 */
static void prefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                         const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        JBSQuickLog(@"收到偏好变更通知");
        [[JBSQuickController shared] reloadPreferences];
    });
}

/* 解锁后重建一次：锁屏时窗口会被系统拆掉，不解锁不重建的话
 * 用户解锁回来就发现短柄不见了。这是 JiboSplit 0.8.9 的实机反馈。 */
static void lockStateChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                             const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[JBSQuickController shared] handleLockStateChanged];
    });
}

/* 设置页"立即呼出"按钮走这条通知。 */
static void openNow(CFNotificationCenterRef center, void *observer, CFStringRef name,
                    const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[JBSQuickController shared] presentRingFromHandle];
    });
}

__attribute__((constructor)) static void JBSQuickLoad(void) {
    @autoreleasepool {
        /* 只在 SpringBoard 里跑。别的进程加载到这份 dylib 必须直接退出，
         * 否则会在 App 里建窗口，表现是"App 里莫名多一根短柄"。 */
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
        if (![bundle isEqualToString:@"com.apple.springboard"]) return;

        /* 赞助门控：未填有效解锁码，核心功能一律不挂载。
         * 解锁在设置页填码后写偏好，需 respring 一次本 dylib 才会重新读到。 */
        if (!JBSLicenseIsUnlocked()) {
            JBSQuickLog(@"=== 季伯快捷未授权：跳过挂载（等待激活码） ===");
            return;
        }

        JBSQuickLog(@"=== 季伯快捷 %@ 载入 ===", JBSPluginVersion());

        /* 立刻（不等 3 秒后的 install）注册 dyld 镜像回调：
         * 录屏入口 RPDaemonProxyHook 的实例是 SpringBoard 启动时自己 new 的，
         * 换 IMP 必须赶在它创建之前。 */
        JBSInstallRecordingHookCapture();

        CFNotificationCenterRef darwin = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(darwin, NULL, prefsChanged,
                                        (__bridge CFStringRef)kJBSQuickPrefsChanged,
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(darwin, NULL, lockStateChanged,
                                        CFSTR("com.apple.springboard.lockstate"),
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(darwin, NULL, lockStateChanged,
                                        CFSTR("com.apple.springboard.lockcomplete"),
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(darwin, NULL, openNow,
                                        CFSTR("com.jiboteng.quick/open"),
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

        /* 不能立刻 install：constructor 阶段 SpringBoard 还没建完 scene，
         * 此时 initWithWindowScene: 拿不到任何前台 scene（返回 nil），
         * 窗口建了也不会显示 —— 这正是 JiboSplit 早期"短柄彻底消失"的原因。
         * 延迟 3 秒，通常 SpringBoard 首帧已经上屏。
         * 再在 8 秒补一次，兜住冷启动特别慢的机型。 */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            char machine[64] = {0};
            size_t len = sizeof(machine);
            sysctlbyname("hw.machine", machine, &len, NULL, 0);
            CGSize screen = UIScreen.mainScreen.bounds.size;
            JBSQuickLog(@"机型=%s iOS=%@ 屏=%.0fx%.0f@%.1fx scene=%lu",
                        machine, UIDevice.currentDevice.systemVersion,
                        screen.width, screen.height, UIScreen.mainScreen.scale,
                        (unsigned long)UIApplication.sharedApplication.connectedScenes.count);
            [[JBSQuickController shared] install];
            /* 更新内容不放桌面弹了：SpringBoard 里往 rootViewController 上
             * present 的 alert 会被插件自己的全屏短柄窗口（level 100）吃掉点击，
             * 真机表现是"弹窗关不掉"。改到设置页打开时弹（Prefs.m）。 */
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            /* 3 秒那次如果没找到 scene，8 秒这次必须重新排一次短柄。
             * 注意不能只调 install —— 它内部有幂等守卫，第二次会直接 return。 */
            [[JBSQuickController shared] refreshHandle];
            [[JBSQuickController shared] install];
        });
    }
}
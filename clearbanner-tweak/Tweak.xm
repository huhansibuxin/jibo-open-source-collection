#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// 诊断日志：真机可通过 Console / sysdiag 观察；不需要可改成空宏
#define CBLog(fmt, ...) NSLog(@"[ClearBanner] " fmt, ##__VA_ARGS__)

#pragma mark - 运行时工具

// 从候选类 + 候选单例选择器中拿到实例，任一命中即返回
static id CBSingleton(NSArray<NSString *> *classNames, NSArray<NSString *> *selectors) {
    for (NSString *cn in classNames) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        for (NSString *ss in selectors) {
            SEL sel = NSSelectorFromString(ss);
            if (sel && [c respondsToSelector:sel]) {
                id inst = [c performSelector:sel];
                if (inst) return inst;
            }
        }
    }
    return nil;
}

// 对目标对象依次尝试候选的“无参”方法，命中即调用并返回 YES
static BOOL CBTry(NSArray *objects, NSArray<NSString *> *selectors) {
    for (id obj in objects) {
        if (!obj) continue;
        for (NSString *m in selectors) {
            SEL sel = NSSelectorFromString(m);
            if (sel && [obj respondsToSelector:sel]) {
                [obj performSelector:sel];
                CBLog(@"cleared via %@ -> %@", NSStringFromClass([obj class]), m);
                return YES;
            }
        }
    }
    return NO;
}

#pragma mark - 清屏核心

static void CBClearAll(void) {
    BOOL cleared = NO;

    // 1) 通知中心控制器：清掉锁屏 / 通知中心的历史通知
    id nc = CBSingleton(
        @[@"SBNotificationCenterController", @"SBNCNotificationCenter",
          @"NCNotificationCenter", @"SBNotificationCenterViewController"],
        @[@"sharedInstance", @"sharedController", @"sharedCenter", @"sharedDispatcher"]
    );
    cleared = CBTry(@[nc], @[
        @"clearAllNotifications", @"_clearAllNotifications",
        @"removeAllNotifications", @"clearAll"
    ]);

    // 2) iOS 15+ 通知分发器：某些版本清屏入口在这里
    if (!cleared) {
        id dispatcher = CBSingleton(
            @[@"NCNotificationDispatcher", @"SBNCNotificationDispatcher",
              @"SBNotificationCenterDispatcher"],
            @[@"sharedDispatcher", @"sharedInstance"]
        );
        cleared = CBTry(@[dispatcher], @[
            @"clearAllNotifications", @"removeAllNotifications", @"clearAll"
        ]);
    }

    // 3) 横幅控制器：清掉当前正在顶部弹出的横幅（与历史列表分开）
    id banner = CBSingleton(
        @[@"SBBannerController", @"SBBulletinBannerController"],
        @[@"sharedInstance", @"sharedBannerController", @"sharedController"]
    );
    CBTry(@[banner], @[@"_dismissBanner", @"dismissBanner", @"clearAllBanners"]);

    if (!cleared) {
        CBLog(@"warning: no clear selector matched on this iOS build");
    }
}

#pragma mark - Hook 锁屏底部按钮（手电筒 / 相机）

// 说明：iOS 15.0 - 17.3.1 之间内部 SEL 有差异，这里同时覆盖常见候选名。
// 命中任一即执行清屏，并且“不调用 %orig”——真正把按钮替换为清屏键。
%hook SBLockScreenViewController

- (void)flashLightButtonTapped:(id)sender {
    CBLog(@"torch tapped (flashLightButtonTapped:)");
    CBClearAll();
}
- (void)flashlightButtonTapped:(id)sender {
    CBLog(@"torch tapped (flashlightButtonTapped:)");
    CBClearAll();
}
- (void)torchButtonTapped:(id)sender {
    CBLog(@"torch tapped (torchButtonTapped:)");
    CBClearAll();
}
- (void)cameraButtonTapped:(id)sender {
    CBLog(@"camera tapped (cameraButtonTapped:)");
    CBClearAll();
}
- (void)_cameraButtonTapped:(id)sender {
    CBLog(@"camera tapped (_cameraButtonTapped:)");
    CBClearAll();
}

%end

%ctor {
    CBLog(@"一键清屏 loaded — target SpringBoard, scheme roothide, min iOS 15.0");
}

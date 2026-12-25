#import <UIKit/UIKit.h>
#import "Glass/WXTheme.h"
#import "Glass/WXGlassView.h"
#import "Glass/WXDiag.h"

%ctor {
    @autoreleasepool {
        // 1) 最早期诊断：只要 dylib 被加载，这里就会留下证据（不依赖主题/玻璃代码）
        [[WXDiag shared] boot];
        [[WXDiag shared] log:@"ctor entered"];

        // 2) 主题偏好
        WXTheme *theme = [WXTheme shared];
        [[WXDiag shared] log:@"theme ready enabled=%d blur=%.1f sat=%.2f",
            theme.enabled, theme.blurRadius, theme.saturation];

        // 3) 进入前台：显示诊断条 + 刷新玻璃
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *notification) {
            @try {
                [[WXDiag shared] showOverlay];
                [[WXTheme shared] reload];
                [WXGlassView refreshAll];
            } @catch (NSException *exception) {
                [[WXDiag shared] log:@"active handler error: %@", exception.reason];
            }
        }];

        // 4) 偏好变更 Darwin 通知后的内部刷新
        [[NSNotificationCenter defaultCenter] addObserverForName:@"WXThemeDidReload"
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *notification) {
            @try {
                [WXGlassView refreshAll];
            } @catch (__unused NSException *exception) {}
        }];

        [[WXDiag shared] log:@"ctor finished, observers registered"];
    }
}

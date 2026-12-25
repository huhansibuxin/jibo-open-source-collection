// 屏蔽强更弹窗
#import <Foundation/Foundation.h>
#import "JBPrefs.h"

@interface SSForceUpdateManager : NSObject
- (BOOL)shouldShowForceUpdateAlert;
- (BOOL)private_shouldShowForceUpdateView;
- (BOOL)alertViewShouldShow;
@end

static BOOL JBNoUpdate(void) { return [JBPrefs boolKey:"JBNoUpdateAlert" default:YES]; }

%hook SSForceUpdateManager
- (BOOL)shouldShowForceUpdateAlert {
    if (JBNoUpdate()) {
        return NO;
    }
    return %orig;
}
- (BOOL)private_shouldShowForceUpdateView {
    if (JBNoUpdate()) {
        return NO;
    }
    return %orig;
}
- (BOOL)alertViewShouldShow {
    if (JBNoUpdate()) {
        return NO;
    }
    return %orig;
}
%end

%ctor {
    NSLog(@"[红果增强] 更新弹窗模块 屏蔽=%d 类=%d", (int)JBNoUpdate(),
          objc_getClass("SSForceUpdateManager") != NULL);
}

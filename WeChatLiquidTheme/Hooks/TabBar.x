#import <UIKit/UIKit.h>
#import "../Glass/WXGlassView.h"
#import "../Glass/WXTheme.h"
#import "../Glass/WXDiag.h"

%hook UITabBar

- (void)layoutSubviews {
    %orig;
    @try {
        [[WXDiag shared] noteTabBarHit];
        [WXGlassView applyToHost:self cornerRadius:0.0];
        [[WXDiag shared] dumpBarHierarchy:self kind:@"TabBar"];
    } @catch (NSException *exception) {
        [[WXTheme shared] log:@"TabBar layout error: %@", exception.reason];
    }
}

%end

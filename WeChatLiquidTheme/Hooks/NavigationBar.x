#import <UIKit/UIKit.h>
#import "../Glass/WXGlassView.h"
#import "../Glass/WXTheme.h"
#import "../Glass/WXDiag.h"

%hook UINavigationBar

- (void)layoutSubviews {
    %orig;
    @try {
        [[WXDiag shared] noteNavBarHit];
        [WXGlassView applyToHost:self cornerRadius:0.0];
        [[WXDiag shared] dumpBarHierarchy:self kind:@"NavBar"];
    } @catch (NSException *exception) {
        [[WXTheme shared] log:@"NavigationBar layout error: %@", exception.reason];
    }
}

%end

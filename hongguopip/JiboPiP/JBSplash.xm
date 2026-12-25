// 去开屏广告 + 禁摇一摇跳转
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "JBPrefs.h"

@interface BDASplashManager : NSObject
- (BOOL)shouldShowSplashAccordingToUDPAndPreloadData;
@end

@interface SSReadingAdSplashService : NSObject
- (BOOL)shouldShowSplashAd;
- (BOOL)shouldShowSplashAtHotLaunch;
@end

@interface BDASplashMotionManager : NSObject
- (void)startDetectMotionWithDelegate:(id)d;
- (void)stopDetectMotionWithDelegate:(id)d;
@end

static BOOL JBAdsOn(void) { return [JBPrefs boolKey:"JBNoSplashAd" default:YES]; }
static BOOL JBShakeOff(void) { return [JBPrefs boolKey:"JBNoShakeAd" default:YES]; }

%hook BDASplashManager
- (BOOL)shouldShowSplashAccordingToUDPAndPreloadData {
    if (JBAdsOn()) {
        return NO;
    }
    return %orig;
}
%end

%hook SSReadingAdSplashService
- (BOOL)shouldShowSplashAd {
    if (JBAdsOn()) {
        return NO;
    }
    return %orig;
}
- (BOOL)shouldShowSplashAtHotLaunch {
    if (JBAdsOn()) {
        return NO;
    }
    return %orig;
}
%end

%hook BDASplashMotionManager
- (void)startDetectMotionWithDelegate:(id)d {
    %orig(d);
    if (JBShakeOff()) {
        [(BDASplashMotionManager *)self stopDetectMotionWithDelegate:d];
    }
}
%end

%ctor {
    NSLog(@"[红果增强] 开屏模块 关闭广告=%d 关闭摇一摇=%d 类=%d/%d/%d", (int)JBAdsOn(), (int)JBShakeOff(),
          objc_getClass("BDASplashManager") != NULL,
          objc_getClass("SSReadingAdSplashService") != NULL,
          objc_getClass("BDASplashMotionManager") != NULL);
}

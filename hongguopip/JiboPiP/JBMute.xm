// 默认静音：真正作用于播放引擎的静音层（FQVPlayerMuteManager / FQVShortVideoLandingMuteManager）
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "JBPrefs.h"

@interface SSShortVideoSettingsManager : NSObject
- (BOOL)defaultMuteUserValue;
- (BOOL)landingMuteSwitchOn;
@end
@interface FQVShortVideoListConfig : NSObject
- (BOOL)isMuted;
@end
@interface SSShortVideoOpenParams : NSObject
- (BOOL)isMuted;
@end
@interface FQVPlayerMuteManager : NSObject
- (BOOL)muted;
- (void)setMuted:(BOOL)muted;
@end
@interface FQVShortVideoLandingMuteManager : NSObject
- (BOOL)muted;
- (void)setMuted:(BOOL)muted;
@end

static BOOL JBMuteOn(void) { return [JBPrefs boolKey:"JBDefaultMute" default:NO]; }

// 每个管理器只强制一次，之后用户手动开声音不再被抢回
static void JBForceOnce(id mgr, NSString *sel) {
    static NSMutableSet *doneSet;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ doneSet = [NSMutableSet set]; });
    NSString *k = [NSString stringWithFormat:@"%@-%p", sel, mgr];
    if ([doneSet containsObject:k]) return;
    [doneSet addObject:k];
    if ([mgr respondsToSelector:NSSelectorFromString(sel)]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [mgr performSelector:NSSelectorFromString(sel) withObject:@YES];
#pragma clang diagnostic pop
        NSLog(@"[红果增强] 已对 %@ 强制静音", NSStringFromClass([mgr class]));
    }
}

%hook FQVPlayerMuteManager
- (BOOL)muted {
    if (JBMuteOn()) { JBForceOnce(self, @"setMuted:"); return YES; }
    return %orig;
}
- (void)setMuted:(BOOL)m {
    if (JBMuteOn() && !m) { NSLog(@"[红果增强] 播放器要取消静音，按默认静音设置改回"); %orig(YES); return; }
    %orig;
}
%end

%hook FQVShortVideoLandingMuteManager
- (BOOL)muted {
    if (JBMuteOn()) return YES;
    return %orig;
}
- (void)setMuted:(BOOL)m {
    if (JBMuteOn() && !m) { %orig(YES); return; }
    %orig;
}
%end

%hook SSShortVideoSettingsManager
- (BOOL)defaultMuteUserValue { if (JBMuteOn()) return YES; return %orig; }
- (BOOL)landingMuteSwitchOn { if (JBMuteOn()) return YES; return %orig; }
%end

%hook FQVShortVideoListConfig
- (BOOL)isMuted { if (JBMuteOn()) return YES; return %orig; }
%end

%hook SSShortVideoOpenParams
- (BOOL)isMuted { if (JBMuteOn()) return YES; return %orig; }
%end

%ctor {
    NSLog(@"[红果增强] 静音模块加载 开关=%d 类存在 FQVPlayerMuteManager=%d Landing=%d Settings=%d",
          (int)JBMuteOn(),
          objc_getClass("FQVPlayerMuteManager") != NULL,
          objc_getClass("FQVShortVideoLandingMuteManager") != NULL,
          objc_getClass("SSShortVideoSettingsManager") != NULL);
}

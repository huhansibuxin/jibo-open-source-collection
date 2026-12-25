// 默认关闭弹幕（纯读取拦截，不改红果账号设置）
#import <Foundation/Foundation.h>
#import "JBPrefs.h"

@interface SSVideoDanmakuService : NSObject
- (BOOL)isDanmakuEnabled;
- (BOOL)isClearScreenDanmakuEnabled;
@end

@interface FQCShortVideoDanmakuDynamicConfig : NSObject
- (NSInteger)danmakuSwitchDefaultOpen;
@end

static BOOL JBDanmuOff(void) { return [JBPrefs boolKey:"JBDanmakuOff" default:NO]; }

%hook SSVideoDanmakuService

- (BOOL)isDanmakuEnabled {
    if (JBDanmuOff()) {
        return NO;
    }
    return %orig;
}

- (BOOL)isClearScreenDanmakuEnabled {
    if (JBDanmuOff()) {
        return NO;
    }
    return %orig;
}

%end

%hook FQCShortVideoDanmakuDynamicConfig

- (NSInteger)danmakuSwitchDefaultOpen {
    if (JBDanmuOff()) {
        return 0;
    }
    return %orig;
}

%end

%ctor {
    NSLog(@"[红果增强] 弹幕模块 默认关=%d 类=%d/%d", (int)JBDanmuOff(),
          objc_getClass("SSVideoDanmakuService") != NULL,
          objc_getClass("FQCShortVideoDanmakuDynamicConfig") != NULL);
}

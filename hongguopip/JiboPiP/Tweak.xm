// 红果增强 —— 注入入口与自检

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <unistd.h>

static void JBCheck(NSString *cls, NSString *note) {
    Class c = objc_getClass(cls.UTF8String);
    NSLog(@"[红果增强][自检] %@ = %@  %@", cls, c ? @"有" : @"无", note ?: @"");
}

%ctor {
    NSLog(@"[红果增强] dylib 已注入红果进程 pid=%d", (int)getpid());
    JBCheck(@"BDASplashManager", @"开屏广告");
    JBCheck(@"SSReadingAdSplashService", @"开屏广告2");
    JBCheck(@"SSForceUpdateManager", @"强更弹窗");
    JBCheck(@"FQVPlayerMuteManager", @"播放器静音");
    JBCheck(@"FQVShortVideoLandingMuteManager", @"落地静音");
    JBCheck(@"SSVideoDanmakuService", @"弹幕");
    JBCheck(@"FQCShortVideoDanmakuDynamicConfig", @"弹幕默认");
    JBCheck(@"FQVPictureInPictureManager", @"画中画");
    JBCheck(@"DTFCustomAlertView", @"风控弹窗(自定义卡片)");
}

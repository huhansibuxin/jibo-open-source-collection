#import <Foundation/Foundation.h>
#import <unistd.h>
#import "JBDIslandController.h"
#import "JBDPrefs.h"
#import <objc/runtime.h>

extern void JBDInstallPrefsClass(void);

/// 横幅通知入口：每个要弹 banner 的通知都会先问一次 canReceive，用来抓 App 图标与内容
@interface SBNotificationBannerDestination : NSObject
- (BOOL)canReceiveNotificationRequest:(id)request;
@end

%hook SBNotificationBannerDestination
- (BOOL)canReceiveNotificationRequest:(id)request {
    BOOL showInIsland = NO;
    @try {
        showInIsland = [JBDPrefs boolForKey:kJBDEnabled default:YES] &&
                       [JBDPrefs boolForKey:kJBDMsgOn default:YES];
        [[JBDIslandController shared] handleNotificationRequest:request];
    } @catch (NSException *e) {}
    if (showInIsland) {
        // 照常接收（保留提示音），随后把横幅窗口藏掉，只留岛
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[JBDIslandController shared] hideBannerWindows];
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[JBDIslandController shared] restoreBannerWindows];
        });
    }
    return %orig;
}
%end

static void JBDMarkLoaded(void) {
    NSString *line = [NSString stringWithFormat:@"ctor loaded pid=%d %@\n", getpid(), [NSDate date]];
    for (NSString *p in @[@"/var/mobile/Documents/JiBoDao.log",
                         @"/var/mobile/Library/Preferences/JiBoDao.log",
                         @"/tmp/JiBoDao.log"]) {
        [line writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
}

static NSString *JBDGuardPath(void) {
    return @"/var/mobile/Documents/JiBoDao.guard";
}

static void JBDLogLine(NSString *msg) {
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
    for (NSString *p in @[@"/var/mobile/Documents/JiBoDao.log",
                         @"/var/mobile/Library/Preferences/JiBoDao.log",
                         @"/tmp/JiBoDao.log"]) {
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:p];
        if (!fh) { [d writeToFile:p atomically:YES]; }
        else { @try { [fh seekToEndOfFile]; [fh writeData:d]; [fh closeFile]; } @catch (NSException *e) {} }
    }
}

%ctor {
    @autoreleasepool {
        @try {
            NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
            if ([bid isEqualToString:@"com.apple.Preferences"]) {
                JBDInstallPrefsClass();
                return;
            }

            // 崩溃看门狗：上次若在启动阶段崩了，本次直接不启用，避免再次进安全模式
            if ([[NSFileManager defaultManager] fileExistsAtPath:JBDGuardPath()]) {
                [[NSFileManager defaultManager] removeItemAtPath:JBDGuardPath() error:NULL];
                JBDLogLine(@"guard hit: previous launch crashed, skip start this launch");
                return;
            }
            [@"1" writeToFile:JBDGuardPath() atomically:YES encoding:NSUTF8StringEncoding error:NULL];

            JBDMarkLoaded();

            // 延迟到 SpringBoard 启动完成后初始化，避开早期窗口/场景尚未就绪
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @try {
                    [[JBDIslandController shared] start];
                } @catch (NSException *e) {
                    JBDLogLine([NSString stringWithFormat:@"start exception: %@", e.reason]);
                    return;
                }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [[NSFileManager defaultManager] removeItemAtPath:JBDGuardPath() error:NULL];
                    JBDLogLine(@"start ok, guard cleared");
                });
            });
        } @catch (NSException *e) {
            // 任何异常都不让 SpringBoard 崩
            JBDLogLine([NSString stringWithFormat:@"ctor exception: %@", e.reason]);
        }
    }
}

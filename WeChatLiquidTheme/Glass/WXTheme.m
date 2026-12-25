#import "WXTheme.h"
#import <objc/runtime.h>

NSString *const WXPrefsDomain = @"com.jiboteng.wechatliquidtheme";
NSString *const WXPrefsReloadNotification = @"com.jiboteng.wechatliquidtheme/Reload";

static BOOL WXBoolPref(NSString *key, BOOL defaultValue) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)WXPrefsDomain);
    if (!value) return defaultValue;
    id obj = CFBridgingRelease(value);
    if ([obj respondsToSelector:@selector(boolValue)]) return [obj boolValue];
    return defaultValue;
}

static CGFloat WXDoublePref(NSString *key, CGFloat defaultValue) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)WXPrefsDomain);
    if (!value) return defaultValue;
    id obj = CFBridgingRelease(value);
    if ([obj respondsToSelector:@selector(doubleValue)]) return [obj doubleValue];
    return defaultValue;
}

static void WXDarwinReload(CFNotificationCenterRef center, void *observer,
                           CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[WXTheme shared] reload];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"WXThemeDidReload" object:nil];
    });
}

@interface WXTheme ()
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) CGFloat blurRadius;
@property (nonatomic, assign) CGFloat saturation;
@property (nonatomic, assign) CGFloat contrast;
@property (nonatomic, assign) CGFloat specularOpacity;
@property (nonatomic, assign) CGFloat tintAlphaLight;
@property (nonatomic, assign) CGFloat tintAlphaDark;
@end

@implementation WXTheme

+ (WXTheme *)shared {
    static WXTheme *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[WXTheme alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _tintAlphaLight = 0.20;
        _tintAlphaDark = 0.30;
        [self reload];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(reload)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];

        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                       (__bridge const void *)self,
                                       WXDarwinReload,
                                       (__bridge CFStringRef)WXPrefsReloadNotification,
                                       NULL,
                                       CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                           (__bridge const void *)self);
}

- (void)reload {
    _enabled = WXBoolPref(@"Enabled", YES);
    _blurRadius = MAX(0.0, MIN(60.0, WXDoublePref(@"BlurRadius", 22.0)));
    _saturation = MAX(1.0, MIN(2.5, WXDoublePref(@"Saturation", 1.6)));
    _contrast = MAX(1.0, MIN(1.5, WXDoublePref(@"Contrast", 1.05)));
    _specularOpacity = MAX(0.0, MIN(1.0, WXDoublePref(@"SpecularOpacity", 0.55)));
}

- (void)log:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"[WXLiquid] %@", message);

    @try {
        NSString *dir = @"/var/mobile/Library/Logs";
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        NSString *path = [dir stringByAppendingPathComponent:@"WeChatLiquidTheme.log"];
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], message];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        if (handle) {
            [handle seekToEndOfFile];
            [handle writeData:data];
            [handle closeFile];
        } else {
            [data writeToFile:path atomically:YES];
        }
    } @catch (__unused NSException *exception) {}
}

@end

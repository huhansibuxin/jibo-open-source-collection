#import "JBDPrefs.h"
#import <UIKit/UIKit.h>

NSString *const kJBDSuite     = @"com.jiboteng.jibodao";
NSString *const kJBDEnabled   = @"JBDEnabled";
NSString *const kJBDMusicOn   = @"JBDMusicOn";
NSString *const kJBDBlockBanner = @"JBDBlockBanner";
NSString *const kJBDMsgOn     = @"JBDMsgOn";
NSString *const kJBDTextColor = @"JBDTextColor";
NSString *const kJBDWidth     = @"JBDWidth";
NSString *const kJBDHeight    = @"JBDHeight";

@implementation JBDPrefs

+ (NSUserDefaults *)suite {
    static NSUserDefaults *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        d = [[NSUserDefaults alloc] initWithSuiteName:kJBDSuite];
    });
    // 设置 App 是另一个进程写的，每次读之前同步一下，滑块才能“实时刷新”
    [d synchronize];
    return d;
}

+ (BOOL)boolForKey:(NSString *)key default:(BOOL)fallback {
    NSUserDefaults *d = [self suite];
    id v = [d objectForKey:key];
    return v ? [d boolForKey:key] : fallback;
}

+ (NSInteger)intForKey:(NSString *)key default:(NSInteger)fallback {
    NSUserDefaults *d = [self suite];
    id v = [d objectForKey:key];
    return v ? [d integerForKey:key] : fallback;
}

+ (NSString *)stringForKey:(NSString *)key default:(NSString *)fallback {
    NSString *s = [[self suite] stringForKey:key];
    return s.length ? s : fallback;
}

+ (UIColor *)colorFromHex:(NSString *)hex {
    if (hex.length == 0) return [UIColor whiteColor];
    NSString *s = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length == 3) {
        unichar c0 = [s characterAtIndex:0];
        unichar c1 = [s characterAtIndex:1];
        unichar c2 = [s characterAtIndex:2];
        s = [NSString stringWithFormat:@"%C%C%C%C%C%C", c0, c0, c1, c1, c2, c2];
    }
    if (s.length != 6 && s.length != 8) return [UIColor whiteColor];
    unsigned long long value = 0;
    if (![[NSScanner scannerWithString:s] scanHexLongLong:&value]) return [UIColor whiteColor];
    CGFloat a = 1.0, r = 0, g = 0, b = 0;
    if (s.length == 8) {
        a = ((value >> 24) & 0xFF) / 255.0;
        r = ((value >> 16) & 0xFF) / 255.0;
        g = ((value >> 8) & 0xFF) / 255.0;
        b = (value & 0xFF) / 255.0;
    } else {
        r = ((value >> 16) & 0xFF) / 255.0;
        g = ((value >> 8) & 0xFF) / 255.0;
        b = (value & 0xFF) / 255.0;
    }
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

@end

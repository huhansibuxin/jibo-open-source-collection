#import "JBPrefs.h"
#import <pthread.h>

const char *kJBSuiteName = "com.jiboteng.hongguopip";
const char *kJBPrefsChanged = "com.jiboteng.hongguopip/reload";

const char *kJBEnabled          = "JBEnabled";
const char *kJBShowBall         = "JBShowBall";
const char *kJBBallSize         = "JBBallSize";
const char *kJBBallAlpha        = "JBBallAlpha";
const char *kJBEdgeSide         = "JBEdgeSide";
const char *kJBBallY            = "JBBallY";
const char *kJBSnapEdge         = "JBSnapEdge";
const char *kJBFreeX            = "JBFreeX";
const char *kJBFreeY            = "JBFreeY";

const char *kJBTapAction        = "JBTapAction";
const char *kJBAspect           = "JBAspect";
const char *kJBWindowScale      = "JBWindowScale";
const char *kJBAutoOnBackground = "JBAutoOnBackground";
const char *kJBDoubleTap        = "JBDoubleTap";
const char *kJBShowRing         = "JBShowRing";
const char *kJBLogEnabled       = "JBLogEnabled";

const char *kJBQuietMode        = "JBQuietMode";
const char *kJBWindowMode       = "JBWindowMode";
const char *kJBWinRect          = "JBWinRect";

const char *kJBTheme            = "JBTheme";
const char *kJBBallText         = "JBBallText";
const char *kJBIdleFade         = "JBIdleFade";

const char *kJBRememberMute     = "JBRememberMute";
const char *kJBLastMuted        = "JBLastMuted";
const char *kJBRememberRate     = "JBRememberRate";
const char *kJBLastRate         = "JBLastRate";
const char *kJBSkipIntro        = "JBSkipIntro";
const char *kJBSkipOutro        = "JBSkipOutro";

static NSDictionary *gSnapshot = nil;
static NSString *gDiag = nil;
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;

@implementation JBPrefs

+ (NSUserDefaults *)defaults {
    static NSUserDefaults *defs = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defs = [[NSUserDefaults alloc] initWithSuiteName:[NSString stringWithUTF8String:kJBSuiteName]];
        if (!defs) defs = [NSUserDefaults standardUserDefaults];
    });
    return defs;
}

/// 直接读 .plist 兜底（沙盒里 CFPreferences 可能被重定向到 App 自己的容器）
static void JBMergePlist(NSMutableDictionary *dst, NSString *path) {
    if (path.length == 0) return;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
    if (![d isKindOfClass:[NSDictionary class]]) return;
    for (NSString *k in d) {
        if (!dst[k]) dst[k] = d[k];
    }
}

+ (NSDictionary *)snapshot {
    pthread_mutex_lock(&gLock);
    if (gSnapshot) {
        NSDictionary *r = gSnapshot;
        pthread_mutex_unlock(&gLock);
        return r;
    }
    pthread_mutex_unlock(&gLock);

    NSString *domain = [NSString stringWithUTF8String:kJBSuiteName];
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSMutableArray *notes = [NSMutableArray array];

    // 1) CFPreferences 各种 user/host 组合
    NSArray *users = @[(__bridge id)kCFPreferencesAnyUser, (__bridge id)kCFPreferencesCurrentUser];
    NSArray *hosts = @[(__bridge id)kCFPreferencesAnyHost, (__bridge id)kCFPreferencesCurrentHost];
    for (id u in users) {
        for (id h in hosts) {
            @try {
                CFStringRef d = (__bridge CFStringRef)domain;
                CFArrayRef keys = CFPreferencesCopyKeyList(d, (__bridge CFStringRef)u, (__bridge CFStringRef)h);
                if (!keys) continue;
                CFDictionaryRef dict = CFPreferencesCopyMultiple(keys, d, (__bridge CFStringRef)u, (__bridge CFStringRef)h);
                if (dict) {
                    NSDictionary *nd = (__bridge NSDictionary *)dict;
                    [notes addObject:[NSString stringWithFormat:@"cf(%@/%@)=%lu", u == (__bridge id)kCFPreferencesAnyUser ? @"anyUser" : @"curUser",
                                      h == (__bridge id)kCFPreferencesAnyHost ? @"anyHost" : @"curHost", (unsigned long)nd.count]];
                    for (NSString *k in nd) {
                        if (!m[k]) m[k] = nd[k];
                    }
                    CFRelease(dict);
                }
                CFRelease(keys);
            } @catch (NSException *e) {
                (void)e;
            }
        }
    }

    // 2) plist 直读（各种越狱形态的路径都试）
    NSArray *dirs = @[@"/var/mobile/Library/Preferences",
                      @"/private/var/mobile/Library/Preferences",
                      @"/var/jb/var/mobile/Library/Preferences"];
    for (NSString *dir in dirs) {
        NSString *path = [dir stringByAppendingPathComponent:[domain stringByAppendingString:@".plist"]];
        BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path];
        NSMutableDictionary *tmp = [NSMutableDictionary dictionary];
        JBMergePlist(tmp, path);
        [notes addObject:[NSString stringWithFormat:@"file(%@)=%@/%lu", dir, exists ? @"有" : @"无", (unsigned long)tmp.count]];
        for (NSString *k in tmp) {
            if (!m[k]) m[k] = tmp[k];
        }
    }

    // 3) 本进程 suite 兜底
    @try {
        NSDictionary *suite = [[[NSUserDefaults alloc] initWithSuiteName:domain] dictionaryRepresentation];
        if ([suite isKindOfClass:[NSDictionary class]]) {
            for (NSString *k in suite) {
                if (!m[k]) m[k] = suite[k];
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }

    pthread_mutex_lock(&gLock);
    gSnapshot = [m copy];
    gDiag = [notes componentsJoinedByString:@" "];
    NSDictionary *result = gSnapshot;
    pthread_mutex_unlock(&gLock);
    return result;
}

+ (NSString *)diag {
    return gDiag ?: @"(尚未读取)";
}

+ (void)invalidate {
    pthread_mutex_lock(&gLock);
    gSnapshot = nil;
    pthread_mutex_unlock(&gLock);
}

+ (BOOL)boolKey:(const char *)key default:(BOOL)def {
    if (!key) return def;
    id v = [self snapshot][[NSString stringWithUTF8String:key]];
    if (!v) return def;
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v boolValue];
    return def;
}

+ (NSInteger)intKey:(const char *)key default:(NSInteger)def {
    if (!key) return def;
    id v = [self snapshot][[NSString stringWithUTF8String:key]];
    if (!v) return def;
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return def;
}

+ (double)doubleKey:(const char *)key default:(double)def {
    if (!key) return def;
    id v = [self snapshot][[NSString stringWithUTF8String:key]];
    if (!v) return def;
    if ([v respondsToSelector:@selector(doubleValue)]) return [v doubleValue];
    return def;
}

+ (NSString *)stringKey:(const char *)key default:(NSString *)def {
    if (!key) return def;
    id v = [self snapshot][[NSString stringWithUTF8String:key]];
    if (![v isKindOfClass:[NSString class]] || [(NSString *)v length] == 0) return def;
    return (NSString *)v;
}

@end
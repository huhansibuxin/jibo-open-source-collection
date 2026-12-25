// SSConfig.m — 配置读写的唯一实现（tweak 与设置页共用同一份源码）
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import "SSShared.h"
#include <syslog.h>

static CFStringRef ss_cf(const char *s) {
    return CFStringCreateWithCString(kCFAllocatorDefault, s, kCFStringEncodingUTF8);
}

static BOOL ss_bool(CFPropertyListRef v, BOOL fb) {
    if (!v) return fb;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFBooleanGetTypeID()) return CFBooleanGetValue((CFBooleanRef)v);
    if (t == CFNumberGetTypeID()) {
        long long n = 0;
        if (CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, &n)) return n != 0;
    }
    return fb;
}

static CFPropertyListRef ss_copy(const char *key) {
    CFStringRef k = ss_cf(key);
    CFStringRef d = ss_cf(SS_DOMAIN);
    CFPropertyListRef v = CFPreferencesCopyValue(k, d, kCFPreferencesCurrentUser,
                                                 kCFPreferencesAnyHost);
    CFRelease(k);
    CFRelease(d);
    return v;   // 调用方负责 CFRelease
}

static BOOL ss_read_bool(const char *key, BOOL fb) {
    CFPropertyListRef v = ss_copy(key);
    BOOL r = ss_bool(v, fb);
    if (v) CFRelease(v);
    return r;
}

NSString *SSKeyForBit(uint32_t bit) {
    switch (bit) {
        case SS_GYRO:      return @"ss.gyro";
        case SS_ACCEL:     return @"ss.accel";
        case SS_MAG:       return @"ss.mag";
        case SS_MOTION:    return @"ss.motion";
        case SS_ALTIMETER: return @"ss.altimeter";
        case SS_PEDOMETER: return @"ss.pedometer";
        case SS_ACTIVITY:  return @"ss.activity";
        default:           return nil;
    }
}

uint32_t SSBitForKey(NSString *key) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{ @"ss.gyro": @(SS_GYRO), @"ss.accel": @(SS_ACCEL), @"ss.mag": @(SS_MAG),
                 @"ss.motion": @(SS_MOTION), @"ss.altimeter": @(SS_ALTIMETER),
                 @"ss.pedometer": @(SS_PEDOMETER), @"ss.activity": @(SS_ACTIVITY) };
    });
    NSNumber *n = [key isKindOfClass:NSString.class] ? map[key] : nil;
    return n ? n.unsignedIntValue : 0;
}

NSArray *SSAllBits(void) {
    return @[ @(SS_GYRO), @(SS_ACCEL), @(SS_MAG), @(SS_MOTION),
              @(SS_ALTIMETER), @(SS_PEDOMETER), @(SS_ACTIVITY) ];
}

SSConfig SSDefaultConfig(void) {
    return (SSConfig){ .enabled = NO, .springboard = NO, .appsOnly = NO,
                       .mask = SS_ALL_BITS };
}

SSConfig SSReadConfig(void) {
    SSConfig def = SSDefaultConfig();
    CFStringRef d = ss_cf(SS_DOMAIN);
    CFPreferencesAppSynchronize(d);
    CFRelease(d);

    SSConfig c;
    c.enabled = ss_read_bool("ss.enabled", def.enabled);
    c.springboard = ss_read_bool("ss.springboard", def.springboard);
    c.appsOnly = ss_read_bool("ss.appsOnly", def.appsOnly);
    uint32_t mask = 0;
    for (NSNumber *b in SSAllBits()) {
        uint32_t bit = b.unsignedIntValue;
        NSString *k = SSKeyForBit(bit);
        if (ss_read_bool(k.UTF8String, YES)) mask |= bit;
    }
    c.mask = mask & SS_ALL_BITS;
    return c;
}

void SSNotifyChange(void) {
    CFStringRef n = ss_cf(SS_CHANGED);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         n, NULL, NULL, true);
    CFRelease(n);
}

// ---------------------------------------------------------------- 应用白名单
NSArray *SSReadAppList(void) {
    CFPropertyListRef v = ss_copy("ss.apps");
    NSArray *out = nil;
    if (v) {
        CFTypeID t = CFGetTypeID(v);
        if (t == CFArrayGetTypeID()) out = CFBridgingRelease(v);   // 转移所有权
        else CFRelease(v);
    }
    // 偏好跨进程共享，可能被外部写入非字符串（数字/布尔）或重复项。
    // 读取侧也必须做同样的清洗：写入侧去重只保证"我们写进去的干净"，
    // 不能保证磁盘上的内容干净（别的插件/工具可能改过）。
    NSMutableArray *clean = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id item in out) {
        if (![item isKindOfClass:NSString.class]) continue;
        if ([item length] == 0) continue;
        if ([seen containsObject:item]) continue;
        [seen addObject:item];
        [clean addObject:item];
    }
    return clean;
}

BOOL SSWriteAppList(NSArray *apps) {
    NSMutableArray *clean = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (id item in apps) {
        if (![item isKindOfClass:NSString.class] || [item length] == 0) continue;
        if ([seen containsObject:item]) continue;
        [seen addObject:item];
        [clean addObject:item];
    }
    CFPreferencesSetAppValue(CFSTR("ss.apps"),
                             (__bridge CFPropertyListRef)clean, CFSTR(SS_DOMAIN));
    return CFPreferencesAppSynchronize(CFSTR(SS_DOMAIN));
}

NSString *SSProcessBundleID(void) {
    static NSString *cached;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 注入到普通 App 时 mainBundle 就是目标 App。
        // SpringBoard 的情况由 tweak 侧单独处理，这里只负责取标识。
        NSString *bid = [NSBundle mainBundle].bundleIdentifier;
        if ([bid isKindOfClass:NSString.class] && [bid length] > 0) {
            cached = [bid copy];
        } else {
            cached = [[[NSProcessInfo processInfo] processName] copy];
        }
    });
    return cached;
}

BOOL SSProcessAllowed(void) {
    if (!SSReadConfig().appsOnly) return YES;      // 未启用白名单模式：全部生效
    NSArray *apps = SSReadAppList();
    if (apps.count == 0) return NO;                // 空名单 = 什么都不选，按"不生效"
    NSString *bid = SSProcessBundleID();
    return bid != nil && [apps containsObject:bid];
}
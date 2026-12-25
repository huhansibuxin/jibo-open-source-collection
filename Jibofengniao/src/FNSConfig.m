// FNSConfig.m — 配置读写（tweak 与设置页共用）
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import "FNSShared.h"

static CFStringRef fns_cf(const char *s) {
    return CFStringCreateWithCString(kCFAllocatorDefault, s, kCFStringEncodingUTF8);
}

static BOOL fns_bool(CFPropertyListRef v, BOOL fb) {
    if (!v) return fb;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFBooleanGetTypeID()) return CFBooleanGetValue((CFBooleanRef)v);
    if (t == CFNumberGetTypeID()) {
        long long n = 0;
        if (CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, &n)) return n != 0;
    }
    return fb;
}

static double fns_double(CFPropertyListRef v, double fb) {
    if (!v || CFGetTypeID(v) != CFNumberGetTypeID()) return fb;
    double d = fb;
    if (CFNumberGetValue((CFNumberRef)v, kCFNumberDoubleType, &d)) return d;
    return fb;
}

static CFPropertyListRef fns_copy(const char *key) {
    CFStringRef k = fns_cf(key);
    CFStringRef d = fns_cf(FNS_DOMAIN);
    CFPropertyListRef v = CFPreferencesCopyValue(k, d, kCFPreferencesCurrentUser,
                                                 kCFPreferencesAnyHost);
    CFRelease(k);
    CFRelease(d);
    return v;
}

static BOOL fns_read_bool(const char *k, BOOL fb) {
    CFPropertyListRef v = fns_copy(k);
    BOOL r = fns_bool(v, fb);
    if (v) CFRelease(v);
    return r;
}

NSString *FNSKeyForBit(uint32_t bit) {
    switch (bit) {
        case FNS_SPEED_ZERO:   return @"fns.speedZero";
        case FNS_DRIFT_LIMIT:  return @"fns.driftLimit";
        case FNS_KILL_SIGNAL:  return @"fns.killSignal";
        case FNS_KILL_UI:      return @"fns.killUI";
        case FNS_BLOCK_UPLOAD: return @"fns.blockUpload";
        default:               return nil;
    }
}

uint32_t FNSBitForKey(NSString *key) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{ @"fns.speedZero": @(FNS_SPEED_ZERO), @"fns.driftLimit": @(FNS_DRIFT_LIMIT),
                 @"fns.killSignal": @(FNS_KILL_SIGNAL), @"fns.killUI": @(FNS_KILL_UI),
                 @"fns.blockUpload": @(FNS_BLOCK_UPLOAD) };
    });
    NSNumber *n = [key isKindOfClass:NSString.class] ? map[key] : nil;
    return n ? n.unsignedIntValue : 0;
}

NSArray *FNSAllBits(void) {
    return @[ @(FNS_SPEED_ZERO), @(FNS_DRIFT_LIMIT), @(FNS_KILL_SIGNAL),
              @(FNS_KILL_UI), @(FNS_BLOCK_UPLOAD) ];
}

FNSConfig FNSTrueConfig(void) {
    return (FNSConfig){ .enabled = NO, .keepCourse = YES, .mask = FNS_ALL_BITS,
                        .maxSpeed = 0.0 };
}

FNSConfig FNSReadConfig(void) {
    FNSConfig def = FNSTrueConfig();
    CFStringRef d = fns_cf(FNS_DOMAIN);
    CFPreferencesAppSynchronize(d);
    CFRelease(d);

    FNSConfig c;
    c.enabled = fns_read_bool("fns.enabled", def.enabled);
    c.keepCourse = fns_read_bool("fns.keepCourse", def.keepCourse);
    uint32_t mask = 0;
    for (NSNumber *b in FNSAllBits()) {
        NSString *k = FNSKeyForBit(b.unsignedIntValue);
        if (fns_read_bool(k.UTF8String, YES)) mask |= b.unsignedIntValue;
    }
    c.mask = mask & FNS_ALL_BITS;
    CFPropertyListRef v = fns_copy("fns.maxSpeed");
    c.maxSpeed = fns_double(v, def.maxSpeed);
    if (v) CFRelease(v);
    return c;
}

void FNSNotifyChange(void) {
    CFStringRef n = fns_cf(FNS_CHANGED);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         n, NULL, NULL, true);
    CFRelease(n);
}
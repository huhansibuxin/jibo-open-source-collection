// JBTConfig.m — 配置读写（tweak 与设置页共用）
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "JBTShared.h"

static CFStringRef jbt_cf(const char *s) {
    return CFStringCreateWithCString(kCFAllocatorDefault, s, kCFStringEncodingUTF8);
}

static BOOL jbt_bool(CFPropertyListRef v, BOOL fb) {
    if (!v) return fb;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFBooleanGetTypeID()) return CFBooleanGetValue((CFBooleanRef)v);
    if (t == CFNumberGetTypeID()) {
        long long n = 0;
        if (CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, &n)) return n != 0;
    }
    return fb;
}

static double jbt_double(CFPropertyListRef v, double fb) {
    if (!v || CFGetTypeID(v) != CFNumberGetTypeID()) return fb;
    double d = fb;
    if (CFNumberGetValue((CFNumberRef)v, kCFNumberDoubleType, &d)) return d;
    return fb;
}

static CFPropertyListRef jbt_copy(const char *key) {
    CFStringRef k = jbt_cf(key);
    CFStringRef d = jbt_cf(JBT_DOMAIN);
    CFPropertyListRef v = CFPreferencesCopyValue(k, d, kCFPreferencesCurrentUser,
                                                 kCFPreferencesAnyHost);
    CFRelease(k);
    CFRelease(d);
    return v;
}

static BOOL jbt_read_bool(const char *k, BOOL fb) {
    CFPropertyListRef v = jbt_copy(k);
    BOOL r = jbt_bool(v, fb);
    if (v) CFRelease(v);
    return r;
}

static double jbt_read_double(const char *k, double fb) {
    CFPropertyListRef v = jbt_copy(k);
    double r = jbt_double(v, fb);
    if (v) CFRelease(v);
    return r;
}

static NSString *jbt_read_string(const char *k, NSString *fb) {
    CFPropertyListRef v = jbt_copy(k);
    NSString *r = fb;
    if (v && CFGetTypeID(v) == CFStringGetTypeID()) {
        r = [(__bridge NSString *)v copy];
    }
    if (v) CFRelease(v);
    return r;
}

static double jbt_clamp(double v, double lo, double hi) {
    if (!isfinite(v)) return lo;
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

JBTConfig JBTDefaultConfig(void) {
    JBTConfig c;
    c.enabled = NO;
    c.trackEffect = YES;
    c.fillHex = @"#FF6B9D";
    c.strokeHex = @"#FF3B6B";
    c.opacity = 0.5;
    c.fillSize = 40.0;
    c.strokeWidth = 3.0;
    c.cornerRadius = 30.0;
    c.animDuration = 0.3;
    c.liftScale = 2.0;
    return c;
}

JBTConfig JBTReadConfig(void) {
    JBTConfig def = JBTDefaultConfig();
    CFStringRef d = jbt_cf(JBT_DOMAIN);
    CFPreferencesAppSynchronize(d);
    CFRelease(d);

    JBTConfig c;
    c.enabled = jbt_read_bool("enabled", def.enabled);
    c.trackEffect = jbt_read_bool("trackEffect", def.trackEffect);
    c.fillHex = jbt_read_string("fillHex", def.fillHex);
    c.strokeHex = jbt_read_string("strokeHex", def.strokeHex);
    c.opacity = jbt_clamp(jbt_read_double("opacity", def.opacity), 0.0, 1.0);
    c.fillSize = jbt_clamp(jbt_read_double("fillSize", def.fillSize), 8.0, 200.0);
    c.strokeWidth = jbt_clamp(jbt_read_double("strokeWidth", def.strokeWidth), 0.0, 20.0);
    c.cornerRadius = jbt_clamp(jbt_read_double("cornerRadius", def.cornerRadius), 0.0, 100.0);
    c.animDuration = jbt_clamp(jbt_read_double("animDuration", def.animDuration), 0.05, 2.0);
    c.liftScale = jbt_clamp(jbt_read_double("liftScale", def.liftScale), 1.0, 5.0);
    return c;
}

void JBTNotifyChange(void) {
    CFStringRef n = jbt_cf(JBT_CHANGED);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         n, NULL, NULL, true);
    CFRelease(n);
}

// 解析 #RRGGBB（可带 alpha 后缀）；非法输入回退到 fallbackColor。
UIColor *JBTColorFromHex(NSString *hex, UIColor *fallback) {
    if (![hex isKindOfClass:NSString.class]) return fallback;
    NSMutableString *s = [NSMutableString stringWithString:hex];
    [s replaceOccurrencesOfString:@"#" withString:@"" options:0 range:NSMakeRange(0, s.length)];
    if (s.length == 6) {
        unsigned int r = 0, g = 0, b = 0;
        NSScanner *sc = [NSScanner scannerWithString:[s substringToIndex:2]];
        if (![sc scanHexInt:&r]) return fallback;
        sc = [NSScanner scannerWithString:[s substringWithRange:NSMakeRange(2, 2)]];
        if (![sc scanHexInt:&g]) return fallback;
        sc = [NSScanner scannerWithString:[s substringWithRange:NSMakeRange(4, 2)]];
        if (![sc scanHexInt:&b]) return fallback;
        return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0];
    }
    return fallback;
}

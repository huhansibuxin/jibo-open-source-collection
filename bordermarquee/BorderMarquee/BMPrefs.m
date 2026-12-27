#import "BMPrefs.h"

// SpringBoard 侧 dylib：键名一律用 C 常量，运行时再转 NSString，避免静态 CFString 字面量。
// 只保留当前设置页真实存在的键；旧模式 / 旧配色 / 缩放等已随设置项一并移除。
const char *kBMSuiteName      = "com.jiboteng.bordermarquee";
const char *kBMEnabled        = "BMEnabled";
const char *kBMWidth          = "BMWidth";
const char *kBMSpeed          = "BMSpeed";
const char *kBMDirection      = "BMDirection";
const char *kBMGlow           = "BMGlow";
const char *BMBrightness      = "BMBrightness";
const char *BMNotifyFlash     = "BMNotifyFlash";
const char *kBMNotifySeconds  = "BMNotifySeconds";
const char *BMCornerRadius    = "BMCornerRadius";
const char *BMTopInset        = "BMTopInset";
const char *BMAutoNotch       = "BMAutoNotch";
const char *kBMNotchWrap      = "BMNotchWrap";
const char *kBMNotchWidth     = "BMNotchWidth";
const char *kBMNightEnabled   = "BMNightEnabled";
const char *kBMNightStart     = "BMNightStart";
const char *kBMNightEnd       = "BMNightEnd";
const char *kBMLowPowerFlash  = "BMLowPowerFlash";
const char *BMIslandEnabled   = "BMIslandEnabled";
const char *BMIslandScale     = "BMIslandScale";
const char *BMIslandOffsetX   = "BMIslandOffsetX";
const char *BMIslandOffsetY   = "BMIslandOffsetY";
const char *kBMEnableLog      = "BMEnableLog";

static NSString *BMPrefsKey(const char *k) {
    if (k == NULL) return @"";
    enum { kBMPrefsKeySlots = 64 };
    static const char *keys[kBMPrefsKeySlots];
    static __unsafe_unretained NSString *vals[kBMPrefsKeySlots];
    static NSMutableArray<NSString *> *keep = nil;
    uintptr_t h = (uintptr_t)k;
    h ^= h >> 16;
    h *= 0x45d9f3bu;
    h ^= h >> 16;
    size_t slot = (size_t)(h & (kBMPrefsKeySlots - 1));
    for (size_t i = 0; i < kBMPrefsKeySlots; i++) {
        size_t j = (slot + i) & (kBMPrefsKeySlots - 1);
        if (keys[j] == k) return vals[j];
        if (keys[j] == NULL) break;
    }
    NSString *s = [NSString stringWithUTF8String:k];
    if (s == nil) s = @"";
    if (keep == nil) keep = [NSMutableArray arrayWithCapacity:kBMPrefsKeySlots];
    if (keep.count < kBMPrefsKeySlots) {
        for (size_t i = 0; i < kBMPrefsKeySlots; i++) {
            size_t j = (slot + i) & (kBMPrefsKeySlots - 1);
            if (keys[j] == NULL) {
                keys[j] = k;
                vals[j] = s;
                [keep addObject:s];
                break;
            }
        }
    }
    return s;
}

@implementation BMPrefs

+ (NSUserDefaults *)defaults {
    // 全部调用都在主线程事件回调里，无并发竞态
    static NSUserDefaults *cached = nil;
    if (cached == nil) {
        NSString *suite = BMPrefsKey(kBMSuiteName);
        cached = [[NSUserDefaults alloc] initWithSuiteName:suite];
    }
    return cached;
}

+ (BOOL)boolKey:(const char *)key default:(BOOL)def {
    NSNumber *n = [[self defaults] objectForKey:BMPrefsKey(key)];
    return n ? n.boolValue : def;
}

+ (NSInteger)intKey:(const char *)key default:(NSInteger)def {
    NSNumber *n = [[self defaults] objectForKey:BMPrefsKey(key)];
    return n ? n.integerValue : def;
}

+ (double)doubleKey:(const char *)key default:(double)def {
    NSNumber *n = [[self defaults] objectForKey:BMPrefsKey(key)];
    return n ? n.doubleValue : def;
}

@end

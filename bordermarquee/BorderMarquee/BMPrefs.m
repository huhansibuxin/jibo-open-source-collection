#import "BMPrefs.h"
#include <string.h>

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
const char *kBMMeteorEnabled  = "BMMeteorEnabled";
const char *kBMNotifySeconds  = "BMNotifySeconds";
const char *kBMSiriWidth      = "BMSiriWidth";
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

// ---------- 偏好内存快照（0.4.54） ----------
// 装载时从偏好读一次全部键，之后视图/事件路径只读这些静态标量，不再每次走 NSUserDefaults。
// 只有真正发生偏好变更（设置页 Darwin 通知 / jbroot plist vnode 事件）才调用 reloadDefaults 重读一次。
// 全部调用都在主线程事件回调里，无并发竞态。
static BOOL sLoaded = NO;
static BOOL sEnabled = YES;
static BOOL sNotifyFlash = YES;
static BOOL sMeteorEnabled = YES;
static BOOL sIslandEnabled = NO;
static BOOL sEnableLog = YES;
static NSInteger sDirection = 0;
static double sWidth = 4.0;
static double sSpeed = 0.5;
static double sGlow = 0.55;
static double sBrightness = 1.0;
static double sNotifySeconds = 8.0;
static double sSiriWidth = 24.0;
static double sIslandScale = 1.0;
static double sIslandOffsetX = 0.0;
static double sIslandOffsetY = 0.0;

static id BMPrefsNum(NSUserDefaults *d, const char *key) {
    id v = [d objectForKey:BMPrefsKey(key)];
    return [v isKindOfClass:[NSNumber class]] ? v : nil;
}

static void BMPrefsReadSnapshot(NSUserDefaults *d) {
    id v;
    v = BMPrefsNum(d, kBMEnabled);       sEnabled = v ? [v boolValue] : YES;
    v = BMPrefsNum(d, BMNotifyFlash);    sNotifyFlash = v ? [v boolValue] : YES;
    v = BMPrefsNum(d, kBMMeteorEnabled); sMeteorEnabled = v ? [v boolValue] : YES;
    v = BMPrefsNum(d, BMIslandEnabled);  sIslandEnabled = v ? [v boolValue] : NO;
    v = BMPrefsNum(d, kBMEnableLog);     sEnableLog = v ? [v boolValue] : YES;
    v = BMPrefsNum(d, kBMDirection);     sDirection = v ? [v integerValue] : 0;
    v = BMPrefsNum(d, kBMWidth);         sWidth = v ? [v doubleValue] : 4.0;
    v = BMPrefsNum(d, kBMSpeed);         sSpeed = v ? [v doubleValue] : 0.5;
    v = BMPrefsNum(d, kBMGlow);          sGlow = v ? [v doubleValue] : 0.55;
    v = BMPrefsNum(d, BMBrightness);     sBrightness = v ? [v doubleValue] : 1.0;
    v = BMPrefsNum(d, kBMNotifySeconds); sNotifySeconds = v ? [v doubleValue] : 8.0;
    v = BMPrefsNum(d, kBMSiriWidth);     sSiriWidth = v ? [v doubleValue] : 24.0;
    v = BMPrefsNum(d, BMIslandScale);    sIslandScale = v ? [v doubleValue] : 1.0;
    v = BMPrefsNum(d, BMIslandOffsetX);  sIslandOffsetX = v ? [v doubleValue] : 0.0;
    v = BMPrefsNum(d, BMIslandOffsetY);  sIslandOffsetY = v ? [v doubleValue] : 0.0;
    sLoaded = YES;
}

static NSUserDefaults *sBMPrefsDefaults = nil;

@implementation BMPrefs

+ (NSUserDefaults *)defaults {
    if (sBMPrefsDefaults == nil) {
        NSString *suite = BMPrefsKey(kBMSuiteName);
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:suite];
        [d synchronize];
        sBMPrefsDefaults = d;
    }
    return sBMPrefsDefaults;
}

+ (void)reloadDefaults {
    // 设置页改完偏好（Darwin 通知）或 plist 被替换（vnode 事件）才走到这里：
    // 丢掉旧实例重新从 cfprefsd 取，刷新内存快照。平时任何路径都不再读偏好。
    NSString *suite = BMPrefsKey(kBMSuiteName);
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:suite];
    [d synchronize];
    sBMPrefsDefaults = d;
    BMPrefsReadSnapshot(d);
}

static void BMPrefsEnsureLoaded(void) {
    if (sLoaded) return;
    NSUserDefaults *d = [BMPrefs defaults];
    BMPrefsReadSnapshot(d);
}

#define BMPrefsKeyIs(k, lit) ((k) == (lit) || strcmp((k), (lit)) == 0)

+ (BOOL)boolKey:(const char *)key default:(BOOL)def {
    if (key == NULL) return def;
    BMPrefsEnsureLoaded();
    if (BMPrefsKeyIs(key, kBMEnabled)) return sEnabled;
    if (BMPrefsKeyIs(key, BMNotifyFlash)) return sNotifyFlash;
    if (BMPrefsKeyIs(key, kBMMeteorEnabled)) return sMeteorEnabled;
    if (BMPrefsKeyIs(key, BMIslandEnabled)) return sIslandEnabled;
    if (BMPrefsKeyIs(key, kBMEnableLog)) return sEnableLog;
    return def;
}

+ (NSInteger)intKey:(const char *)key default:(NSInteger)def {
    if (key == NULL) return def;
    BMPrefsEnsureLoaded();
    if (BMPrefsKeyIs(key, kBMDirection)) return sDirection;
    return def;
}

+ (double)doubleKey:(const char *)key default:(double)def {
    if (key == NULL) return def;
    BMPrefsEnsureLoaded();
    if (BMPrefsKeyIs(key, kBMWidth)) return sWidth;
    if (BMPrefsKeyIs(key, kBMSpeed)) return sSpeed;
    if (BMPrefsKeyIs(key, kBMGlow)) return sGlow;
    if (BMPrefsKeyIs(key, BMBrightness)) return sBrightness;
    if (BMPrefsKeyIs(key, kBMNotifySeconds)) return sNotifySeconds;
    if (BMPrefsKeyIs(key, kBMSiriWidth)) return sSiriWidth;
    if (BMPrefsKeyIs(key, BMIslandScale)) return sIslandScale;
    if (BMPrefsKeyIs(key, BMIslandOffsetX)) return sIslandOffsetX;
    if (BMPrefsKeyIs(key, BMIslandOffsetY)) return sIslandOffsetY;
    return def;
}

@end

BOOL BMPrefsLogEnabled(void) {
    BMPrefsEnsureLoaded();
    return sEnableLog;
}

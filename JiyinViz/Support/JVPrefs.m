// JVPrefs.m — 偏好存储实现
// 作者：季伯腾
#import "JVPrefs.h"

static NSString *const kJVSuite = @"com.jiboteng.jiyin.viz";

static NSUserDefaults *jvDefaults(void) {
    static NSUserDefaults *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        /* initWithSuiteName: 在没有 App Group 授权时返回独立域，可正常读写 */
        d = [[NSUserDefaults alloc] initWithSuiteName:kJVSuite];
        if (!d) d = [NSUserDefaults standardUserDefaults];
    });
    return d;
}

BOOL JVPrefsBool(NSString *key, BOOL def) {
    if (!key) return def;
    id v = [jvDefaults() objectForKey:key];
    return v ? [jvDefaults() boolForKey:key] : def;
}

int JVPrefsInt(NSString *key, int def) {
    if (!key) return def;
    id v = [jvDefaults() objectForKey:key];
    return v ? [jvDefaults() integerForKey:key] : def;
}

float JVPrefsFloat(NSString *key, float def) {
    if (!key) return def;
    id v = [jvDefaults() objectForKey:key];
    return v ? [jvDefaults() floatForKey:key] : def;
}

void JVPrefsSetBool(NSString *key, BOOL v) {
    if (!key) return;
    [jvDefaults() setBool:v forKey:key];
}

void JVPrefsSetInt(NSString *key, int v) {
    if (!key) return;
    [jvDefaults() setInteger:v forKey:key];
}

void JVPrefsSetFloat(NSString *key, float v) {
    if (!key) return;
    [jvDefaults() setFloat:v forKey:key];
}
#ifndef JBS_COMMON_H
#define JBS_COMMON_H

#import <Foundation/Foundation.h>
#import "Core/JBSGeometry.h"

#define JBS_DOMAIN          CFSTR("com.jiboteng.jibosplit")
#define JBS_LOG_PATH        "/var/mobile/Library/JiboSplit/jibosplit.log"
#define JBS_STATE_DIR       "/var/mobile/Library/JiboSplit"

/* ---- 跨进程通知通道（notify state，绕开 App 沙箱读不到外域偏好） ---- */
#define JBS_N_HASH   "com.jiboteng.jibosplit.n.hash"     /* uint64 低32位 = bundle id FNV1a */
#define JBS_N_FRAME  "com.jiboteng.jibosplit.n.frame"    /* x,y 各定点 1/1000 */
#define JBS_N_SIZE   "com.jiboteng.jibosplit.n.size"     /* w,h 各定点 1/1000 */
#define JBS_N_MODE   "com.jiboteng.jibosplit.n.mode"     /* 0..2 */
#define JBS_N_POST   "com.jiboteng.jibosplit.n.post"     /* 会话发布 */
#define JBS_N_STOP   "com.jiboteng.jibosplit.n.stop"     /* 会话结束 */

/* ---- 偏好键（只在 SpringBoard 侧用） ---- */
#define kJBShandleEnabled   CFSTR("handleEnabled")
#define kJBShandleLength    CFSTR("handleLength")
#define kJBShandleEdge      CFSTR("handleEdge")        /* 0=右 1=左 */
#define kJBShandleBottom    CFSTR("handleBottom")      /* 0~1 纵向位置 */
#define kJBShandleOpacity   CFSTR("handleOpacity")

#define kJBSLastMode        CFSTR("lastMode")
#define kJBSSplitFraction   CFSTR("splitFraction")
#define kJBSFloatScale      CFSTR("floatScale")
#define kJBSFloatAnchorX    CFSTR("floatAnchorX")
#define kJBSFloatAnchorY    CFSTR("floatAnchorY")
#define kJBSSessionBundleID CFSTR("sessionBundleID")
#define kJBSSessionMode     CFSTR("sessionMode")
#define kJBSSessionAlive    CFSTR("sessionAlive")
#define kJBSFavorites       CFSTR("favorites")
#define kJBSRecents         CFSTR("recents")

/* ---- 偏好读写 ---- */
static inline BOOL JBSPrefBool(CFStringRef key, BOOL fallback) {
    Boolean ok = false;
    Boolean v = CFPreferencesGetAppBooleanValue(key, JBS_DOMAIN, &ok);
    return ok ? (BOOL)v : fallback;
}
static inline double JBSPrefDouble(CFStringRef key, double fallback) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, JBS_DOMAIN);
    if (!v) return fallback;
    double out = fallback;
    if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberDoubleType, &out);
    CFRelease(v);
    return out;
}
static inline int JBSPrefInt(CFStringRef key, int fallback) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, JBS_DOMAIN);
    if (!v) return fallback;
    int out = fallback;
    if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &out);
    CFRelease(v);
    return out;
}
static inline NSString *JBSPrefString(CFStringRef key, NSString *fallback) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, JBS_DOMAIN);
    if (!v) return fallback;
    NSString *out = fallback;
    if (CFGetTypeID(v) == CFStringGetTypeID()) out = [NSString stringWithString:(__bridge NSString *)v];
    CFRelease(v);
    return out;
}
static inline NSArray *JBSPrefArray(CFStringRef key) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, JBS_DOMAIN);
    if (!v) return @[];
    NSArray *out = @[];
    if (CFGetTypeID(v) == CFArrayGetTypeID()) out = [(__bridge NSArray *)v copy];
    CFRelease(v);
    return out;
}
static inline void JBSPrefSet(CFStringRef key, CFPropertyListRef value) {
    CFPreferencesSetAppValue(key, value, JBS_DOMAIN);
    CFPreferencesAppSynchronize(JBS_DOMAIN);
}

/* ---- 日志 ---- */
void JBSLogInit(void);
void JBSLog(NSString *fmt, ...);
#define JBSLOG(...) JBSLog(__VA_ARGS__)

/* ---- 会话通道 ---- */
uint32_t JBSBundleHash(NSString *bundleID);
void JBSSessionPublish(NSString *bundleID, JBSMode mode, JBSRect frame);
void JBSSessionClear(void);
BOOL JBSSessionLookup(NSString *bundleID, JBSMode *mode, JBSRect *frame);

BOOL JBSIsSpringBoard(void);

#endif
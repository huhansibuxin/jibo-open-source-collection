// SSTweak.m — 季伯传感器总开关
// 目标 iOS 15.0–17.3.1；rootless / roothide 双引擎；不依赖 Substrate / ElleKit。
//
// 设计要点（为什么这样做）：
//  1) 不用"转发 trampoline"。转发必须为每种返回类型和参数形态各写一个强类型函数，
//     稍有偏差就是 ABI 崩溃。这里改成：只装返回常量/空实现的函数，
//     未屏蔽时把原 IMP 装回去。切换只在状态变化时发生，无调用期开销。
//  2) 原 IMP 单独保存在表里，绝不从 method_setImplementation 返回值反推，
//     避免反复切换时把"屏蔽实现"误当成原实现。
//  3) 安装前做完整签名校验（方法存在 + 参数个数 + 返回/参数类型编码），
//     ABI 不符就跳过并计数，不猜地址、不按系统版本硬编码。
//  4) 设置变更通过 Darwin 通知即时重装；另有 10 秒兜底轮询，防止通知在个别进程丢失。
//  5) 白名单：appsOnly 打开时，只有被勾选的 App（bundle id 精确匹配）才会屏蔽。

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreMotion/CoreMotion.h>
#include <objc/runtime.h>
#include <string.h>
#include <syslog.h>
#include <unistd.h>
#include <pthread.h>
#include <sys/types.h>
#include <dispatch/dispatch.h>
#import "SSShared.h"

// ---------------------------------------------------------------- 常量实现
static BOOL r_no(id s, SEL c) { (void)s; (void)c; return NO; }
static id   r_nil(id s, SEL c) { (void)s; (void)c; return nil; }
static void r_v0(id s, SEL c) { (void)s; (void)c; }
static void r_v1(id s, SEL c, id a) { (void)s; (void)c; (void)a; }
static void r_v2(id s, SEL c, id a, id b) { (void)s; (void)c; (void)a; (void)b; }
static void r_v3(id s, SEL c, id a, id b, id d) { (void)s; (void)c; (void)a; (void)b; (void)d; }
static void r_v4(id s, SEL c, id a, id b, id d, id e) { (void)s; (void)c; (void)a; (void)b; (void)d; (void)e; }
static NSUInteger r_u0(id s, SEL c) { (void)s; (void)c; return 0; }
static CMRotationRate r_rt0(id s, SEL c) { (void)s; (void)c; return (CMRotationRate){0.0, 0.0, 0.0}; }
static CMAcceleration  r_ac0(id s, SEL c) { (void)s; (void)c; return (CMAcceleration){0.0, 0.0, 0.0}; }
static CMMagneticField r_mg0(id s, SEL c) { (void)s; (void)c; return (CMMagneticField){0.0, 0.0, 0.0}; }

typedef enum { R_BOOL, R_NIL, R_VOID, R_UINT, R_VEC3 } RetKind;

typedef struct {
    const char *cls;
    const char *sel;
    BOOL        clsMethod;
    RetKind     ret;
    unsigned    nargs;       // 除 self/_cmd 之外的参数个数
    const char *args[4];
    uint32_t    bit;         // 受哪个屏蔽位控制
    IMP         blockedImp;  // 屏蔽时安装的实现
} Spec;

// 只覆盖 CoreMotion 公共接口。私有通道、ARKit、WKWebView 独立进程等在范围外。
static const Spec g_specs[] = {
    // ---------------- CMMotionManager · 陀螺仪 ----------------
    {"CMMotionManager", "isGyroAvailable",        NO, R_BOOL, 0, {0},                SS_GYRO, (IMP)r_no},
    {"CMMotionManager", "isGyroActive",           NO, R_BOOL, 0, {0},                SS_GYRO, (IMP)r_no},
    {"CMMotionManager", "gyroData",               NO, R_NIL,  0, {0},                SS_GYRO, (IMP)r_nil},
    {"CMMotionManager", "startGyroUpdates",       NO, R_VOID, 0, {0},                SS_GYRO, (IMP)r_v0},
    {"CMMotionManager", "startGyroUpdatesToQueue:withHandler:",
                                                  NO, R_VOID, 2, {"@", "@?"},        SS_GYRO, (IMP)r_v2},
    {"CMMotionManager", "stopGyroUpdates",        NO, R_VOID, 0, {0},                SS_GYRO, (IMP)r_v0},
    // ---------------- 加速度计 ----------------
    {"CMMotionManager", "isAccelerometerAvailable", NO, R_BOOL, 0, {0},              SS_ACCEL, (IMP)r_no},
    {"CMMotionManager", "isAccelerometerActive",    NO, R_BOOL, 0, {0},              SS_ACCEL, (IMP)r_no},
    {"CMMotionManager", "accelerometerData",        NO, R_NIL,  0, {0},              SS_ACCEL, (IMP)r_nil},
    {"CMMotionManager", "startAccelerometerUpdates", NO, R_VOID, 0, {0},             SS_ACCEL, (IMP)r_v0},
    {"CMMotionManager", "startAccelerometerUpdatesToQueue:withHandler:",
                                                  NO, R_VOID, 2, {"@", "@?"},        SS_ACCEL, (IMP)r_v2},
    {"CMMotionManager", "stopAccelerometerUpdates", NO, R_VOID, 0, {0},              SS_ACCEL, (IMP)r_v0},
    // ---------------- 磁力计 ----------------
    {"CMMotionManager", "isMagnetometerAvailable",  NO, R_BOOL, 0, {0},              SS_MAG, (IMP)r_no},
    {"CMMotionManager", "isMagnetometerActive",     NO, R_BOOL, 0, {0},              SS_MAG, (IMP)r_no},
    {"CMMotionManager", "magnetometerData",         NO, R_NIL,  0, {0},              SS_MAG, (IMP)r_nil},
    {"CMMotionManager", "startMagnetometerUpdates", NO, R_VOID, 0, {0},              SS_MAG, (IMP)r_v0},
    {"CMMotionManager", "startMagnetometerUpdatesToQueue:withHandler:",
                                                  NO, R_VOID, 2, {"@", "@?"},        SS_MAG, (IMP)r_v2},
    {"CMMotionManager", "stopMagnetometerUpdates",  NO, R_VOID, 0, {0},              SS_MAG, (IMP)r_v0},
    // ---------------- 设备运动（姿态/重力/用户加速度）----------------
    {"CMMotionManager", "isDeviceMotionAvailable",  NO, R_BOOL, 0, {0},              SS_MOTION, (IMP)r_no},
    {"CMMotionManager", "isDeviceMotionActive",     NO, R_BOOL, 0, {0},              SS_MOTION, (IMP)r_no},
    {"CMMotionManager", "deviceMotion",             NO, R_NIL,  0, {0},              SS_MOTION, (IMP)r_nil},
    {"CMMotionManager", "startDeviceMotionUpdates", NO, R_VOID, 0, {0},              SS_MOTION, (IMP)r_v0},
    {"CMMotionManager", "startDeviceMotionUpdatesToQueue:withHandler:",
                                                  NO, R_VOID, 2, {"@", "@?"},        SS_MOTION, (IMP)r_v2},
    {"CMMotionManager", "startDeviceMotionUpdatesUsingReferenceFrame:",
                                                  NO, R_VOID, 1, {"Q"},              SS_MOTION, (IMP)r_v1},
    {"CMMotionManager", "startDeviceMotionUpdatesUsingReferenceFrame:toQueue:withHandler:",
                                                  NO, R_VOID, 3, {"Q", "@", "@?"},    SS_MOTION, (IMP)r_v3},
    {"CMMotionManager", "stopDeviceMotionUpdates",  NO, R_VOID, 0, {0},              SS_MOTION, (IMP)r_v0},
    {"CMMotionManager", "availableAttitudeReferenceFrames", YES, R_UINT, 0, {0},     SS_MOTION, (IMP)r_u0},
    // ---------------- 数据对象 ----------------
    {"CMGyroData",           "rotationRate",   NO, R_VEC3, 0, {0}, SS_GYRO,   (IMP)r_rt0},
    {"CMDeviceMotion",       "rotationRate",   NO, R_VEC3, 0, {0}, SS_MOTION, (IMP)r_rt0},
    {"CMAccelerometerData",  "acceleration",   NO, R_VEC3, 0, {0}, SS_ACCEL,  (IMP)r_ac0},
    {"CMMagnetometerData",   "magneticField",  NO, R_VEC3, 0, {0}, SS_MAG,    (IMP)r_mg0},
    // ---------------- 气压计 ----------------
    {"CMAltimeter", "isRelativeAltitudeAvailable", NO, R_BOOL, 0, {0},              SS_ALTIMETER, (IMP)r_no},
    {"CMAltimeter", "isAbsoluteAltitudeAvailable", NO, R_BOOL, 0, {0},              SS_ALTIMETER, (IMP)r_no},
    {"CMAltimeter", "startRelativeAltitudeUpdatesToQueue:withHandler:",
                                                  NO, R_VOID, 2, {"@", "@?"},        SS_ALTIMETER, (IMP)r_v2},
    {"CMAltimeter", "startAbsoluteAltitudeUpdatesToQueue:withHandler:",
                                                  NO, R_VOID, 2, {"@", "@?"},        SS_ALTIMETER, (IMP)r_v2},
    {"CMAltimeter", "stopRelativeAltitudeUpdates", NO, R_VOID, 0, {0},              SS_ALTIMETER, (IMP)r_v0},
    {"CMAltimeter", "stopAbsoluteAltitudeUpdates", NO, R_VOID, 0, {0},              SS_ALTIMETER, (IMP)r_v0},
    // ---------------- 计步 ----------------
    {"CMPedometer", "isStepCountingAvailable",  YES, R_BOOL, 0, {0},                 SS_PEDOMETER, (IMP)r_no},
    {"CMPedometer", "isDistanceAvailable",      YES, R_BOOL, 0, {0},                 SS_PEDOMETER, (IMP)r_no},
    {"CMPedometer", "isFloorCountingAvailable", YES, R_BOOL, 0, {0},                 SS_PEDOMETER, (IMP)r_no},
    {"CMPedometer", "isPaceAvailable",          YES, R_BOOL, 0, {0},                 SS_PEDOMETER, (IMP)r_no},
    {"CMPedometer", "isCadenceAvailable",       YES, R_BOOL, 0, {0},                 SS_PEDOMETER, (IMP)r_no},
    {"CMPedometer", "startPedometerUpdatesFromDate:withHandler:",
                                                NO, R_VOID, 2, {"@", "@?"},           SS_PEDOMETER, (IMP)r_v2},
    {"CMPedometer", "stopPedometerUpdates",     NO, R_VOID, 0, {0},                  SS_PEDOMETER, (IMP)r_v0},
    {"CMPedometer", "queryPedometerDataFromDate:toDate:withHandler:",
                                                NO, R_VOID, 3, {"@", "@", "@?"},      SS_PEDOMETER, (IMP)r_v3},
    // ---------------- 运动状态 ----------------
    {"CMMotionActivityManager", "isActivityAvailable", NO, R_BOOL, 0, {0},           SS_ACTIVITY, (IMP)r_no},
    {"CMMotionActivityManager", "startActivityUpdatesToQueue:withHandler:",
                                                NO, R_VOID, 2, {"@", "@?"},           SS_ACTIVITY, (IMP)r_v2},
    {"CMMotionActivityManager", "stopActivityUpdates", NO, R_VOID, 0, {0},           SS_ACTIVITY, (IMP)r_v0},
    {"CMMotionActivityManager", "queryActivityStartingFromDate:toDate:toQueue:withHandler:",
                                                NO, R_VOID, 4, {"@", "@", "@", "@?"}, SS_ACTIVITY, (IMP)r_v4},
    // ---------------- 耳机运动（AirPods 头部姿态）----------------
    {"CMHeadphoneMotionManager", "isDeviceMotionAvailable", NO, R_BOOL, 0, {0},      SS_MOTION, (IMP)r_no},
    {"CMHeadphoneMotionManager", "isDeviceMotionActive",    NO, R_BOOL, 0, {0},      SS_MOTION, (IMP)r_no},
    {"CMHeadphoneMotionManager", "deviceMotion",            NO, R_NIL,  0, {0},      SS_MOTION, (IMP)r_nil},
    {"CMHeadphoneMotionManager", "startDeviceMotionUpdates", NO, R_VOID, 0, {0},     SS_MOTION, (IMP)r_v0},
    {"CMHeadphoneMotionManager", "startDeviceMotionUpdatesToQueue:withHandler:",
                                                NO, R_VOID, 2, {"@", "@?"},           SS_MOTION, (IMP)r_v2},
    {"CMHeadphoneMotionManager", "stopDeviceMotionUpdates", NO, R_VOID, 0, {0},      SS_MOTION, (IMP)r_v0},
};

#define SS_SPEC_COUNT (sizeof(g_specs) / sizeof(g_specs[0]))

typedef struct {
    Method  method;
    IMP     orig;
    IMP     current;
    BOOL    installed;
} Slot;

static Slot     g_slots[SS_SPEC_COUNT];
static uint32_t g_installed, g_missing, g_mismatch;
static int      g_isSpringBoard = -1;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;

// ---------------------------------------------------------------- ABI 校验
static const char *s_unqual(const char *t) {
    while (*t && strchr("rnNoORV", *t)) ++t;
    return t;
}
static BOOL s_is_object(const char *t) {
    t = s_unqual(t);
    return strcmp(t, "@") == 0 || (t[0] == '@' && t[1] == '"');
}
static BOOL s_ddd_struct(const char *t) {
    const char *eq = strchr(t, '=');
    return t[0] == '{' && eq && strcmp(eq + 1, "ddd}") == 0;
}
static BOOL s_ret_ok(const char *raw, RetKind k) {
    const char *t = s_unqual(raw);
    switch (k) {
        case R_BOOL: return strcmp(t, @encode(BOOL)) == 0;
        case R_NIL:  return s_is_object(t);
        case R_VOID: return strcmp(t, "v") == 0;
        case R_UINT: return strcmp(t, "Q") == 0 || strcmp(t, "I") == 0 || strcmp(t, "L") == 0;
        case R_VEC3: return s_ddd_struct(t);
        default:     return NO;
    }
}
static BOOL s_arg_ok(Method m, unsigned idx, const char *want) {
    char buf[128] = {0};
    method_getArgumentType(m, idx, buf, sizeof(buf));
    if (buf[0] == 0) return NO;
    const char *t = s_unqual(buf);
    if (strcmp(want, "@") == 0)  return s_is_object(t);
    if (strcmp(want, "@?") == 0) return strncmp(t, "@?", 2) == 0;
    if (strcmp(want, "Q") == 0)  return strcmp(t, "Q") == 0 || strcmp(t, "I") == 0;
    return strcmp(t, want) == 0;
}
static BOOL s_sig_ok(Method m, const Spec *s) {
    if (method_getNumberOfArguments(m) != 2 + s->nargs) return NO;
    char rb[256] = {0};
    method_getReturnType(m, rb, sizeof(rb));
    if (rb[0] == 0) return NO;
    if (!s_ret_ok(rb, s->ret)) return NO;
    for (unsigned i = 0; i < s->nargs; ++i)
        if (!s_arg_ok(m, 2 + i, s->args[i])) return NO;
    return YES;
}

// ---------------------------------------------------------------- 状态应用
static BOOL s_is_springboard(void) {
    if (g_isSpringBoard < 0) {
        NSString *n = [[NSProcessInfo processInfo] processName];
        g_isSpringBoard = [n isEqualToString:@"SpringBoard"] ? 1 : 0;
    }
    return g_isSpringBoard == 1;
}

// 计算本进程当前应生效的屏蔽位：0 表示全部放行
static uint32_t s_effective_mask(void) {
    SSConfig c = SSReadConfig();
    if (!c.enabled) return 0;
    // SpringBoard 需要独立开关；普通 App 还要过白名单（appsOnly 打开时）
    if (s_is_springboard()) {
        return c.springboard ? c.mask : 0;
    }
    if (!SSProcessAllowed()) return 0;
    return c.mask;
}

static BOOL s_blocked(uint32_t bit, uint32_t mask) {
    return bit != 0 && (mask & bit) != 0;
}

// 把每条 Hook 设置到目标实现；只有状态变化时才真正调用
// method_setImplementation。返回本次切换的条目数。
static uint32_t s_apply(uint32_t mask) {
    uint32_t changed = 0;
    pthread_mutex_lock(&g_lock);
    for (size_t i = 0; i < SS_SPEC_COUNT; ++i) {
        Slot *sl = &g_slots[i];
        if (!sl->installed) continue;
        IMP want = s_blocked(g_specs[i].bit, mask) ? g_specs[i].blockedImp : sl->orig;
        if (sl->current == want) continue;
        method_setImplementation(sl->method, want);   // 不信任返回值：原实现已单独保存
        sl->current = want;
        changed++;
    }
    pthread_mutex_unlock(&g_lock);
    return changed;
}

void SSEnsureInstalled(void);
void SSEnsureInstalled(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        for (size_t i = 0; i < SS_SPEC_COUNT; ++i) {
            const Spec *s = &g_specs[i];
            Class cls = objc_getClass(s->cls);
            if (!cls) { g_missing++; continue; }
            SEL sel = sel_registerName(s->sel);
            Method m = s->clsMethod ? class_getClassMethod(cls, sel)
                                    : class_getInstanceMethod(cls, sel);
            if (!m) { g_missing++; continue; }
            if (!s_sig_ok(m, s)) { g_mismatch++; continue; }
            g_slots[i].method = m;
            g_slots[i].orig = method_getImplementation(m);
            g_slots[i].current = g_slots[i].orig;
            g_slots[i].installed = YES;
            g_installed++;
        }
        s_apply(s_effective_mask());
        syslog(LOG_NOTICE, "[JiboSensor %s] hooks=%u/%zu missing=%u abi_skipped=%u mask=0x%x app=%s",
               SS_VERSION.UTF8String, g_installed, SS_SPEC_COUNT, g_missing, g_mismatch,
               s_effective_mask(), SSProcessBundleID().UTF8String ?: "?");
    });
}

BOOL SSHooksInstalled(void) { return g_installed > 0; }
uint32_t SSHookInstalledCount(void) { return g_installed; }
uint32_t SSHookMissingCount(void) { return g_missing; }
uint32_t SSHookMismatchCount(void) { return g_mismatch; }

void SSReportStatus(void);
void SSReportStatus(void) {
    CFStringRef d = CFStringCreateWithCString(NULL, SS_STATUS, kCFStringEncodingUTF8);
    NSDictionary *report = @{ @"installed": @(g_installed),
                              @"total": @(SS_SPEC_COUNT),
                              @"missing": @(g_missing),
                              @"abi_skipped": @(g_mismatch),
                              @"mask": @(s_effective_mask()),
                              @"version": SS_VERSION,
                              @"pid": @(getpid()),
                              @"bundle": SSProcessBundleID() ?: @"?",
                              @"springboard": @(s_is_springboard()) };
    CFPreferencesSetAppValue(CFSTR("Report"),
                             (__bridge CFPropertyListRef)report, d);
    CFPreferencesAppSynchronize(d);
    CFRelease(d);
}

// ---------------------------------------------------------------- 变更响应
static void s_on_change(void) {
    uint32_t mask = s_effective_mask();
    uint32_t n = s_apply(mask);
    if (n) {
        syslog(LOG_NOTICE, "[JiboSensor] mask=0x%x switched=%u app=%s", mask, n,
               SSProcessBundleID().UTF8String ?: "?");
        SSReportStatus();
    }
}

__attribute__((constructor))
static void s_ctor(void) {
    @autoreleasepool {
        SSEnsureInstalled();

        // Darwin 通知：设置页保存后立刻生效
        static CFStringRef note;
        static dispatch_once_t onceN;
        dispatch_once(&onceN, ^{
            note = CFStringCreateWithCString(NULL, SS_CHANGED, kCFStringEncodingUTF8);
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            NULL, (CFNotificationCallback)s_on_change,
                                            note, NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
        });

        // 兜底轮询：只在状态变化时真正切换，平时开销是一次偏好读取
        dispatch_queue_t q = dispatch_queue_create("local.jibo.sensor.poll", NULL);
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
        // 10 秒兜底：Darwin 通知是主通道（毫秒级），这里只防通知在个别进程丢失。
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC),
                                  10 * NSEC_PER_SEC, 2 * NSEC_PER_SEC);
        dispatch_source_set_event_handler(timer, ^{ s_on_change(); });
        dispatch_resume(timer);
    }
}
// FNSTweak.m — 蜂鸟众包 超速屏蔽
// 目标 iOS 15.0–17.3.1；rootless / roothide 双引擎；不依赖 Substrate / ElleKit。
//
// ============ 为什么不能靠关传感器 ============
// 蜂鸟的超速判定走 GPS，与 CoreMotion 完全无关。二进制实证链路：
//   CLLocationManager 回调
//     → HBTrafficSafetySpeedDetectionManager -locationDidUpdated:
//       → CLLocation.speed / coordinate / speedAccuracy
//         → HBTrafficSafetySpeedPointModel setSpeed:/setLatitude:/setLongitude:
//           → HBTrafficSafetySpeedDetectionHelper -addOverSpeedPoint:
//             → _filterByConditionsSpeedPoints:overSpeedPointModel:baseRecordTime:
//               → _uploadOverSpeedInfoWithOverSpeedDetailModel:routesOneMinute:
//                 → calculationAverageSpeedWithCollectios:  ← 真正的判据
//                 → asyncXtopRequest（iOverSpeed.uploadOverSpeedInfo）
//   CVUserSpace -calculateOverSpeedSignal: 里做阈值比较
//
// 所以关陀螺仪/加速度计对这个功能毫无作用。
//
// ============ 本插件的三层 ============
//   A 定位层：CLLocation.speed / speedAccuracy 恒 0；
//             并把两处"平均速度计算"类方法钉成 0.0
//             （这是判定真正用的数字，只要它为 0 就永远不会超速）
//   C 判定层：calculateOverSpeedSignal: 返回 nil；
//             addOverSpeedPoint: 不累积；_filterByConditions... 返回空；
//             shouldShowWarningForSpeed: 恒 NO；triggerOverSpeedWarning: 不处理
//   B 上报层：拦截 iOverSpeed 相关请求，避免服务器留新记录（在 FNSNet.m）
//
// 为什么不 hook CLLocationManagerDelegate：
//   delegate 是实现协议的任意类，没有固定类名，按类名 hook 无从下手；
//   而按 selector 全局 hook 会命中所有实现了该 selector 的类，风险外溢。
//   改为钉住"平均速度"这个数值出口，覆盖面更全且不外溢。
//
// 实现原则（与"季伯传感器"一致）：
//   1) 不用转发 trampoline，需要原实现时用单独保存的 IMP。
//   2) 安装前做完整类型编码校验，不符则跳过并计数，不猜偏移。
//   3) 状态变化才重装；Darwin 通知即时 + 15 秒兜底轮询。

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <CoreLocation/CoreLocation.h>
#import <objc/runtime.h>
#include <string.h>
#include <ctype.h>
#include <syslog.h>
#include <unistd.h>
#include <pthread.h>
#include <stdlib.h>
#include <sys/types.h>
#import "FNSShared.h"

// B 层在 FNSNet.m 里单独安装
void FNSNetInstall(void);
uint32_t FNSNetBlockedCount(void);

// ---------------------------------------------------------------- 配置缓存
static uint32_t g_mask = 0;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;

// 给 B 层（网络层）用的无锁快照：-async 是热路径，绝不能在那里读 CFPreferences
uint32_t FNSCurrentMask(void);

// 启动面包屑（定义在文件末尾，崩溃守卫要提前用）
static void fns_boot_mark(NSString *phase);
uint32_t FNSCurrentMask(void) {
    return __atomic_load_n(&g_mask, __ATOMIC_RELAXED);
}

static void fns_refresh(void) {
    FNSConfig c = FNSReadConfig();
    uint32_t m = c.enabled ? c.mask : 0;
    pthread_mutex_lock(&g_lock);
    __atomic_store_n(&g_mask, m, __ATOMIC_RELAXED);
    pthread_mutex_unlock(&g_lock);
}

// ---------------------------------------------------------------- 替换实现
// 原实现槽位（提前声明：fns_empty_filter 要回调原实现拿“同款”容器）
static IMP g_o_speed, g_o_speedAcc, g_o_avgVehicle, g_o_avgUtils;
static IMP g_o_signal, g_o_addPoint, g_o_filter, g_o_shouldShow, g_o_trigger;

// 命中打点：每个替换实现头几次被调用时写一行，
// 真机崩溃时看谁在崩前最后被调用，直接锁定是哪条 hook 引起的。
// 限 3 次，避免热路径（CLLocation.speed）刷爆文件。
#define FNS_HIT(name) do { \
    static int _c = 0; \
    if (_c < 3) { _c++; fns_boot_mark(@"hit:" name); } \
} while (0)

// A 层：速度恒 0
static double fns_zero_d(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return 0.0;
}

// A 层：平均速度恒 0（类方法，参数是数组）
static double fns_zero_avg(id self, SEL _cmd, id collections) {
    (void)self; (void)_cmd; (void)collections;
    FNS_HIT("avg");
    return 0.0;
}

// C 层：超速信号 = nil
static id fns_nil_signal(id self, SEL _cmd, id arg) {
    (void)self; (void)_cmd; (void)arg;
    FNS_HIT("signal");
    return nil;
}

// C 层：不累积超速点
static void fns_noop_id(id self, SEL _cmd, id arg) {
    (void)self; (void)_cmd; (void)arg;
    FNS_HIT("noop");
}

// C 层：条件筛选返回空数组
// 必须返回可变数组：真机实测调用方拿到结果后直接 -addObject:，
// 返回不可变 NSArray 会抛 unrecognized selector（-[__NSArrayI addObject:]）
// → 未捕获异常 → abort，表现就是冷启动 4 秒后闪退。
static id fns_empty_filter(id self, SEL _cmd, id points, id model, double base) {
    FNS_HIT("filter");
    // 先让原实现跑一遍，若它给的是可变数组，就地清空后**原对象**返回：
    // 调用方拿到的类与真正运行时完全一致，追加/删除都不会 unrecognized。
    @try {
        if (g_o_filter) {
            id r = ((id (*)(id, SEL, id, id, double))g_o_filter)(self, _cmd, points, model, base);
            if ([r isKindOfClass:[NSMutableArray class]]) {
                [(NSMutableArray *)r removeAllObjects];
                return r;
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return [NSMutableArray array];
}

// 崩溃守卫：把「unrecognized selector」从 abort 降级为一条面包屑。
// 只做记录 + 吞掉，不改变正常消息路径；目的是即使还有未知选择器，
// App 也能起来，并且 fns-boot.txt 里能直接看到是谁调了什么。
static void fns_dnr(id self, SEL _cmd, SEL aSelector) {
    @try {
        fns_boot_mark([NSString stringWithFormat:@"unrecognized [%@ %@]",
                       NSStringFromClass([self class]) ?: @"<nil-class>",
                       NSStringFromSelector(aSelector) ?: @"<nil-sel>"]);
    } @catch (NSException *e) {
        (void)e;
    }
}

// C 层：恒定不弹提示
static BOOL fns_no_show(id self, SEL _cmd, double speed) {
    (void)self; (void)_cmd; (void)speed;
    FNS_HIT("show");
    return NO;
}

// ---------------------------------------------------------------- 规则表
typedef struct {
    const char *cls;
    const char *sel;
    BOOL        clsMethod;
    const char *types;      // 期望类型编码（严格匹配）
    uint32_t    bit;
    IMP         repl;
    IMP        *origSlot;
} Rule;

static Rule g_rules[] = {
    // ---- A 层：速度/时间源头 ----
    {"CLLocation", "speed", NO, "d16@0:8",
     FNS_SPEED_ZERO, (IMP)fns_zero_d, &g_o_speed},
    {"CLLocation", "speedAccuracy", NO, "d16@0:8",
     FNS_SPEED_ZERO, (IMP)fns_zero_d, &g_o_speedAcc},
    // 判定真正比较的是"平均速度"，把两处计算出口都钉成 0
    {"HBVehicleSpeedDetectionManager", "calculationAverageSpeedWithCollectios:", YES,
     "d24@0:8@16", FNS_DRIFT_LIMIT, (IMP)fns_zero_avg, &g_o_avgVehicle},
    {"HBTrafficSafetyUtils", "calculationAverageSpeedWithCollectios:", YES,
     "d24@0:8@16", FNS_DRIFT_LIMIT, (IMP)fns_zero_avg, &g_o_avgUtils},

    // ---- C 层：判定与 UI ----
    {"CVUserSpace", "calculateOverSpeedSignal:", NO, "@24@0:8@16",
     FNS_KILL_SIGNAL, (IMP)fns_nil_signal, &g_o_signal},
    {"HBTrafficSafetySpeedDetectionHelper", "addOverSpeedPoint:", NO, "v24@0:8@16",
     FNS_KILL_SIGNAL, (IMP)fns_noop_id, &g_o_addPoint},
    {"HBTrafficSafetySpeedDetectionHelper",
     "_filterByConditionsSpeedPoints:overSpeedPointModel:baseRecordTime:", NO,
     "@40@0:8@16@24d32", FNS_KILL_SIGNAL, (IMP)fns_empty_filter, &g_o_filter},
    {"HBOverSpeedWarningManager", "shouldShowWarningForSpeed:", NO, "B24@0:8d16",
     FNS_KILL_UI, (IMP)fns_no_show, &g_o_shouldShow},
    {"HBOverSpeedWarningManager", "triggerOverSpeedWarning:", NO, "v24@0:8@16",
     FNS_KILL_UI, (IMP)fns_noop_id, &g_o_trigger},
};

#define FNS_RULE_COUNT (sizeof(g_rules) / sizeof(g_rules[0]))

static Method   g_methods[FNS_RULE_COUNT];
static IMP      g_current[FNS_RULE_COUNT];
static BOOL     g_installed[FNS_RULE_COUNT];
// 每条规则最终的落点：ok / missing / mismatch，写进报告，版本改名时一眼看出是哪条
static const char *g_rule_state[FNS_RULE_COUNT];
static uint32_t g_ok, g_missing, g_mismatch;

// ---------------------------------------------------------------- 类型校验
static const char *fns_unqual(const char *t) {
    while (*t && strchr("rnNoORV", *t)) ++t;
    return t;
}

// 只比较类型字符，忽略数字/偏移/引号内类名等实现细节
static BOOL fns_types_match(Method m, const char *want) {
    const char *have = method_getTypeEncoding(m);
    if (!have) return NO;
    const char *h = fns_unqual(have);
    const char *w = fns_unqual(want);
    while (*h && *w) {
        if (isdigit((unsigned char)*h)) { ++h; continue; }
        if (isdigit((unsigned char)*w)) { ++w; continue; }
        if (*h == '"') {
            while (*h && *h != '"') ++h;
            if (*h) ++h;
            while (*w && *w != '"') ++w;
            if (*w) ++w;
            continue;
        }
        if (*h != *w) return NO;
        ++h; ++w;
    }
    return (*h == 0 && *w == 0);
}

// ---------------------------------------------------------------- 安装与切换
static void fns_install(void) {
    for (size_t i = 0; i < FNS_RULE_COUNT; ++i) {
        Rule *r = &g_rules[i];
        if (g_installed[i]) continue;
        Class cls = objc_getClass(r->cls);
        if (!cls) { g_missing++; g_rule_state[i] = "missingClass"; continue; }
        SEL sel = sel_registerName(r->sel);
        Method m = r->clsMethod ? class_getClassMethod(cls, sel)
                                : class_getInstanceMethod(cls, sel);
        if (!m) { g_missing++; g_rule_state[i] = "missingSel"; continue; }
        if (!fns_types_match(m, r->types)) { g_mismatch++; g_rule_state[i] = "mismatch"; continue; }
        g_methods[i] = m;
        *(r->origSlot) = method_getImplementation(m);
        g_current[i] = *(r->origSlot);
        g_installed[i] = YES;
        g_rule_state[i] = "ok";
        g_ok++;
    }
}

static void fns_apply_now(void);
static void fns_apply_now(void) {
    uint32_t mask = FNSCurrentMask();
    uint32_t changed = 0;
    pthread_mutex_lock(&g_lock);
    for (size_t i = 0; i < FNS_RULE_COUNT; ++i) {
        if (!g_installed[i]) continue;
        Rule *r = &g_rules[i];
        IMP want = (mask & r->bit) ? r->repl : *(r->origSlot);
        if (g_current[i] == want) continue;
        method_setImplementation(g_methods[i], want);   // 不信任返回值
        g_current[i] = want;
        changed++;
    }
    pthread_mutex_unlock(&g_lock);
    if (changed) {
        syslog(LOG_NOTICE, "[FengNiao Overspeed] mask=0x%x switched=%u", mask, changed);
    }
}

// ---------------------------------------------------------------- 状态上报
// 三条路同时写，任一条通就能在设置页看到：
//   1) CFPreferences（cfprefsd；设置页最常走这条）
//   2) /var/mobile/Library/Preferences/*.report.plist（绕过 cfprefsd）
//   3) 宿主 App 沙盒里的 Documents/fns-report.plist（一定写得进去，Filza 可查）
// 报告里带 bundle / exec / appVer / 每条规则的状态 / 同名关联类，
// 这样"没注入"和"注入了但方法改名"能一次分开。
static NSString *fns_related_classes(void) {
    static NSString *cache = nil;
    if (cache) return cache;
    NSMutableArray *hit = [NSMutableArray array];
    @try {
        int count = objc_getClassList(NULL, 0);
        if (count > 0) {
            Class *classes = (Class *)calloc((size_t)count, sizeof(Class));
            if (classes) {
                count = objc_getClassList(classes, count);
                for (int i = 0; i < count && hit.count < 24; ++i) {
                    const char *n = class_getName(classes[i]);
                    if (!n) continue;
                    if (!(strstr(n, "OverSpeed") || strstr(n, "SpeedDetection") ||
                          strstr(n, "TrafficSafety") || strstr(n, "CVUserSpace"))) {
                        continue;
                    }
                    // Swift/混淆类名可能是非 UTF-8，stringWithUTF8String: 会返回 nil，
                    // 直接 addObject:nil 就是启动期 NSInvalidArgumentException。
                    NSString *s = [NSString stringWithUTF8String:n];
                    [hit addObject:(s ?: @"<non-utf8>")];
                }
                free(classes);
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }
    cache = hit.count ? [hit componentsJoinedByString:@","] : @"";
    return cache;
}

static void fns_report_impl(void) {
    NSBundle *main = [NSBundle mainBundle];
    NSString *bid = main.bundleIdentifier ?: @"?";
    NSString *exec = main.infoDictionary[@"CFBundleExecutable"] ?: @"?";
    NSString *appVer = main.infoDictionary[@"CFBundleShortVersionString"] ?: @"?";
    BOOL inPrefs = [bid isEqualToString:@"com.apple.Preferences"];

    NSMutableArray *bad = [NSMutableArray array];
    for (size_t i = 0; i < FNS_RULE_COUNT; ++i) {
        if (g_rule_state[i] && strcmp(g_rule_state[i], "ok") != 0) {
            [bad addObject:[NSString stringWithFormat:@"%s · %s",
                            g_rules[i].sel, g_rule_state[i]]];
        }
    }
    NSDictionary *rep = @{ @"version": FNS_VERSION,
                           @"pid": @(getpid()),
                           @"bundle": bid,
                           @"exec": exec,
                           @"appVer": appVer,
                           @"installed": @(g_ok),
                           @"total": @(FNS_RULE_COUNT),
                           @"missing": @(g_missing),
                           @"mismatch": @(g_mismatch),
                           @"mask": @(FNSCurrentMask()),
                           @"netBlocked": @(FNSNetBlockedCount()),
                           @"related": fns_related_classes(),
                           @"bad": bad,
                           @"ts": @((double)[[NSDate date] timeIntervalSince1970]) };
    NSString *key = inPrefs ? @"SelfReport" : @"AppReport";

    // 1) cfprefsd
    CFStringRef d = CFStringCreateWithCString(NULL, FNS_STATUS, kCFStringEncodingUTF8);
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)rep, d);
    CFPreferencesAppSynchronize(d);
    CFRelease(d);

    // 2) 共享文件：先问目录是否真的可写，不可写就跳过。
    //    沙盒里直接撞写会被拒（甚至把启动期搞乱），先探权限再动手。
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in @[@"/var/mobile/Library/Preferences",
                            @"/var/jb/var/mobile/Library/Preferences",
                            @"/var/jb/tmp"]) {
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;
        if (![fm isWritableFileAtPath:dir]) continue;
        NSString *path = [dir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"local.jibo.fengniao.overspeed.report-%@.plist", key]];
        NSMutableDictionary *all = [NSMutableDictionary dictionary];
        NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:path];
        if ([old isKindOfClass:NSDictionary.class]) [all addEntriesFromDictionary:old];
        all[key] = rep;
        [all writeToFile:path atomically:YES];
    }

    // 3) 宿主沙盒 Documents（只有 App 进程写，Settings 自己不用）
    if (!inPrefs) {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                              NSUserDomainMask, YES) firstObject];
        if (docs.length > 0) {
            [rep writeToFile:[docs stringByAppendingPathComponent:@"fns-report.plist"]
                  atomically:YES];
        }
    }
}

// 诊断代码再出问题也不许把宿主带崩：整段包 @try
static void fns_report(void) {
    @try {
        fns_report_impl();
    } @catch (NSException *e) {
        syslog(LOG_ERR, "[FengNiao Overspeed] report failed: %s", e.reason.UTF8String ?: "?");
    }
}

// ---------------------------------------------------------------- 生命周期
// Darwin 通知即时刷新；15 秒轮询兜底（通知丢失、prefs 写延迟都能被追上）
// 诊断版每轮都落一次报告：时间戳会动，就能看出这个进程还活着、只是没被调用
static void fns_on_change(void) {
    fns_refresh();
    fns_apply_now();
    fns_report();
}

// 定时器必须是强引用：局部 dispatch_source_t 出了作用域就被释放，
// 定时器随之取消，兜底轮询会静默失效（只留 Darwin 通知那一条路）。
static dispatch_source_t g_poll_timer = NULL;

// 启动面包屑：写在宿主沙盒 Documents/fns-boot.txt，Filza 能直接看。
// 崩在哪一步，最后一行就是哪一步——真机没日志也能定位。
static void fns_boot_mark(NSString *phase) {
    @try {
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                              NSUserDomainMask, YES) firstObject];
        if (docs.length == 0) return;
        NSString *p = [docs stringByAppendingPathComponent:@"fns-boot.txt"];
        NSMutableString *log = [NSMutableString string];
        NSString *old = [NSString stringWithContentsOfFile:p
                                                  encoding:NSUTF8StringEncoding
                                                     error:NULL];
        if (old.length > 0) [log appendString:old];
        [log appendFormat:@"%@  %@  pid=%d\n", [NSDate date], phase, (int)getpid()];
        [log writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    } @catch (NSException *e) {
        (void)e;
    }
}

__attribute__((constructor))
static void fns_ctor(void) {
    @autoreleasepool {
        @try {
            fns_boot_mark([NSString stringWithFormat:@"ctor:enter v%@", FNS_VERSION]);
            fns_refresh();
            fns_boot_mark(@"ctor:config");

            // 崩溃守卫先装：此后任何未知选择器都只留一条面包屑，不再 abort。
            // 只在类型编码吻合时替换，避免动到别的实现。
            Method dnr = class_getInstanceMethod([NSObject class],
                                                 @selector(doesNotRecognizeSelector:));
            if (dnr && strcmp(method_getTypeEncoding(dnr), "v24@0:8:16") == 0) {
                method_setImplementation(dnr, (IMP)fns_dnr);
                fns_boot_mark(@"ctor:guard");
            }

            fns_install();
            fns_apply_now();
            fns_boot_mark([NSString stringWithFormat:@"ctor:hooks ok=%u missing=%u mismatch=%u",
                           g_ok, g_missing, g_mismatch]);
            FNSNetInstall();
            fns_boot_mark(@"ctor:net");
            fns_report();
            fns_boot_mark(@"ctor:report");
        } @catch (NSException *e) {
            fns_boot_mark([NSString stringWithFormat:@"ctor:exception %@", e.reason]);
        }

        syslog(LOG_NOTICE,
               "[FengNiao Overspeed %s] hooks=%u/%zu missing=%u mismatch=%u mask=0x%x",
               FNS_VERSION.UTF8String, g_ok, FNS_RULE_COUNT, g_missing, g_mismatch,
               FNSCurrentMask());

        static CFStringRef note;
        static dispatch_once_t onceN;
        dispatch_once(&onceN, ^{
            note = CFStringCreateWithCString(NULL, FNS_CHANGED, kCFStringEncodingUTF8);
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            NULL, (CFNotificationCallback)fns_on_change,
                                            note, NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
        });

        dispatch_queue_t q = dispatch_queue_create("local.jibo.fengniao.os.poll", NULL);
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC),
                                  15 * NSEC_PER_SEC, 3 * NSEC_PER_SEC);
        dispatch_source_set_event_handler(timer, ^{ fns_on_change(); });
        g_poll_timer = timer;             // 强引用，别删
        dispatch_resume(g_poll_timer);
        fns_boot_mark(@"ctor:done");
    }
}

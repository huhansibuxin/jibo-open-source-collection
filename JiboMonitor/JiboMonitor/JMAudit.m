#import "JMAudit.h"
#import "JMCollector.h"
#import "JMInventory.h"
#include <sys/stat.h>
#include <signal.h>
#include <spawn.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/wait.h>
extern char **environ;

@implementation JMAnomaly
@end

@implementation JMScanReport
- (NSString *)plainSummary {
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"扫描完成：检查 %lu 个进程 / %lu 个应用 / %lu 个插件\n",
        (unsigned long)_checkedProcs, (unsigned long)_checkedApps, (unsigned long)_checkedTweaks];
    [s appendFormat:@"整机健康分 %.0f / 100\n", _healthScore];
    [s appendFormat:@"严重 %lu 项，警告 %lu 项\n\n", (unsigned long)_criticalCount, (unsigned long)_warnCount];
    for (JMAnomaly *a in _anomalies) {
        NSString *tag = a.severity == JMSeverityCritical ? @"【严重】" :
                        (a.severity == JMSeverityWarn ? @"【警告】" : @"【提示】");
        [s appendFormat:@"%@%@\n  %@\n  建议：%@\n", tag, a.title, a.detail, a.suggestion];
    }
    return s;
}
@end

@implementation JMProtectEntry
@end

/* ================= 检测器 ================= */
@interface JMAnomalyDetector () {
    NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *> *_cpuHist;
    NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *> *_memHist;
    NSUInteger _samples;
}
@property (nonatomic, strong) NSArray<JMAnomaly *> *lastAnomalies;
@end

@implementation JMAnomalyDetector
+ (instancetype)shared {
    static JMAnomalyDetector *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [JMAnomalyDetector new]; });
    return s;
}
- (instancetype)init {
    if ((self = [super init])) {
        _cpuHist = [NSMutableDictionary new];
        _memHist = [NSMutableDictionary new];
    }
    return self;
}

- (void)push:(NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *> *)map
          key:(NSNumber *)key value:(double)v cap:(NSUInteger)cap {
    if (!key) return;
    NSMutableArray *arr = map[key];
    if (!arr) { arr = [NSMutableArray new]; map[key] = arr; }
    [arr addObject:@(v)];
    while (arr.count > cap) [arr removeObjectAtIndex:0];
}

- (void)feed:(NSArray<JMProcInfo *> *)procs apps:(NSArray<JMAppInfo *> *)apps tweaks:(NSArray<JMTweakInfo *> *)tweaks {
    _samples++;
    for (JMProcInfo *p in procs) {
        [self push:_cpuHist key:@(p.pid) value:p.cpuPercent cap:14];
        [self push:_memHist key:@(p.pid) value:(double)p.memPhys cap:14];
    }
    /* 清理已死进程 */
    NSMutableSet *alive = [NSMutableSet set];
    for (JMProcInfo *p in procs) [alive addObject:@(p.pid)];
    for (NSNumber *k in _cpuHist.allKeys) if (![alive containsObject:k]) [_cpuHist removeObjectForKey:k];
    for (NSNumber *k in _memHist.allKeys) if (![alive containsObject:k]) [_memHist removeObjectForKey:k];
}

- (double)avg:(NSArray<NSNumber *> *)a {
    if (a.count == 0) return 0;
    double s = 0; for (NSNumber *n in a) s += n.doubleValue;
    return s / a.count;
}
- (double)slope:(NSArray<NSNumber *> *)a {
    if (a.count < 3) return 0;
    NSUInteger n = a.count;
    double sx = 0, sy = 0, sxy = 0, sxx = 0;
    for (NSUInteger i = 0; i < n; i++) {
        double x = (double)i, y = a[i].doubleValue;
        sx += x; sy += y; sxy += x * y; sxx += x * x;
    }
    double denom = n * sxx - sx * sx;
    if (fabs(denom) < 1e-9) return 0;
    return (n * sxy - sx * sy) / denom;
}

- (JMScanReport *)analyzeWithSystem:(JMSystemInfo *)sys
                               procs:(NSArray<JMProcInfo *> *)procs
                                apps:(NSArray<JMAppInfo *> *)apps
                              tweaks:(NSArray<JMTweakInfo *> *)tweaks {
    NSMutableArray<JMAnomaly *> *list = [NSMutableArray array];
    uint64_t memTotal = sys.mem.total ?: 1;
    uint64_t diskTotal = sys.disk.total ?: 1;

    NSMutableDictionary<NSNumber *, JMAppInfo *> *appByPid = [NSMutableDictionary new];
    for (JMAppInfo *a in apps) if (a.pid > 0) appByPid[@(a.pid)] = a;

    /* --- 逐进程 --- */
    for (JMProcInfo *p in procs) {
        JMAppInfo *owner = appByPid[@(p.pid)];
        NSString *disp = owner.displayName.length ? owner.displayName : p.name;

        /* 1. CPU 长期满载 */
        NSArray *ch = _cpuHist[@(p.pid)];
        double avgCpu = [self avg:ch];
        if (_samples >= 4 && avgCpu > 45.0 && p.cpuPercent > 30.0) {
            JMAnomaly *a = [JMAnomaly new];
            a.kind = JMAnomalyCpuSpin;
            a.severity = avgCpu > 85 ? JMSeverityCritical : JMSeverityWarn;
            a.title = [NSString stringWithFormat:@"%@ CPU 持续高位", disp];
            a.detail = [NSString stringWithFormat:@"近 %lu 次采样均值 %.0f%%（当前 %.0f%%），单进程占用 %.1f 个核心",
                        (unsigned long)ch.count, avgCpu, p.cpuPercent, p.cpuPercent / 100.0];
            a.suggestion = @"确认是否为后台刷新/计算任务；持续不解可结束进程（保护名单中的进程已自动跳过）";
            a.pid = p.pid; a.bundleId = owner.bundleId;
            a.score = MIN(100, avgCpu);
            a.killable = p.pid != getpid();
            a.isProcess = YES; a.icon = owner.icon;
            a.metricText = [NSString stringWithFormat:@"CPU %.0f%%", p.cpuPercent];
            [list addObject:a];
        }

        /* 2. 内存异常 */
        if (p.memPhys > 0) {
            double ratio = (double)p.memPhys / (double)memTotal;
            if (ratio > 0.22 || p.memPhys > 900ull * 1024 * 1024) {
                JMAnomaly *a = [JMAnomaly new];
                a.kind = JMAnomalyMemoryHog;
                a.severity = ratio > 0.35 ? JMSeverityCritical : JMSeverityWarn;
                a.title = [NSString stringWithFormat:@"%@ 内存占用过大", disp];
                a.detail = [NSString stringWithFormat:@"物理占用 %.0f MB，占整机 %.1f%%",
                            p.memPhys / 1048576.0, ratio * 100];
                a.suggestion = @"大型应用/游戏属正常；若为后台应用可结束进程释放内存";
                a.pid = p.pid; a.bundleId = owner.bundleId;
                a.score = MIN(100, ratio * 200);
                a.killable = p.pid != getpid();
                a.isProcess = YES; a.icon = owner.icon;
                a.metricText = [NSString stringWithFormat:@"%.0f MB", p.memPhys / 1048576.0];
                [list addObject:a];
            }
        }

        /* 3. 内存泄漏趋势 */
        NSArray *mh = _memHist[@(p.pid)];
        if (mh.count >= 6) {
            double sl = [self slope:mh];   // bytes / 采样
            if (sl > 1.2 * 1024 * 1024) {  // 每次采样增长 >1.2MB
                JMAnomaly *a = [JMAnomaly new];
                a.kind = JMAnomalyMemoryLeak;
                a.severity = sl > 6 * 1024 * 1024 ? JMSeverityCritical : JMSeverityWarn;
                a.title = [NSString stringWithFormat:@"%@ 内存疑似泄漏", disp];
                a.detail = [NSString stringWithFormat:@"每次采样增长约 %.1f MB，%lu 次累计 %.0f MB",
                            sl / 1048576.0, (unsigned long)mh.count,
                            (((NSNumber *)mh.lastObject).doubleValue - ((NSNumber *)mh.firstObject).doubleValue) / 1048576.0];
                a.suggestion = @"重启该应用可释放；插件导致的泄漏请检查该应用注入的插件";
                a.pid = p.pid; a.bundleId = owner.bundleId;
                a.score = MIN(100, sl / (6 * 1048576.0) * 100);
                a.killable = p.pid != getpid();
                a.isProcess = YES; a.icon = owner.icon;
                a.metricText = [NSString stringWithFormat:@"+%.1f MB/次", sl / 1048576.0];
                [list addObject:a];
            }
        }

        /* 4. 真实能耗异常 */
        if (p.hasEnergy && p.energyJoules > 0.2) {
            JMAnomaly *a = [JMAnomaly new];
            a.kind = JMAnomalyEnergyDrain;
            a.severity = p.energyJoules > 2.0 ? JMSeverityCritical : JMSeverityWarn;
            a.title = [NSString stringWithFormat:@"%@ 耗电偏高", disp];
            a.detail = [NSString stringWithFormat:@"内核计费能耗 %.3f J，耗电指数 %.0f/100",
                        p.energyJoules, p.powerScore];
            a.suggestion = @"高能耗常伴随高 CPU/GPU；可限制后台刷新或结束进程";
            a.pid = p.pid; a.bundleId = owner.bundleId;
            a.score = p.powerScore;
            a.killable = p.pid != getpid();
            a.isProcess = YES; a.icon = owner.icon;
            a.metricText = [NSString stringWithFormat:@"%.2f J", p.energyJoules];
            [list addObject:a];
        }

        /* 5. 僵尸 / 孤儿 */
        if (p.ppid == 1 && p.isApp == NO && [p.owner isEqualToString:@"root"] &&
            p.cpuPercent < 0.5 && p.memPhys < 8ull * 1024 * 1024 && p.uptime > 60) {
            JMAnomaly *a = [JMAnomaly new];
            a.kind = JMAnomalyZombie;
            a.severity = JMSeverityInfo;
            a.title = [NSString stringWithFormat:@"孤儿进程 %@", p.name];
            a.detail = [NSString stringWithFormat:@"PID %d 父进程已退出，内存 %.1f MB，运行 %.0f 分钟",
                        p.pid, p.memPhys / 1048576.0, p.uptime / 60];
            a.suggestion = @"无实际用途的残留进程可安全结束";
            a.pid = p.pid;
            a.score = 20;
            a.killable = p.pid != getpid();
            a.isProcess = YES;
            a.metricText = [NSString stringWithFormat:@"PID %d", p.pid];
            [list addObject:a];
        }
    }

    /* 6. 整机热压力 */
    if (sys.thermalState >= 2 || sys.thermalLevel > 70) {
        JMAnomaly *a = [JMAnomaly new];
        a.kind = JMAnomalyThermalCritical;
        a.severity = sys.thermalState == 3 ? JMSeverityCritical : JMSeverityWarn;
        a.title = @"机身热压力过高";
        a.detail = [NSString stringWithFormat:@"系统热压力等级 %d，热度指数 %.0f/100，负载 %.2f %.2f %.2f",
                    sys.thermalState, sys.thermalLevel, sys.load1, sys.load5, sys.load15];
        a.suggestion = @"结束高 CPU 进程、暂停充电或降低屏幕亮度可快速降温";
        a.score = sys.thermalLevel;
        a.isProcess = NO;
        a.metricText = [NSString stringWithFormat:@"热度 %.0f", sys.thermalLevel];
        [list addObject:a];
    }

    /* 7. 存储大户 */
    for (JMAppInfo *a0 in apps) {
        double ratio = (double)a0.totalSize / (double)diskTotal;
        if (a0.totalSize > 2ull * 1024 * 1024 * 1024 || ratio > 0.06) {
            JMAnomaly *a = [JMAnomaly new];
            a.kind = JMAnomalyDiskHog;
            a.severity = a0.totalSize > 8ull * 1024 * 1024 * 1024 ? JMSeverityWarn : JMSeverityInfo;
            a.title = [NSString stringWithFormat:@"%@ 占用存储 %.1f GB", a0.displayName, a0.totalSize / 1073741824.0];
            a.detail = [NSString stringWithFormat:@"包体 %.1f MB + 数据 %.1f MB",
                        a0.bundleSize / 1048576.0, a0.dataSize / 1048576.0];
            a.suggestion = @"清理应用内缓存或在系统设置里删除数据";
            a.bundleId = a0.bundleId;
            a.score = MIN(100, a0.totalSize / (8.0 * 1073741824.0) * 100);
            a.isProcess = NO; a.icon = a0.icon;
            a.metricText = [NSString stringWithFormat:@"%.1f GB", a0.totalSize / 1073741824.0];
            [list addObject:a];
        }
    }

    /* 8. 流量大户 */
    for (JMAppInfo *a0 in apps) {
        if (a0.netTotal > 300ull * 1024 * 1024) {
            JMAnomaly *a = [JMAnomaly new];
            a.kind = JMAnomalyNetHog;
            a.severity = a0.netTotal > 2ull * 1024 * 1024 * 1024 ? JMSeverityCritical : JMSeverityWarn;
            a.title = [NSString stringWithFormat:@"%@ 流量消耗偏大", a0.displayName];
            a.detail = [NSString stringWithFormat:@"累计 %.1f MB", a0.netTotal / 1048576.0];
            a.suggestion = @"关闭该应用后台网络权限，或使用蜂窝数据时限制其联网";
            a.bundleId = a0.bundleId;
            a.score = MIN(100, a0.netTotal / (2.0 * 1073741824.0) * 100);
            a.isProcess = NO; a.icon = a0.icon;
            a.metricText = [NSString stringWithFormat:@"%.1f MB", a0.netTotal / 1048576.0];
            [list addObject:a];
        }
    }

    /* 9. 崩溃日志堆积 */
    if (sys.crashCount >= 20) {
        JMAnomaly *a = [JMAnomaly new];
        a.kind = JMAnomalyCrashLoop;
        a.severity = sys.crashCount >= 60 ? JMSeverityCritical : JMSeverityWarn;
        a.title = @"崩溃日志堆积";
        a.detail = [NSString stringWithFormat:@"CrashReporter 中 %lu 份日志，可能存在反复崩溃的进程",
                    (unsigned long)sys.crashCount];
        a.suggestion = @"逐份核对崩溃进程名，定位异常插件后卸载";
        a.score = MIN(100, sys.crashCount * 1.5);
        a.isProcess = NO;
        a.metricText = [NSString stringWithFormat:@"%lu 份", (unsigned long)sys.crashCount];
        [list addObject:a];
    }

    /* 10. 插件冲突：同一 App 注入多个插件 */
    NSMutableDictionary<NSString *, NSMutableArray<JMTweakInfo *> *> *byTarget = [NSMutableDictionary new];
    for (JMTweakInfo *t in tweaks) {
        if (!t.filterDesc.length) continue;
        for (NSString *b in [t.filterDesc componentsSeparatedByString:@", "]) {
            NSString *k = [b stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (!k.length) continue;
            NSMutableArray *arr = byTarget[k];
            if (!arr) { arr = [NSMutableArray new]; byTarget[k] = arr; }
            [arr addObject:t];
        }
    }
    for (NSString *bid in byTarget) {
        NSArray *ts = byTarget[bid];
        if (ts.count < 3) continue;
        JMAnomaly *a = [JMAnomaly new];
        a.kind = JMAnomalyTweakConflict;
        a.severity = ts.count >= 5 ? JMSeverityWarn : JMSeverityInfo;
        NSMutableString *nm = [NSMutableString string];
        for (JMTweakInfo *t in [ts subarrayWithRange:NSMakeRange(0, MIN(6u, ts.count))]) {
            [nm appendFormat:@"%@ ", t.name];
        }
        a.title = [NSString stringWithFormat:@"%@ 注入了 %lu 个插件", bid, (unsigned long)ts.count];
        a.detail = nm;
        a.suggestion = @"注入插件过多会叠加发热与内存开销，建议按需保留";
        a.bundleId = bid;
        a.score = MIN(100, ts.count * 14.0);
        a.isProcess = NO;
        a.metricText = [NSString stringWithFormat:@"%lu 个", (unsigned long)ts.count];
        [list addObject:a];
    }

    /* 11. 未登记 dylib */
    for (JMTweakInfo *t in tweaks) {
        if ([t.section isEqualToString:@"未登记 dylib"]) {
            JMAnomaly *a = [JMAnomaly new];
            a.kind = JMAnomalyStrayDylib;
            a.severity = JMSeverityWarn;
            a.title = [NSString stringWithFormat:@"残留 dylib：%@", t.name];
            a.detail = [NSString stringWithFormat:@"%.1f KB，位于 %@", t.dylibSize / 1024.0, t.dylibPath ?: @"?"];
            a.suggestion = @"不在 dpkg 数据库内的 dylib 通常是卸载残留，可删除避免连锁注入";
            a.score = 45;
            a.isProcess = NO;
            a.metricText = [NSString stringWithFormat:@"%.0f KB", t.dylibSize / 1024.0];
            [list addObject:a];
        }
    }

    /* 12. 后台驻留高耗 */
    for (JMAppInfo *a0 in apps) {
        if (!a0.isRunning || !a0.proc) continue;
        if (a0.proc.cpuPercent > 8 && a0.proc.cpuPercent < 45) {
            JMAnomaly *a = [JMAnomaly new];
            a.kind = JMAnomalyBgDrain;
            a.severity = JMSeverityInfo;
            a.title = [NSString stringWithFormat:@"%@ 后台仍有活动", a0.displayName];
            a.detail = [NSString stringWithFormat:@"CPU %.1f%%，内存 %.0f MB",
                        a0.proc.cpuPercent, a0.proc.memPhys / 1048576.0];
            a.suggestion = @"非常用应用可结束进程，减少静默耗电";
            a.pid = a0.pid; a.bundleId = a0.bundleId;
            a.score = a0.proc.cpuPercent;
            a.killable = YES;
            a.isProcess = YES; a.icon = a0.icon;
            a.metricText = [NSString stringWithFormat:@"CPU %.1f%%", a0.proc.cpuPercent];
            [list addObject:a];
        }
    }

    [list sortUsingComparator:^NSComparisonResult(JMAnomaly *a, JMAnomaly *b) {
        if (a.severity != b.severity) return a.severity > b.severity ? NSOrderedAscending : NSOrderedDescending;
        if (fabs(a.score - b.score) > 0.01) return a.score > b.score ? NSOrderedAscending : NSOrderedDescending;
        return [a.title localizedCompare:b.title];
    }];

    JMScanReport *r = [JMScanReport new];
    r.anomalies = list;
    r.scannedAt = [NSDate timeIntervalSinceReferenceDate];
    r.checkedProcs = procs.count;
    r.checkedApps = apps.count;
    r.checkedTweaks = tweaks.count;
    NSUInteger crit = 0, warn = 0;
    double penalty = 0;
    for (JMAnomaly *a in list) {
        if (a.severity == JMSeverityCritical) { crit++; penalty += 9; }
        else if (a.severity == JMSeverityWarn) { warn++; penalty += 3.5; }
        else penalty += 1;
    }
    r.criticalCount = crit;
    r.warnCount = warn;
    r.healthScore = MAX(0.0, MIN(100.0, 100.0 - penalty));
    self.lastAnomalies = list;
    return r;
}
@end

/* ================= 进程保护 ================= */
@implementation JMProtector {
    NSMutableDictionary<NSString *, JMProtectEntry *> *_map;
}
+ (instancetype)shared {
    static JMProtector *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [JMProtector new]; });
    return s;
}
- (instancetype)init {
    if ((self = [super init])) {
        _map = [NSMutableDictionary new];
        [self reload];
    }
    return self;
}
- (NSArray<JMProtectEntry *> *)entries {
    return [_map.allValues sortedArrayUsingComparator:^NSComparisonResult(JMProtectEntry *a, JMProtectEntry *b) {
        return [a.displayName localizedCompare:b.displayName];
    }];
}
- (NSString *)protectFilePath {
    return @"/var/mobile/Library/Preferences/com.jibo.monitor.protect.plist";
}
- (void)reload {
    [_map removeAllObjects];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self protectFilePath]];
    for (NSString *bid in d) {
        JMProtectEntry *e = [JMProtectEntry new];
        e.bundleId = bid;
        e.displayName = d[bid][@"name"] ?: bid;
        e.pid = [d[bid][@"pid"] intValue];
        e.addedAt = [d[bid][@"addedAt"] doubleValue];
        e.respawnCount = [d[bid][@"respawn"] unsignedIntegerValue];
        _map[bid] = e;
    }
}
- (void)flush {
    NSMutableDictionary *d = [NSMutableDictionary new];
    for (JMProtectEntry *e in _map.allValues) {
        d[e.bundleId] = @{ @"name": e.displayName ?: e.bundleId,
                           @"pid": @(e.pid),
                           @"addedAt": @(e.addedAt),
                           @"respawn": @(e.respawnCount) };
    }
    [d writeToFile:[self protectFilePath] atomically:YES];
    /* 同步给守护进程 */
    NSString *dp = @"/var/mobile/Library/Preferences/com.jibo.monitor.protect.sync";
    NSMutableString *s = [NSMutableString string];
    for (JMProtectEntry *e in _map.allValues) {
        [s appendFormat:@"%@\n", e.bundleId];
    }
    [s writeToFile:dp atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
- (BOOL)addProtection:(NSString *)bundleId name:(NSString *)name {
    if (!bundleId.length) return NO;
    if (_map[bundleId]) return YES;
    JMProtectEntry *e = [JMProtectEntry new];
    e.bundleId = bundleId;
    e.displayName = name.length ? name : bundleId;
    e.addedAt = [NSDate timeIntervalSinceReferenceDate];
    _map[bundleId] = e;
    [self flush];
    return YES;
}
- (BOOL)removeProtection:(NSString *)bundleId {
    if (!_map[bundleId]) return NO;
    [_map removeObjectForKey:bundleId];
    [self flush];
    return YES;
}
- (BOOL)isProtected:(NSString *)bundleId {
    return bundleId.length && _map[bundleId] != nil;
}
- (BOOL)daemonRunning {
    NSString *pidFile = @"/var/mobile/Library/Preferences/com.jibo.monitor.protect.pid";
    NSString *txt = [NSString stringWithContentsOfFile:pidFile encoding:NSUTF8StringEncoding error:nil];
    int pid = txt.intValue;
    if (pid <= 0) return NO;
    return kill(pid, 0) == 0;
}
- (void)setDaemonEnabled:(BOOL)on {
    NSString *helper = [JMRootBridge helperPath];
    NSMutableArray *args = [NSMutableArray arrayWithObject:(on ? @"protect-start" : @"protect-stop")];
    [JMRootBridge runJSON:args timeout:6.0];
    (void)helper;
}
@end

/* ================= root 助手桥 ================= */
@implementation JMRootBridge
+ (NSString *)helperPath {
    NSArray *cands = @[
        @"/var/jb/usr/bin/jibo-jmctl",
        @"/usr/bin/jibo-jmctl",
        @"/var/jb/usr/local/bin/jmctl",
        @"/usr/local/bin/jmctl",
        @"/var/jb/Applications/JiboMonitor.app/jmctl",
    ];
    for (NSString *c in cands) {
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:c]) return c;
    }
    return cands.firstObject;
}
+ (BOOL)available {
    NSString *p = [self helperPath];
    return p.length && [[NSFileManager defaultManager] isExecutableFileAtPath:p];
}

/* 以 root 跑命助手：优先 sudo -n、其次直接 exec（若本进程已是 root） */
static NSDictionary *jm_run_cmd(NSArray<NSString *> *argv, NSTimeInterval timeoutSec) {
    if (argv.count == 0) return nil;
    int fds[2];
    if (pipe(fds) != 0) return nil;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&fa, fds[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&fa, fds[0]);
    posix_spawn_file_actions_addclose(&fa, fds[1]);

    NSUInteger n = argv.count;
    char **args = calloc(n + 1, sizeof(char *));
    for (NSUInteger i = 0; i < n; i++) args[i] = strdup(argv[i].UTF8String);
    args[n] = NULL;

    pid_t pid = 0;
    int rc = posix_spawn(&pid, args[0], &fa, NULL, args, environ);
    posix_spawn_file_actions_destroy(&fa);
    for (NSUInteger i = 0; i < n; i++) free(args[i]);
    free(args);
    if (rc != 0) { close(fds[0]); close(fds[1]); return nil; }

    close(fds[1]);
    NSMutableData *data = [NSMutableData data];
    fcntl(fds[0], F_SETFL, O_NONBLOCK);
    NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
    char buf[4096];
    int status = 0;
    while (1) {
        ssize_t r = read(fds[0], buf, sizeof(buf));
        if (r > 0) { [data appendBytes:buf length:r]; continue; }
        if (r == 0) break;
        pid_t w = waitpid(pid, &status, WNOHANG);
        if (w == pid) {
            while ((r = read(fds[0], buf, sizeof(buf))) > 0) [data appendBytes:buf length:r];
            break;
        }
        if ([NSDate timeIntervalSinceReferenceDate] - start > timeoutSec) {
            kill(pid, SIGKILL);
            break;
        }
        usleep(20000);
    }
    close(fds[0]);
    NSString *out = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    return @{ @"out": out, @"status": @(WIFEXITED(status) ? WEXITSTATUS(status) : -1) };
}

+ (nullable NSDictionary *)runJSON:(NSArray<NSString *> *)args timeout:(NSTimeInterval)to {
    NSString *helper = [self helperPath];
    if (![self available]) return @{ @"error": @"助手未安装" };
    NSMutableArray *argv = [NSMutableArray array];
    if (geteuid() != 0) {
        /* 通过 sudo -n 提权；无 sudo 则尝试 jb 提供的 sudo */
        NSArray *sudos = @[ @"/var/jb/usr/bin/sudo", @"/usr/bin/sudo" ];
        NSString *sudo = nil;
        for (NSString *s in sudos) if ([[NSFileManager defaultManager] isExecutableFileAtPath:s]) { sudo = s; break; }
        if (!sudo) return @{ @"error": @"缺少 sudo，助手无法提权" };
        [argv addObjectsFromArray:@[ sudo, @"-n", helper ]];
    } else {
        [argv addObject:helper];
    }
    [argv addObjectsFromArray:args];
    NSDictionary *r = jm_run_cmd(argv, to);
    if (!r) return @{ @"error": @"启动失败" };
    NSString *out = r[@"out"];
    NSData *d = [out dataUsingEncoding:NSUTF8StringEncoding];
    id json = d.length ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if ([json isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *m = [json mutableCopy];
        m[@"_status"] = r[@"status"];
        m[@"_raw"] = out;
        return m;
    }
    return @{ @"_status": r[@"status"], @"_raw": out };
}
+ (BOOL)killPid:(int)pid {
    if (pid <= 1) return NO;
    NSDictionary *r = [self runJSON:@[ @"kill", @"--pid", [@(pid) stringValue] ] timeout:5];
    if ([r[@"ok"] boolValue]) return YES;
    /* 兜底：自身有权限时直杀 */
    return kill(pid, SIGKILL) == 0;
}
+ (BOOL)killBundleId:(NSString *)bundleId {
    if (!bundleId.length) return NO;
    NSDictionary *r = [self runJSON:@[ @"kill", @"--bundle", bundleId ] timeout:6];
    return [r[@"ok"] boolValue];
}
+ (NSArray<NSDictionary *> *)rootProcessList {
    NSDictionary *r = [self runJSON:@[ @"ps" ] timeout:8];
    NSArray *arr = r[@"procs"];
    return [arr isKindOfClass:[NSArray class]] ? arr : @[];
}
@end
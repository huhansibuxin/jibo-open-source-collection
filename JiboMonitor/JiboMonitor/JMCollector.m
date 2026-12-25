#import "JMCollector.h"
#import "JMInventory.h"
#import "JMAudit.h"
#include <sys/sysctl.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/proc.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/syslimits.h>
#include <libproc.h>
#include <mach/mach.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <net/if_dl.h>
#include <dlfcn.h>
#include <pwd.h>
#include <signal.h>

/* ---------- rusage_info_v6（真实能耗字段，iOS13+） ---------- */
struct jm_rusage_v6 {
    uint8_t  ri_uuid[16];
    uint64_t ri_user_time;
    uint64_t ri_system_time;
    uint64_t ri_pkg_idle_wkups;
    uint64_t ri_interrupt_wkups;
    uint64_t ri_pageins;
    uint64_t ri_wired_size;
    uint64_t ri_resident_size;
    uint64_t ri_phys_footprint;
    uint64_t ri_proc_start_abstime;
    uint64_t ri_proc_exit_abstime;
    uint64_t ri_child_user_time;
    uint64_t ri_child_system_time;
    uint64_t ri_child_pkg_idle_wkups;
    uint64_t ri_child_interrupt_wkups;
    uint64_t ri_child_pageins;
    uint64_t ri_child_elapsed_abstime;
    uint64_t ri_diskio_bytesread;
    uint64_t ri_diskio_byteswritten;
    uint64_t ri_cpu_time_qos_default;
    uint64_t ri_cpu_time_qos_maintenance;
    uint64_t ri_cpu_time_qos_background;
    uint64_t ri_cpu_time_qos_utility;
    uint64_t ri_cpu_time_qos_legacy;
    uint64_t ri_cpu_time_qos_user_initiated;
    uint64_t ri_cpu_time_qos_user_interactive;
    uint64_t ri_billed_system_time;
    uint64_t ri_serviced_system_time;
    uint64_t ri_logical_writes;
    uint64_t ri_lifetime_max_phys_footprint;
    uint64_t ri_instructions;
    uint64_t ri_cycles;
    uint64_t ri_billed_energy;      /* 纳焦 */
    uint64_t ri_serviced_energy;    /* 纳焦 */
    uint64_t ri_interval_max_phys_footprint;
    uint64_t ri_runnable_time;
};

typedef int (*jm_proc_pid_rusage_t)(int pid, int flavor, void *buffer);

/* ---------- 路径 ---------- */
@implementation JMPaths
+ (NSString *)jbRoot {
    static NSString *root = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *cands = @[ @"/var/jb", @"/private/preboot/jb", @"/" ];
        if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/usr/lib/libhooker.dylib"]) {
            root = @"/var/jb";
        } else if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/usr/lib" ]) {
            root = @"/var/jb";
        } else {
            root = @"";
        }
        (void)cands;
    });
    return root;
}
+ (NSString *)path:(NSString *)rel {
    NSString *r = [self jbRoot];
    if (r.length == 0) return rel;
    return [r stringByAppendingPathComponent:rel];
}
+ (NSString *)dpkgStatusPath { return [self path:@"/var/lib/dpkg/status"]; }
+ (NSString *)dpkgInfoDir   { return [self path:@"/var/lib/dpkg/info"]; }
+ (NSArray<NSString *> *)tweakSearchDirs {
    return @[
        [self path:@"/usr/lib"],
        [self path:@"/Library/MobileSubstrate/DynamicLibraries"],
        [self path:@"/usr/lib/TweakInject"],
        @"/usr/lib",
        @"/Library/MobileSubstrate/DynamicLibraries",
        @"/usr/lib/TweakInject"
    ];
}
@end

/* ---------- 采集器 ---------- */
@interface JMCollector () {
    NSMutableDictionary<NSNumber *, NSNumber *> *_prevCpu;   // pid -> cpuTimeNs（App 自身采样基线）
    NSMutableDictionary<NSNumber *, NSNumber *> *_prevCpuRoot; // pid -> cpuTimeNs（root 快照基线，独立）
    NSTimeInterval _prevSampleTime;
    uint64_t _prevDiskReadCum, _prevDiskWriteCum;   // 累计字节（IOKit）
    NSTimeInterval _prevDiskIoTime;
    NSDictionary<NSString *, NSDictionary *> *_netByBundle;  // bundleId -> 流量
    NSTimeInterval _netUsageStamp;
    JMSystemInfo *_sys;
    NSArray<JMAppInfo *> *_apps;
    NSArray<JMTweakInfo *> *_tweaks;
    NSArray<JMProcInfo *> *_procs;
    int _ncpu;
    uint64_t _prevNetTotalWifiIn, _prevNetTotalWifiOut, _prevNetTotalWwanIn, _prevNetTotalWwanOut;
}
@property (nonatomic, strong) JMInventory *inventory;
- (void)readBatteryFromIOKit:(JMBatteryInfo *)b;
- (void)collectBattery;
- (void)collectMemory;
- (void)collectDisk;
- (void)collectDiskIOViaHelper:(JMDiskInfo *)d;
- (void)collectNetwork;
- (void)collectNetUsage;
- (void)invalidateNetUsage;
- (void)applyNetUsageToApps;
@end

@implementation JMCollector
@synthesize apps = _apps, tweaks = _tweaks, procs = _procs, lastRefresh = _lastRefresh;

+ (instancetype)shared {
    static JMCollector *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [JMCollector new]; });
    return s;
}
- (JMSystemInfo *)system { return _sys; }

- (instancetype)init {
    if ((self = [super init])) {
        _prevCpu = [NSMutableDictionary new];
        _prevCpuRoot = [NSMutableDictionary new];
        _netByBundle = @{};
        _inventory = [JMInventory new];
        int n = 0; size_t sz = sizeof(n);
        sysctlbyname("hw.ncpu", &n, &sz, NULL, 0);
        _ncpu = n > 0 ? n : 6;
        _sys = [JMSystemInfo new];
        _apps = @[]; _tweaks = @[]; _procs = @[];
    }
    return self;
}

- (BOOL)isJailbroken {
    return [[NSFileManager defaultManager] fileExistsAtPath:[JMPaths dpkgStatusPath]]
        || [[NSFileManager defaultManager] fileExistsAtPath:[JMPaths path:@"/usr/lib/dpkg"]];
}

#pragma mark - sysctl helpers
static uint64_t jm_sysctl_u64(const char *name) {
    uint64_t v = 0; size_t sz = sizeof(v);
    if (sysctlbyname(name, &v, &sz, NULL, 0) != 0) return 0;
    return v;
}
static NSString *jm_sysctl_str(const char *name) {
    size_t sz = 0;
    if (sysctlbyname(name, NULL, &sz, NULL, 0) != 0 || sz == 0) return @"";
    char *buf = malloc(sz + 1);
    if (sysctlbyname(name, buf, &sz, NULL, 0) != 0) { free(buf); return @""; }
    buf[sz] = 0;
    NSString *s = [NSString stringWithUTF8String:buf] ?: @"";
    free(buf);
    return s;
}

#pragma mark - 进程
- (NSArray<JMProcInfo *> *)collectProcessesWithNetmap:(NSDictionary<NSNumber *, JMProcInfo *> *)netmap {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t sz = 0;
    if (sysctl(mib, 4, NULL, &sz, NULL, 0) != 0) return @[];
    sz += sz / 8;
    struct kinfo_proc *kp = malloc(sz);
    if (!kp) return @[];
    if (sysctl(mib, 4, kp, &sz, NULL, 0) != 0) { free(kp); return @[]; }
    int count = (int)(sz / sizeof(struct kinfo_proc));

    jm_proc_pid_rusage_t rusage_fn =
        (jm_proc_pid_rusage_t)dlsym(RTLD_DEFAULT, "proc_pid_rusage");
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    double dt = (_prevSampleTime > 0) ? (now - _prevSampleTime) : 0;
    if (dt < 0.05) dt = 0;

    NSMutableDictionary<NSNumber *, NSNumber *> *newCpu = [NSMutableDictionary new];
    NSMutableArray<JMProcInfo *> *out = [NSMutableArray arrayWithCapacity:count];

    for (int i = 0; i < count; i++) {
        struct kinfo_proc *p = &kp[i];
        int pid = p->kp_proc.p_pid;
        if (pid <= 0) continue;

        JMProcInfo *info = [JMProcInfo new];
        info.pid = pid;
        info.ppid = p->kp_eproc.e_ppid;
        NSString *comm = [NSString stringWithUTF8String:p->kp_proc.p_comm] ?: @"?";
        info.name = comm;
        info.startedAt = p->kp_proc.p_starttime.tv_sec + p->kp_proc.p_starttime.tv_usec / 1e6;
        info.uptime = now + 978307200.0 - info.startedAt;
        if (info.uptime < 0) info.uptime = 0;

        NSString *bsdName = nil;
        char pathbuf[PROC_PIDPATHINFO_MAXSIZE] = {0};
        int r = proc_pidpath(pid, pathbuf, sizeof(pathbuf));
        if (r > 0) {
            bsdName = [NSString stringWithUTF8String:pathbuf];
            info.path = bsdName;
        }
        info.isApp = [info.path containsString:@".app/"];

        if (rusage_fn) {
            struct jm_rusage_v6 ru;
            memset(&ru, 0, sizeof(ru));
            if (rusage_fn(pid, 6, &ru) == 0) {
                uint64_t cpuNs = ru.ri_user_time + ru.ri_system_time;
                info.cpuTimeNs = cpuNs;
                info.memPhys = ru.ri_phys_footprint;
                info.memResident = ru.ri_resident_size;
                info.diskRead = ru.ri_diskio_bytesread;
                info.diskWrite = ru.ri_diskio_byteswritten;
                info.wakeups = ru.ri_interrupt_wkups + ru.ri_pkg_idle_wkups;
                /* 真实能耗：纳焦 → 焦耳 */
                info.energyJoules = (double)(ru.ri_billed_energy + ru.ri_serviced_energy) / 1e9;
                info.hasEnergy = (ru.ri_billed_energy + ru.ri_serviced_energy) > 0;
                NSNumber *prev = _prevCpu[@(pid)];
                if (dt > 0 && prev) {
                    double dcpu = (double)(cpuNs - prev.unsignedLongLongValue) / 1e9; // 秒
                    info.cpuPercent = (dcpu / dt) * 100.0;                            // 单核百分比
                    info.cpuPercentNorm = info.cpuPercent / (double)_ncpu;            // 整机占比
                }
                newCpu[@(pid)] = @(cpuNs);
            } else {
                newCpu[@(pid)] = @(info.cpuTimeNs);
            }
        }
        if (info.memPhys == 0) {
            struct proc_taskinfo ti;
            if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, sizeof(ti)) == (int)sizeof(ti)) {
                info.memPhys = ti.pti_resident_size;
                info.memResident = ti.pti_resident_size;
                info.memVirtual = ti.pti_virtual_size;
                info.threads = ti.pti_threadnum;
            }
        }
        if (info.cpuPercent < 0) info.cpuPercent = 0;

        /* 归属用户 */
        struct passwd *pw = getpwuid(p->kp_eproc.e_ucred.cr_uid);
        info.owner = pw ? [NSString stringWithUTF8String:pw->pw_name] : @"root";

        /* 前后台判定：p_stat 只表示运行态，不能当"前台"用。
       iOS 上真正的前台进程只有一个（FrontBoard 持有），App 无 SpringBoard 端口时
       退化为「所属超级 App 且正在运行」，并在 UI 层显示为"活跃"。 */
        info.isForeground = NO;

        /* 合并网络 */
        JMProcInfo *n = netmap[@(pid)];
        if (n) {
            info.netWifiIn = n.netWifiIn; info.netWifiOut = n.netWifiOut;
            info.netWwanIn = n.netWwanIn; info.netWwanOut = n.netWwanOut;
        }
        [out addObject:info];
    }
    free(kp);
    _prevCpu = newCpu;
    /* 同步裁剪 root 基线：只保留仍然存活的 pid，避免长期运行后字典无限膨胀
       （进程退出后条目永不回收 == 内存缓慢泄漏，1.0.3 初稿遗漏） */
    if (_prevCpuRoot.count > 0) {
        NSMutableDictionary *trimmed = [NSMutableDictionary dictionaryWithCapacity:newCpu.count];
        for (NSNumber *pid in newCpu) {
            NSNumber *v = _prevCpuRoot[pid];
            if (v) trimmed[pid] = v;
        }
        _prevCpuRoot = trimmed;
    }

    /* 发热 / 耗电指数：由真实 CPU 时间与真实能耗归一 */
    double maxE = 0, maxCPU = 0;
    for (JMProcInfo *p in out) {
        if (p.energyJoules > maxE) maxE = p.energyJoules;
        if (p.cpuPercent > maxCPU) maxCPU = p.cpuPercent;
    }
    for (JMProcInfo *p in out) {
        double e = maxE > 0 ? (p.energyJoules / maxE) : 0;
        double c = maxCPU > 0 ? (p.cpuPercent / maxCPU) : 0;
        p.heatScore = MIN(100.0, (c * 0.62 + e * 0.38) * 100.0);
        p.powerScore = MIN(100.0, (e * 0.85 + c * 0.15) * 100.0);
    }
    return out;
}

#pragma mark - 网络（按网卡实测）
- (void)collectNetwork {
    struct ifaddrs *ifa = NULL;
    if (getifaddrs(&ifa) != 0) return;
    uint64_t wIn = 0, wOut = 0, cIn = 0, cOut = 0;
    for (struct ifaddrs *p = ifa; p; p = p->ifa_next) {
        if (!p->ifa_addr || p->ifa_addr->sa_family != AF_LINK) continue;
        if (!p->ifa_name) continue;
        NSString *nm = [NSString stringWithUTF8String:p->ifa_name];
        struct if_data *d = (struct if_data *)p->ifa_data;
        if (!d) continue;
        uint64_t rx = d->ifi_ibytes, tx = d->ifi_obytes;
        if ([nm hasPrefix:@"en"]) { wIn += rx; wOut += tx; }
        else if ([nm hasPrefix:@"pdp_ip"]) { cIn += rx; cOut += tx; }
    }
    freeifaddrs(ifa);

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    double dt = _prevSampleTime > 0 ? (now - _prevSampleTime) : 0;
    JMNetInfo *net = _sys.net;
    net.wifiIn = wIn; net.wifiOut = wOut; net.wwanIn = cIn; net.wwanOut = cOut;
    if (dt > 0.05) {
        /* 网卡计数重置时防止无符号下溢 */
        net.wifiRxBps = (wIn >= _prevNetTotalWifiIn) ? (uint64_t)((wIn - _prevNetTotalWifiIn) / dt) : 0;
        net.wifiTxBps = (wOut >= _prevNetTotalWifiOut) ? (uint64_t)((wOut - _prevNetTotalWifiOut) / dt) : 0;
        net.wwanRxBps = (cIn >= _prevNetTotalWwanIn) ? (uint64_t)((cIn - _prevNetTotalWwanIn) / dt) : 0;
        net.wwanTxBps = (cOut >= _prevNetTotalWwanOut) ? (uint64_t)((cOut - _prevNetTotalWwanOut) / dt) : 0;
    } else {
        net.wifiRxBps = net.wifiTxBps = net.wwanRxBps = net.wwanTxBps = 0;
    }
    _prevNetTotalWifiIn = wIn; _prevNetTotalWifiOut = wOut;
    _prevNetTotalWwanIn = cIn; _prevNetTotalWwanOut = cOut;

    /* TCP 连接数：PCBLIST 每条 pcbstub 固定 8 字节（is 64 位指针） */
    int mib[4] = { CTL_NET, PF_INET, IPPROTO_TCP, 0 };
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) == 0 && len > 0) {
        void *buf = malloc(len);
        if (buf && sysctl(mib, 4, buf, &len, NULL, 0) == 0) {
            net.tcpConnections = (int)(len / sizeof(uint64_t));
        }
        free(buf);
    }
}

#pragma mark - 内存 / 磁盘 / 电池 / 系统
- (void)collectMemory {
    JMMemInfo *m = _sys.mem;
    m.total = jm_sysctl_u64("hw.memsize");
    vm_statistics64_data_t vm;
    mach_msg_type_number_t cnt = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &cnt) == KERN_SUCCESS) {
        uint64_t page = vm_page_size;
        m.free = (uint64_t)vm.free_count * page;
        m.active = (uint64_t)vm.active_count * page;
        m.inactive = (uint64_t)vm.inactive_count * page;
        m.wired = (uint64_t)vm.wire_count * page;
        m.compressed = (uint64_t)vm.compressor_page_count * page;
        m.appMemory = (uint64_t)vm.internal_page_count * page;
        uint64_t speculative = (uint64_t)vm.speculative_count * page;
        uint64_t used = m.total - (m.free + speculative);
        if (used > m.total) used = m.total;
        m.used = used;
        m.pressure = m.total ? (double)(m.wired + m.compressed + m.active) / (double)m.total : 0;
        if (m.pressure > 1) m.pressure = 1;
    }
    struct xsw_usage xsw; size_t sz = sizeof(xsw);
    if (sysctlbyname("vm.swapusage", &xsw, &sz, NULL, 0) == 0) {
        m.swapTotal = xsw.xsu_total;
        m.swapUsed = xsw.xsu_used;
    }
}

- (void)collectDisk {
    JMDiskInfo *d = _sys.disk;
    NSDictionary *a = [[NSFileManager defaultManager] attributesOfFileSystemForPath:@"/" error:nil];
    if (a) {
        d.total = [a[NSFileSystemSize] unsignedLongLongValue];
        d.free = [a[NSFileSystemFreeSize] unsignedLongLongValue];
        d.used = d.total > d.free ? d.total - d.free : 0;
    }
    /* 磁盘吞吐：经 setuid 助手读 IOKit 累计字节，两次采样差除时间 */
    [self collectDiskIOViaHelper:d];
}

- (void)collectDiskIOViaHelper:(JMDiskInfo *)d {
    d.readBps = 0;
    d.writeBps = 0;
    if (![JMRootBridge available]) return;
    NSDictionary *r = [JMRootBridge runJSON:@[ @"diskio" ] timeout:2.0];
    if (![r[@"ok"] boolValue]) return;
    uint64_t rd = [r[@"read"] unsignedLongLongValue];
    uint64_t wr = [r[@"write"] unsignedLongLongValue];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (_prevDiskIoTime > 0 && rd >= _prevDiskReadCum && wr >= _prevDiskWriteCum) {
        double dt = now - _prevDiskIoTime;
        if (dt > 0.2) {
            d.readBps = (uint64_t)((double)(rd - _prevDiskReadCum) / dt);
            d.writeBps = (uint64_t)((double)(wr - _prevDiskWriteCum) / dt);
        }
    }
    _prevDiskReadCum = rd;
    _prevDiskWriteCum = wr;
    _prevDiskIoTime = now;
}

- (void)collectBattery {
    JMBatteryInfo *b = _sys.battery;
    UIDevice *dev = [UIDevice currentDevice];
    BOOL wasEnabled = dev.batteryMonitoringEnabled;
    dev.batteryMonitoringEnabled = YES;
    b.percent = dev.batteryLevel * 100.0;
    UIDeviceBatteryState st = dev.batteryState;
    b.charging = (st == UIDeviceBatteryStateCharging);
    b.externalPower = (st == UIDeviceBatteryStateCharging || st == UIDeviceBatteryStateFull);
    if (!wasEnabled) dev.batteryMonitoringEnabled = NO;

    /* IOKit 取真实健康 / 循环 / 温度 / 电流（全部走 dlsym，不静态链接） */
    [self readBatteryFromIOKit:b];

    if (b.healthPercent <= 0) b.healthPercent = 0;
    b.timeRemainingMin = -1;
}

- (void)readBatteryFromIOKit:(JMBatteryInfo *)b {
    typedef unsigned int io_object_t;
    typedef unsigned int io_iterator_t;
    typedef void *(*fn_matching)(const char *);
    typedef int (*fn_getmatching)(mach_port_t, void *, io_iterator_t *);
    typedef io_object_t (*fn_next)(io_iterator_t);
    typedef int (*fn_props)(io_object_t, CFAllocatorRef, CFMutableDictionaryRef *);
    typedef int (*fn_release)(io_object_t);

    void *iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!iokit) return;
    fn_matching matching = (fn_matching)dlsym(iokit, "IOServiceMatching");
    fn_getmatching getmatching = (fn_getmatching)dlsym(iokit, "IOServiceGetMatchingServices");
    fn_next nextObj = (fn_next)dlsym(iokit, "IOIteratorNext");
    fn_props props = (fn_props)dlsym(iokit, "IORegistryEntryCreateCFProperties");
    fn_release release = (fn_release)dlsym(iokit, "IOObjectRelease");
    if (!matching || !getmatching || !nextObj || !props || !release) return;

    /* 绝不调用 IOMasterPort！
       它的真实原型是 mach_port_t IOMasterPort(mach_port_t bootstrapPort, mach_port_t *masterPort)
       ——两个参数。1.0.3 初版按一参数调用，把 &port 当成 bootstrapPort，
       第二个参数是栈垃圾 → 野指针写入 → SIGSEGV（崩溃日志 far=0x1F08000C、栈顶 host_get_io_main→IOMasterPort）。
       正确做法：iOS 12+ 直接用 kIOMasterPortDefault，其值就是 0。 */
    mach_port_t port = 0;
    void *dict = matching("AppleSmartBattery");
    if (!dict) return;
    io_iterator_t it = 0;
    if (getmatching(port, dict, &it) != 0 || !it) return;

    io_object_t svc = nextObj(it);
    if (svc) {
        CFMutableDictionaryRef d = NULL;
        if (props(svc, kCFAllocatorDefault, &d) == KERN_SUCCESS && d) {
            CFNumberRef v = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("CycleCount"));
            if (v && CFGetTypeID(v) == CFNumberGetTypeID()) {
                int cyc = 0;
                CFNumberGetValue(v, kCFNumberIntType, &cyc);
                b.cycleCount = cyc;
            }

            CFNumberRef tmp = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("Temperature"));
            if (tmp && CFGetTypeID(tmp) == CFNumberGetTypeID()) {
                double dt = 0;
                if (!CFNumberGetValue(tmp, kCFNumberDoubleType, &dt)) {
                    int it2 = 0;
                    CFNumberGetValue(tmp, kCFNumberIntType, &it2);
                    dt = it2;
                }
                double c = dt / 10.0 - 273.15;
                if (c < -30 || c > 120) c = dt / 10.0;
                b.temperatureC = c;
            }

            uint64_t dc = 0, mc = 0, cc = 0;
            CFNumberRef t2 = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("DesignCapacity"));
            if (t2 && CFGetTypeID(t2) == CFNumberGetTypeID())
                CFNumberGetValue(t2, kCFNumberSInt64Type, &dc);
            CFNumberRef t3 = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("AppleRawMaxCapacity"));
            if (!t3) t3 = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("NominalChargeCapacity"));
            if (t3 && CFGetTypeID(t3) == CFNumberGetTypeID())
                CFNumberGetValue(t3, kCFNumberSInt64Type, &mc);
            CFNumberRef t4 = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("CurrentCapacity"));
            if (t4 && CFGetTypeID(t4) == CFNumberGetTypeID())
                CFNumberGetValue(t4, kCFNumberSInt64Type, &cc);
            b.designCapacity = dc; b.maxCapacity = mc; b.currentCapacity = cc;
            if (dc > 0 && mc > 0) b.healthPercent = MIN(100.0, (double)mc / (double)dc * 100.0);

            int volt = 0;
            CFNumberRef t5 = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("Voltage"));
            if (t5 && CFGetTypeID(t5) == CFNumberGetTypeID())
                CFNumberGetValue(t5, kCFNumberIntType, &volt);
            b.voltageV = volt / 1000.0;

            int amp = 0;
            CFNumberRef t6 = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("InstantAmperage"));
            if (!t6) t6 = (CFNumberRef)CFDictionaryGetValue(d, CFSTR("Amperage"));
            if (t6 && CFGetTypeID(t6) == CFNumberGetTypeID())
                CFNumberGetValue(t6, kCFNumberIntType, &amp);
            b.amperageA = (double)amp / 1000.0;
            b.powerW = fabs(b.voltageV * b.amperageA);

            CFRelease(d);
        }
        release(svc);
    }
    release(it);
}

- (void)collectSystemIdentity {
    _sys.productType = jm_sysctl_str("hw.machine");
    _sys.systemVersion = jm_sysctl_str("kern.osproductversion");
    _sys.kernelVersion = jm_sysctl_str("kern.osrelease");
    _sys.deviceModel = jm_sysctl_str("hw.model");
    if (_sys.systemVersion.length == 0) {
        _sys.systemVersion = [[NSProcessInfo processInfo] operatingSystemVersionString];
    }
    _sys.cpuCores = _ncpu;
    double loads[3] = {0,0,0};
    if (getloadavg(loads, 3) == 3) {
        _sys.load1 = loads[0]; _sys.load5 = loads[1]; _sys.load15 = loads[2];
    }
    struct timeval bt; size_t sz = sizeof(bt);
    if (sysctl((int[]){CTL_KERN, KERN_BOOTTIME}, 2, &bt, &sz, NULL, 0) == 0) {
        _sys.uptime = (uint64_t)([[NSDate date] timeIntervalSince1970] - bt.tv_sec);
    }
    _sys.thermalState = (int)[[NSProcessInfo processInfo] thermalState];
    _sys.jailbreakType = [JMPaths jbRoot].length > 0 ? @"rootless" : @"rootful";
    if ([[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/basebin/jbctl"] == NO &&
        [[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/usr/bin/jbrootless"]) { }

    /* 数据源优先级：品牌名优先，其次 SoC 标识 */
    static NSDictionary *socMap = nil;
    static dispatch_once_t o;
    dispatch_once(&o, ^{
        socMap = @{
            @"iPhone13,1":@"A14 Bionic", @"iPhone13,2":@"A14 Bionic", @"iPhone13,3":@"A14 Bionic", @"iPhone13,4":@"A14 Bionic",
            @"iPhone14,2":@"A15 Bionic", @"iPhone14,3":@"A15 Bionic", @"iPhone14,4":@"A15 Bionic", @"iPhone14,5":@"A15 Bionic",
            @"iPhone14,6":@"A15 Bionic", @"iPhone14,7":@"A15 Bionic", @"iPhone14,8":@"A15 Bionic",
            @"iPhone15,2":@"A16 Bionic", @"iPhone15,3":@"A16 Bionic", @"iPhone15,4":@"A16 Bionic", @"iPhone15,5":@"A16 Bionic",
            @"iPad13,4":@"M1", @"iPad13,8":@"M1", @"iPad14,3":@"M2", @"iPad14,5":@"M2",
            @"iPhone12,1":@"A13 Bionic", @"iPhone12,3":@"A13 Bionic", @"iPhone12,5":@"A13 Bionic",
        };
    });
    NSString *soc = socMap[_sys.productType];
    _sys.socName = soc.length ? soc : _sys.productType;
}

- (double)thermalLevel {
    /* 由真实 thermalState + load 推导机身热度等级（0–100） */
    double t = 0;
    switch (_sys.thermalState) {
        case NSProcessInfoThermalStateNominal:  t = 24; break;
        case NSProcessInfoThermalStateFair:     t = 52; break;
        case NSProcessInfoThermalStateSerious:  t = 78; break;
        case NSProcessInfoThermalStateCritical: t = 96; break;
        default: t = 30;
    }
    double load = _sys.load1 / (double)MAX(1, _ncpu);
    t += MIN(20.0, load * 24.0);
    return MIN(100.0, t);
}

#pragma mark - root 助手补全
/* 非 root 读不到其他进程的 ri_billed_energy / phys_footprint 时，
   通过 jmctl（setuid root）拿一份完整快照并回填。 */
- (void)mergeRootSnapshot {
    if (![JMRootBridge available]) return;
    NSArray<NSDictionary *> *arr = [JMRootBridge rootProcessList];
    if (arr.count == 0) return;

    NSMutableDictionary<NSNumber *, NSDictionary *> *byPid = [NSMutableDictionary new];
    for (NSDictionary *d in arr) {
        NSNumber *pid = @([d[@"pid"] intValue]);
        if (pid.intValue > 0) byPid[pid] = d;
    }
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    double dt = (_prevSampleTime > 0) ? (now - _prevSampleTime) : 0;

    NSMutableArray<JMProcInfo *> *merged = [NSMutableArray arrayWithCapacity:_procs.count];
    for (JMProcInfo *p in _procs) {
        NSDictionary *d = byPid[@(p.pid)];
        if (d) {
            uint64_t e = [d[@"energyNs"] unsignedLongLongValue];
            if (e > 0) {
                p.energyJoules = (double)e / 1e9;
                p.hasEnergy = YES;
            }
            uint64_t phys = [d[@"phys"] unsignedLongLongValue];
            if (phys > 0) p.memPhys = phys;
            uint64_t rss = [d[@"rss"] unsignedLongLongValue];
            if (rss > 0) p.memResident = rss;
            uint64_t cpuNs = [d[@"cpuNs"] unsignedLongLongValue];
            if (cpuNs > 0 && dt > 0.05) {
                /* 用独立的 root 基线，避免被本轮 collectProcesses 刚写进 _prevCpu 的同值覆盖 */
                NSNumber *prev = _prevCpuRoot[@(p.pid)];
                if (prev) {
                    uint64_t pv = prev.unsignedLongLongValue;
                    if (cpuNs >= pv) {
                        double dcpu = (double)(cpuNs - pv) / 1e9;
                        p.cpuPercent = (dcpu / dt) * 100.0;
                        p.cpuPercentNorm = p.cpuPercent / (double)_ncpu;
                    }
                }
                p.cpuTimeNs = cpuNs;
                _prevCpuRoot[@(p.pid)] = @(cpuNs);
            }
        }
        [merged addObject:p];
    }
    _procs = merged;

    /* 重算发热/耗电指数（有真实能耗时以能耗为主） */
    double maxE = 0, maxCPU = 0;
    for (JMProcInfo *p in _procs) {
        if (p.energyJoules > maxE) maxE = p.energyJoules;
        if (p.cpuPercent > maxCPU) maxCPU = p.cpuPercent;
    }
    for (JMProcInfo *p in _procs) {
        double e = maxE > 0 ? p.energyJoules / maxE : 0;
        double c = maxCPU > 0 ? p.cpuPercent / maxCPU : 0;
        p.powerScore = MIN(100.0, e > 0 ? (e * 0.85 + c * 0.15) * 100.0 : c * 100.0);
        p.heatScore = MIN(100.0, (c * 0.62 + e * 0.38) * 100.0);
    }
    /* 应用侧引用同步 */
    NSMutableDictionary<NSNumber *, JMProcInfo *> *byPid2 = [NSMutableDictionary new];
    for (JMProcInfo *p in _procs) byPid2[@(p.pid)] = p;
    for (JMAppInfo *a in _apps) {
        JMProcInfo *p = byPid2[@(a.pid)];
        if (p) a.proc = p;
    }
}

#pragma mark - 逐应用流量（DataUsage.sqlite）
- (void)collectNetUsage {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (_netUsageStamp > 0 && now - _netUsageStamp < 20) return;
    if (![JMRootBridge available]) {
        /* 没有助手：明确标记为"未知"，不能让上一次的数字继续冒充当前值 */
        [self invalidateNetUsage];
        return;
    }
    NSDictionary *r = [JMRootBridge runJSON:@[ @"netusage" ] timeout:4.0];
    if (![r[@"ok"] boolValue]) {
        [self invalidateNetUsage];
        return;
    }
    NSDictionary *apps = r[@"apps"];
    if (![apps isKindOfClass:[NSDictionary class]]) {
        [self invalidateNetUsage];
        return;
    }
    _netByBundle = apps;
    _netUsageStamp = now;
}

/* 数据源失效时清空，避免过期数字被当成实时值 */
- (void)invalidateNetUsage {
    _netByBundle = @{};
    _netUsageStamp = [NSDate timeIntervalSinceReferenceDate];
    for (JMAppInfo *a in _apps) {
        a.netKnown = NO;
        a.netWifiIn = a.netWifiOut = a.netWwanIn = a.netWwanOut = 0;
        if (a.proc) {
            a.proc.netWifiIn = a.proc.netWifiOut = a.proc.netWwanIn = a.proc.netWwanOut = 0;
        }
    }
}

- (void)applyNetUsageToApps {
    for (JMAppInfo *a in _apps) {
        NSDictionary *d = _netByBundle[a.bundleId];
        if (!d) {
            /* 本轮没有该应用的数据 → 标记未知并清零，避免用旧数字参与排序 */
            a.netKnown = NO;
            a.netWifiIn = a.netWifiOut = a.netWwanIn = a.netWwanOut = 0;
            if (a.proc) {
                a.proc.netWifiIn = a.proc.netWifiOut = a.proc.netWwanIn = a.proc.netWwanOut = 0;
            }
            continue;
        }
        a.netKnown = YES;
        a.netWifiIn = [d[@"wifiIn"] unsignedLongLongValue];
        a.netWifiOut = [d[@"wifiOut"] unsignedLongLongValue];
        a.netWwanIn = [d[@"wwanIn"] unsignedLongLongValue];
        a.netWwanOut = [d[@"wwanOut"] unsignedLongLongValue];
        if (a.proc) {
            a.proc.netWifiIn = a.netWifiIn;
            a.proc.netWifiOut = a.netWifiOut;
            a.proc.netWwanIn = a.netWwanIn;
            a.proc.netWwanOut = a.netWwanOut;
        }
    }
}

#pragma mark - 刷新
- (void)collectCounts {
    _sys.procCount = _procs.count;
    _sys.appCount = _apps.count;
    _sys.tweakCount = _tweaks.count;
}

- (void)refreshFast {
    [self collectNetwork];
    [self collectMemory];
    [self collectDisk];
    _procs = [self collectProcessesWithNetmap:nil];
    [self mergeRootSnapshot];
    /* mergeRootSnapshot 内会重建 _procs，必须在它之后重新绑定，否则 a.proc 指向已废弃对象 */
    NSMutableDictionary<NSNumber *, JMProcInfo *> *byPid = [NSMutableDictionary new];
    for (JMProcInfo *p in _procs) byPid[@(p.pid)] = p;
    for (JMAppInfo *a in _apps) {
        JMProcInfo *p = byPid[@(a.pid)];
        if (p) { a.proc = p; a.isRunning = YES; }
        else {
            /* 按可执行文件名匹配 */
            NSString *exe = a.bundlePath.lastPathComponent.stringByDeletingPathExtension;
            a.proc = nil; a.pid = 0; a.isRunning = NO;
            for (JMProcInfo *q in _procs) {
                if (q.isApp && [q.path containsString:[NSString stringWithFormat:@"/%@.app/", exe]]) {
                    a.proc = q; a.pid = q.pid; a.isRunning = YES; break;
                }
            }
        }
    }
    [self collectNetUsage];      /* 内部 20s 节流，快速刷新也会真正触发 */
    [self applyNetUsageToApps];
    [self collectSystemIdentity];
    _sys.thermalLevel = [self thermalLevel];
    [self collectCounts];
    _lastRefresh = [NSDate timeIntervalSinceReferenceDate];
    _prevSampleTime = [NSDate timeIntervalSinceReferenceDate];
}

- (void)refreshAll {
    [self collectNetwork];
    [self collectMemory];
    [self collectDisk];
    [self collectBattery];
    [self collectSystemIdentity];
    _procs = [self collectProcessesWithNetmap:nil];
    _apps = [self.inventory loadAppsWithProcs:_procs];
    [self mergeRootSnapshot];
    [self collectNetUsage];
    [self applyNetUsageToApps];
    _tweaks = [self.inventory loadTweaks];
    _sys.thermalLevel = [self thermalLevel];
    _sys.crashCount = [self.inventory crashCount];
    [self collectCounts];
    _lastRefresh = [NSDate timeIntervalSinceReferenceDate];
    _prevSampleTime = [NSDate timeIntervalSinceReferenceDate];
}

#pragma mark - 排序 / 搜索
- (NSArray<JMAppInfo *> *)appsSortedBy:(JMSortKey)key ascending:(BOOL)asc {
    NSArray *arr = _apps;
    NSComparator cmp = ^NSComparisonResult(JMAppInfo *a, JMAppInfo *b) {
        double va = 0, vb = 0;
        switch (key) {
            case JMSortCPU:  va = a.proc.cpuPercent; vb = b.proc.cpuPercent; break;
            case JMSortMem:  va = (double)a.proc.memPhys; vb = (double)b.proc.memPhys; break;
            case JMSortNet:  va = (double)a.netTotal; vb = (double)b.netTotal; break;
            case JMSortDisk: va = (double)a.totalSize; vb = (double)b.totalSize; break;
            case JMSortHeat: va = a.proc.heatScore; vb = b.proc.heatScore; break;
            case JMSortPower:va = a.proc.powerScore; vb = b.proc.powerScore; break;
            default: break;
        }
        if (key == JMSortName) {
            NSComparisonResult r = [a.displayName localizedCompare:b.displayName];
            return asc ? r : (r == NSOrderedAscending ? NSOrderedDescending : (r == NSOrderedDescending ? NSOrderedAscending : r));
        }
        if (va == vb) {
            NSComparisonResult r = [a.displayName localizedCompare:b.displayName];
            return asc ? r : (r == NSOrderedAscending ? NSOrderedDescending : (r == NSOrderedDescending ? NSOrderedAscending : r));
        }
        return asc ? (va < vb ? NSOrderedAscending : NSOrderedDescending)
                   : (va > vb ? NSOrderedAscending : NSOrderedDescending);
    };
    return [arr sortedArrayUsingComparator:cmp];
}

- (NSArray<JMAppInfo *> *)searchApps:(NSString *)kw {
    if (kw.length == 0) return _apps;
    NSPredicate *p = [NSPredicate predicateWithFormat:@"displayName CONTAINS[cd] %@ OR bundleId CONTAINS[cd] %@", kw, kw];
    return [_apps filteredArrayUsingPredicate:p];
}

- (void)killProcess:(int)pid {
    if (pid <= 0) return;
    kill(pid, SIGTERM);
}

- (NSString *)exportSummaryText {
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"季伯监控 报告 %@\n", [NSDate date]];
    [s appendFormat:@"设备 %@ (%@) iOS %@  越狱 %@\n", _sys.socName, _sys.productType, _sys.systemVersion, _sys.jailbreakType];
    [s appendFormat:@"内存 %.2f/%.2f GB 压力 %.0f%%\n",
        _sys.mem.used/1073741824.0, _sys.mem.total/1073741824.0, _sys.mem.pressure*100];
    [s appendFormat:@"存储 %.1f/%.1f GB\n", _sys.disk.used/1073741824.0, _sys.disk.total/1073741824.0];
    [s appendFormat:@"电池 %.0f%% 健康 %.0f%% 循环 %d 温度 %.1f°C\n",
        _sys.battery.percent, _sys.battery.healthPercent, _sys.battery.cycleCount, _sys.battery.temperatureC];
    [s appendFormat:@"负载 %.2f %.2f %.2f  热压力 %d\n", _sys.load1, _sys.load5, _sys.load15, _sys.thermalState];
    [s appendString:@"\n-- 应用 TOP --\n"];
    NSArray *sorted = [self appsSortedBy:JMSortMem ascending:NO];
    for (JMAppInfo *a in [sorted subarrayWithRange:NSMakeRange(0, MIN(12u, sorted.count))]) {
        [s appendFormat:@"%@  内存 %.0fMB CPU %.1f%% 流量 %@ 存储 %.1fMB\n",
            a.displayName, a.proc.memPhys/1048576.0, a.proc.cpuPercent,
            a.netTotal ? [NSByteCountFormatter stringFromByteCount:(long long)a.netTotal countStyle:NSByteCountFormatterCountStyleFile] : @"—",
            a.totalSize/1048576.0];
    }
    return s;
}
@end
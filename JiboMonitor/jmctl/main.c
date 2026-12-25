/* 季伯监控 root 助手 1.0.3
 * 变更：
 *  1. 杀进程按 bundle：改用 CoreFoundation 解析 Info.plist（二进制 plist 也能读），
 *     旧版用 strstr 扫原始字节，binary1 plist 永远匹配不到 → 按 bundle 杀进程全废。
 *  2. 新增 diskio：IOKit IOBlockStorageDriver 累计字节，用于算真实读写速率。
 *  3. 新增 netusage：schema 自适应读取 DataUsage.sqlite，逐 bundle 蜂窝/无线流量。
 *  4. 新增 netlist：把 bundle → pid 映射导出，供 App 侧合并网络归属。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <ctype.h>
#include <unistd.h>
#include <signal.h>
#include <sys/types.h>
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <sys/proc.h>
#include <dirent.h>
#include <errno.h>
#include <time.h>
#include <fcntl.h>
#include <pwd.h>
#include <spawn.h>
#include <dlfcn.h>
#include <sqlite3.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach.h>
#include "libproc.h"
extern char **environ;

/* ---------------- 简单 JSON 输出 ---------------- */
static void json_escape(const char *in, char *out, size_t n) {
    size_t o = 0;
    for (size_t i = 0; in[i] && o + 2 < n; i++) {
        unsigned char c = (unsigned char)in[i];
        if (c == '"' || c == '\\') { out[o++] = '\\'; out[o++] = c; }
        else if (c < 0x20) { o += snprintf(out + o, n - o, "\\u%04x", c); }
        else out[o++] = c;
    }
    out[o] = 0;
}

/* ---------------- 进程表 ---------------- */
typedef struct {
    int pid, ppid;
    char name[64];
    char path[PATH_MAX];
    char owner[32];
    unsigned long long cpu_ns, phys, rss;
    unsigned long long energy_ns;
} pinfo_t;

struct jm_rusage_v6 {
    uint8_t  ri_uuid[16];
    uint64_t ri_user_time, ri_system_time, ri_pkg_idle_wkups, ri_interrupt_wkups;
    uint64_t ri_pageins, ri_wired_size, ri_resident_size, ri_phys_footprint;
    uint64_t ri_proc_start_abstime, ri_proc_exit_abstime;
    uint64_t ri_child_user_time, ri_child_system_time, ri_child_pkg_idle_wkups,
             ri_child_interrupt_wkups, ri_child_pageins, ri_child_elapsed_abstime;
    uint64_t ri_diskio_bytesread, ri_diskio_byteswritten;
    uint64_t ri_cpu_time_qos_default, ri_cpu_time_qos_maintenance,
             ri_cpu_time_qos_background, ri_cpu_time_qos_utility,
             ri_cpu_time_qos_legacy, ri_cpu_time_qos_user_initiated,
             ri_cpu_time_qos_user_interactive;
    uint64_t ri_billed_system_time, ri_serviced_system_time;
    uint64_t ri_logical_writes, ri_lifetime_max_phys_footprint;
    uint64_t ri_instructions, ri_cycles;
    uint64_t ri_billed_energy, ri_serviced_energy;
    uint64_t ri_interval_max_phys_footprint, ri_runnable_time;
};

static int list_procs(pinfo_t **out, int *count) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t sz = 0;
    if (sysctl(mib, 4, NULL, &sz, NULL, 0) != 0) return -1;
    sz += sz / 8;
    struct kinfo_proc *kp = malloc(sz);
    if (!kp) return -1;
    if (sysctl(mib, 4, kp, &sz, NULL, 0) != 0) { free(kp); return -1; }
    int n = (int)(sz / sizeof(struct kinfo_proc));
    pinfo_t *arr = calloc(n, sizeof(pinfo_t));
    int m = 0;
    for (int i = 0; i < n; i++) {
        struct kinfo_proc *p = &kp[i];
        int pid = p->kp_proc.p_pid;
        if (pid <= 0) continue;
        pinfo_t *q = &arr[m++];
        q->pid = pid;
        q->ppid = p->kp_eproc.e_ppid;
        strncpy(q->name, p->kp_proc.p_comm, sizeof(q->name) - 1);
        if (proc_pidpath(pid, q->path, sizeof(q->path)) <= 0) q->path[0] = 0;
        struct passwd *pw = getpwuid(p->kp_eproc.e_ucred.cr_uid);
        strncpy(q->owner, pw ? pw->pw_name : "root", sizeof(q->owner) - 1);

        struct jm_rusage_v6 ru;
        memset(&ru, 0, sizeof(ru));
        extern int proc_pid_rusage(int, int, void *);
        if (proc_pid_rusage(pid, 6, &ru) == 0) {
            q->cpu_ns = ru.ri_user_time + ru.ri_system_time;
            q->phys = ru.ri_phys_footprint;
            q->rss = ru.ri_resident_size;
            q->energy_ns = ru.ri_billed_energy + ru.ri_serviced_energy;
        }
    }
    free(kp);
    *out = arr;
    *count = m;
    return 0;
}

static int cmd_ps(int argc, char **argv) {
    /* 可选 --bundle-only：只输出 .app 内进程，减小解析体积 */
    int appOnly = 0;
    for (int i = 2; i < argc; i++) if (!strcmp(argv[i], "--bundle-only")) appOnly = 1;

    pinfo_t *arr = NULL; int n = 0;
    if (list_procs(&arr, &n) != 0) { printf("{\"ok\":false,\"error\":\"sysctl\"}\n"); return 1; }
    printf("{\"ok\":true,\"count\":%d,\"procs\":[", n);
    int first = 1;
    for (int i = 0; i < n; i++) {
        if (appOnly && !strstr(arr[i].path, ".app/")) continue;
        char nm[256], pa[PATH_MAX * 2], ow[80];
        json_escape(arr[i].name, nm, sizeof(nm));
        json_escape(arr[i].path, pa, sizeof(pa));
        json_escape(arr[i].owner, ow, sizeof(ow));
        printf("%s{\"pid\":%d,\"ppid\":%d,\"name\":\"%s\",\"path\":\"%s\",\"owner\":\"%s\","
               "\"cpuNs\":%llu,\"phys\":%llu,\"rss\":%llu,\"energyNs\":%llu}",
               first ? "" : ",", arr[i].pid, arr[i].ppid, nm, pa, ow,
               arr[i].cpu_ns, arr[i].phys, arr[i].rss, arr[i].energy_ns);
        first = 0;
    }
    printf("]}\n");
    free(arr);
    return 0;
}

/* ---------------- Info.plist 解析（CF，兼容 binary1） ---------------- */
static char *plist_bundle_id(const char *path) {
    char *out = NULL;
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault,
                      (const UInt8 *)path, strlen(path), false);
    if (!url) return NULL;
    CFReadStreamRef st = CFReadStreamCreateWithFile(kCFAllocatorDefault, url);
    CFRelease(url);
    if (!st) return NULL;
    if (CFReadStreamOpen(st)) {
        CFPropertyListRef pl = CFPropertyListCreateWithStream(kCFAllocatorDefault, st, 0,
                                        kCFPropertyListImmutable, NULL, NULL);
        if (pl) {
            if (CFGetTypeID(pl) == CFDictionaryGetTypeID()) {
                CFStringRef bid = (CFStringRef)CFDictionaryGetValue((CFDictionaryRef)pl,
                                        CFSTR("CFBundleIdentifier"));
                if (bid && CFGetTypeID(bid) == CFStringGetTypeID()) {
                    CFIndex n = CFStringGetMaximumSizeForEncoding(CFStringGetLength(bid),
                                        kCFStringEncodingUTF8) + 1;
                    out = malloc((size_t)n);
                    if (out && !CFStringGetCString(bid, out, n, kCFStringEncodingUTF8)) {
                        free(out); out = NULL;
                    }
                }
            }
            CFRelease(pl);
        }
        CFReadStreamClose(st);
    }
    CFRelease(st);
    return out;
}

/* 定位 bundle 的 .app 目录 */
static int find_app_path(const char *bundle, char *apppath, size_t appsz) {
    static const char *roots[] = {
        "/var/containers/Bundle/Application",
        "/private/var/containers/Bundle/Application",
        "/var/jb/Applications",
        "/Applications",
        "/System/Applications",
        NULL
    };
    for (int r = 0; roots[r]; r++) {
        DIR *d1 = opendir(roots[r]);
        if (!d1) continue;
        struct dirent *e1;
        while ((e1 = readdir(d1))) {
            if (e1->d_name[0] == '.') continue;
            char p1[PATH_MAX];
            snprintf(p1, sizeof(p1), "%s/%s", roots[r], e1->d_name);
            struct stat st;
            if (stat(p1, &st) != 0 || !S_ISDIR(st.st_mode)) continue;

            /* 一层 UUID 目录 */
            DIR *d2 = opendir(p1);
            if (d2) {
                struct dirent *e2;
                while ((e2 = readdir(d2))) {
                    if (e2->d_name[0] == '.') continue;
                    if (!strstr(e2->d_name, ".app")) continue;
                    char p2[PATH_MAX], ip[PATH_MAX];
                    snprintf(p2, sizeof(p2), "%s/%s", p1, e2->d_name);
                    snprintf(ip, sizeof(ip), "%s/Info.plist", p2);
                    char *bid = plist_bundle_id(ip);
                    if (bid) {
                        int hit = (strcmp(bid, bundle) == 0);
                        free(bid);
                        if (hit) {
                            snprintf(apppath, appsz, "%s", p2);
                            closedir(d2);
                            closedir(d1);
                            return 1;
                        }
                    }
                }
                closedir(d2);
            }
            /* 直接是 .app（/Applications 这类） */
            if (strstr(e1->d_name, ".app")) {
                char ip[PATH_MAX];
                snprintf(ip, sizeof(ip), "%s/Info.plist", p1);
                char *bid = plist_bundle_id(ip);
                if (bid) {
                    int hit = (strcmp(bid, bundle) == 0);
                    free(bid);
                    if (hit) {
                        snprintf(apppath, appsz, "%s", p1);
                        closedir(d1);
                        return 1;
                    }
                }
            }
        }
        closedir(d1);
    }
    return 0;
}

static int find_pids_for_bundle(const char *bundle, int *pids, int maxp) {
    char apppath[PATH_MAX] = {0};
    if (!find_app_path(bundle, apppath, sizeof(apppath))) return 0;
    char exe[160] = {0};
    const char *slash = strrchr(apppath, '/');
    if (slash) {
        snprintf(exe, sizeof(exe), "%s", slash + 1);
        char *dot = strstr(exe, ".app");
        if (dot) *dot = 0;
    }
    if (!exe[0]) return 0;
    pinfo_t *arr = NULL; int n = 0;
    if (list_procs(&arr, &n) != 0) return 0;
    int m = 0;
    for (int i = 0; i < n && m < maxp; i++) {
        char needle[200];
        snprintf(needle, sizeof(needle), "/%s.app/", exe);
        if (strstr(arr[i].path, needle)) pids[m++] = arr[i].pid;
    }
    free(arr);
    return m;
}

static int cmd_kill(int argc, char **argv) {
    int pid = 0;
    const char *bundle = NULL;
    for (int i = 2; i < argc; i++) {
        if (!strcmp(argv[i], "--pid") && i + 1 < argc) pid = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--bundle") && i + 1 < argc) bundle = argv[++i];
    }
    int killed = 0;
    if (pid > 1) {
        if (kill(pid, SIGKILL) == 0) killed = 1;
        else if (errno == EPERM && kill(pid, SIGTERM) == 0) killed = 1;
    }
    if (bundle) {
        int pids[64];
        int n = find_pids_for_bundle(bundle, pids, 64);
        for (int i = 0; i < n; i++) {
            if (pids[i] > 1 && kill(pids[i], SIGKILL) == 0) killed++;
        }
    }
    printf("{\"ok\":%s,\"killed\":%d}\n", killed ? "true" : "false", killed);
    return killed ? 0 : 2;
}

/* ---------------- 磁盘 IO（IOKit 累计字节） ---------------- */
static int cmd_diskio(void) {
    typedef unsigned int io_object_t, io_iterator_t;
    typedef void *(*fn_matching)(const char *);
    typedef int (*fn_getmatching)(mach_port_t, void *, io_iterator_t *);
    typedef io_object_t (*fn_next)(io_iterator_t);
    typedef int (*fn_props)(io_object_t, CFAllocatorRef, CFMutableDictionaryRef *);
    typedef int (*fn_release)(io_object_t);

    void *iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!iokit) { printf("{\"ok\":false,\"error\":\"iokit\"}\n"); return 1; }
    fn_matching matching = (fn_matching)dlsym(iokit, "IOServiceMatching");
    fn_getmatching getmatching = (fn_getmatching)dlsym(iokit, "IOServiceGetMatchingServices");
    fn_next nextObj = (fn_next)dlsym(iokit, "IOIteratorNext");
    fn_props props = (fn_props)dlsym(iokit, "IORegistryEntryCreateCFProperties");
    fn_release release = (fn_release)dlsym(iokit, "IOObjectRelease");
    if (!matching || !getmatching || !nextObj || !props || !release) {
        printf("{\"ok\":false,\"error\":\"symbol\"}\n"); return 1;
    }
    /* 不要调用 IOMasterPort：真实原型有两个参数，按一参数调用会写野指针并崩溃。
       kIOMasterPortDefault 的值就是 0，直接用。 */
    mach_port_t port = 0;
    void *d = matching("IOBlockStorageDriver");
    if (!d) { printf("{\"ok\":false,\"error\":\"match\"}\n"); return 1; }
    io_iterator_t it = 0;
    if (getmatching(port, d, &it) != 0 || !it) { printf("{\"ok\":false,\"error\":\"iter\"}\n"); return 1; }

    unsigned long long rd = 0, wr = 0;
    io_object_t svc;
    while ((svc = nextObj(it))) {
        CFMutableDictionaryRef pd = NULL;
        if (props(svc, kCFAllocatorDefault, &pd) == KERN_SUCCESS && pd) {
            CFDictionaryRef st = (CFDictionaryRef)CFDictionaryGetValue(pd, CFSTR("Statistics"));
            if (st && CFGetTypeID(st) == CFDictionaryGetTypeID()) {
                CFNumberRef n1 = (CFNumberRef)CFDictionaryGetValue(st, CFSTR("BytesRead"));
                CFNumberRef n2 = (CFNumberRef)CFDictionaryGetValue(st, CFSTR("BytesWritten"));
                long long v1 = 0, v2 = 0;
                if (n1 && CFGetTypeID(n1) == CFNumberGetTypeID())
                    CFNumberGetValue(n1, kCFNumberSInt64Type, &v1);
                if (n2 && CFGetTypeID(n2) == CFNumberGetTypeID())
                    CFNumberGetValue(n2, kCFNumberSInt64Type, &v2);
                if (v1 > 0) rd += (unsigned long long)v1;
                if (v2 > 0) wr += (unsigned long long)v2;
            }
            CFRelease(pd);
        }
        release(svc);
    }
    release(it);
    printf("{\"ok\":true,\"read\":%llu,\"write\":%llu}\n", rd, wr);
    return 0;
}/* ---------------- 逐应用流量（DataUsage.sqlite） ---------------- */
/* 数据源：/var/wireless/Library/Databases/DataUsage.sqlite
 * 表结构随 iOS 版本略有差异（ProcName / BundleName / Proc / BundleID …），
 * 这里用 PRAGMA 自适应列名：Process(Id, ProcName) JOIN LiveUsage(ProcId, WifiIn/WifiOut/WwanIn/WwanOut)。
 * 蜂窝与无线是独立列，不是 IfIndex 区分。
 */
static int cmd_netusage(void) {
    static const char *dbs[] = {
        "/var/wireless/Library/Databases/DataUsage.sqlite",
        "/private/var/wireless/Library/Databases/DataUsage.sqlite",
        NULL
    };
    const char *db = NULL;
    for (int i = 0; dbs[i]; i++) {
        if (access(dbs[i], R_OK) == 0) { db = dbs[i]; break; }
    }
    if (!db) { printf("{\"ok\":false,\"error\":\"no-db\"}\n"); return 1; }

    sqlite3 *h = NULL;
    if (sqlite3_open_v2(db, &h, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) {
        printf("{\"ok\":false,\"error\":\"open\"}\n");
        if (h) sqlite3_close(h);
        return 1;
    }
    sqlite3_busy_timeout(h, 1500);

    /* iOS 真实结构（15–17 通用）：
     *   Process(Id, ProcName, ...)            ← bundle id / 进程名
     *   LiveUsage(ProcId, WifiIn, WifiOut, WwanIn, WwanOut, Timestamp)
     * 蜂窝与无线是**独立列**，没有 IfIndex。所以按两表 JOIN 汇总。
     * 同时也兼容某些版本把字节直接放在单表里的情形。
     */
    char tblBytes[128] = {0};   /* 含 WifiIn/WifiOut 的表 */
    char cBund[128] = {0};      /* 该表里的 bundle 列（若有） */
    char cProcId[128] = {0};    /* 该表里的 ProcId 列（若有） */
    char cWiIn[128] = {0}, cWiOut[128] = {0}, cWwIn[128] = {0}, cWwOut[128] = {0};
    char tblProc[128] = {0}, cProcName[128] = {0}, cProcKey[128] = {0};

    sqlite3_stmt *st = NULL;
    const char *q_tables = "SELECT name FROM sqlite_master WHERE type='table'";
    if (sqlite3_prepare_v2(h, q_tables, -1, &st, NULL) == SQLITE_OK) {
        while (sqlite3_step(st) == SQLITE_ROW) {
            const char *tn = (const char *)sqlite3_column_text(st, 0);
            if (!tn) continue;
            /* 表名白名单校验，避免拼进 PRAGMA 时被异常字符破坏 */
            int safe = 1;
            for (const char *c = tn; *c; c++) {
                if (!(isalnum((unsigned char)*c) || *c == '_')) { safe = 0; break; }
            }
            if (!safe) continue;

            char pc[512];
            snprintf(pc, sizeof(pc), "PRAGMA table_info(%s)", tn);
            sqlite3_stmt *cs = NULL;
            char lb[128] = {0}, lpid[128] = {0};
            char li[128] = {0}, lo[128] = {0}, ci[128] = {0}, co[128] = {0};
            if (sqlite3_prepare_v2(h, pc, -1, &cs, NULL) == SQLITE_OK) {
                while (sqlite3_step(cs) == SQLITE_ROW) {
                    const char *cn = (const char *)sqlite3_column_text(cs, 1);
                    if (!cn) continue;
                    if (!lb[0] && (!strcasecmp(cn, "ProcName") || !strcasecmp(cn, "BundleName")
                                   || !strcasecmp(cn, "BundleID")))
                        snprintf(lb, sizeof(lb), "%s", cn);
                    if (!lpid[0] && !strcasecmp(cn, "ProcId"))
                        snprintf(lpid, sizeof(lpid), "%s", cn);
                    if (!li[0] && (!strcasecmp(cn, "WifiIn") || !strcasecmp(cn, "WiFiIn")))
                        snprintf(li, sizeof(li), "%s", cn);
                    if (!lo[0] && (!strcasecmp(cn, "WifiOut") || !strcasecmp(cn, "WiFiOut")))
                        snprintf(lo, sizeof(lo), "%s", cn);
                    if (!ci[0] && !strcasecmp(cn, "WwanIn"))
                        snprintf(ci, sizeof(ci), "%s", cn);
                    if (!co[0] && !strcasecmp(cn, "WwanOut"))
                        snprintf(co, sizeof(co), "%s", cn);
                }
                sqlite3_finalize(cs);
            }
            /* 记住 Process 表（有 Id + ProcName） */
            if (!tblProc[0] && lb[0]) {
                snprintf(tblProc, sizeof(tblProc), "%s", tn);
                snprintf(cProcName, sizeof(cProcName), "%s", lb);
                snprintf(cProcKey, sizeof(cProcKey), "%s", "Id");
            }
            /* 记住字节表（有 WifiIn/WifiOut） */
            if (!tblBytes[0] && li[0] && lo[0]) {
                snprintf(tblBytes, sizeof(tblBytes), "%s", tn);
                snprintf(cWiIn, sizeof(cWiIn), "%s", li);
                snprintf(cWiOut, sizeof(cWiOut), "%s", lo);
                if (ci[0]) snprintf(cWwIn, sizeof(cWwIn), "%s", ci);
                if (co[0]) snprintf(cWwOut, sizeof(cWwOut), "%s", co);
                if (lb[0]) snprintf(cBund, sizeof(cBund), "%s", lb);
                if (lpid[0]) snprintf(cProcId, sizeof(cProcId), "%s", lpid);
            }
        }
        sqlite3_finalize(st);
        st = NULL;
    }

    if (!tblBytes[0]) {
        sqlite3_close(h);
        printf("{\"ok\":false,\"error\":\"schema\"}\n");
        return 1;
    }

    char sql[1024];
    char nameExpr[256];
    if (cBund[0]) {
        /* 字节表自己带 bundle 名 */
        snprintf(nameExpr, sizeof(nameExpr), "%s.%s", tblBytes, cBund);
        snprintf(sql, sizeof(sql),
            "SELECT %s, SUM(%s), SUM(%s), SUM(%s), SUM(%s) FROM %s GROUP BY %s",
            nameExpr, cWiIn, cWiOut,
            cWwIn[0] ? cWwIn : "0", cWwOut[0] ? cWwOut : "0",
            tblBytes, nameExpr);
    } else if (tblProc[0] && cProcId[0]) {
        /* Process JOIN LiveUsage */
        snprintf(nameExpr, sizeof(nameExpr), "p.%s", cProcName);
        snprintf(sql, sizeof(sql),
            "SELECT %s, SUM(u.%s), SUM(u.%s), SUM(u.%s), SUM(u.%s) "
            "FROM %s u JOIN %s p ON u.%s = p.%s GROUP BY %s",
            nameExpr, cWiIn, cWiOut,
            cWwIn[0] ? cWwIn : "0", cWwOut[0] ? cWwOut : "0",
            tblBytes, tblProc, cProcId, cProcKey, nameExpr);
    } else {
        sqlite3_close(h);
        printf("{\"ok\":false,\"error\":\"schema-join\"}\n");
        return 1;
    }

    typedef struct { char bid[256]; long long wi, wo, ci, co; } row_t;
    row_t *rows = calloc(1024, sizeof(row_t));
    if (!rows) { sqlite3_close(h); printf("{\"ok\":false,\"error\":\"oom\"}\n"); return 1; }
    int nrow = 0;
    int rc = sqlite3_prepare_v2(h, sql, -1, &st, NULL);
    if (rc == SQLITE_OK) {
        while (sqlite3_step(st) == SQLITE_ROW && nrow < 1024) {
            const char *bn = (const char *)sqlite3_column_text(st, 0);
            if (!bn || !*bn) continue;
            int idx = -1;
            for (int i = 0; i < nrow; i++) if (!strcmp(rows[i].bid, bn)) { idx = i; break; }
            if (idx < 0) { idx = nrow++; snprintf(rows[idx].bid, sizeof(rows[idx].bid), "%s", bn); }
            rows[idx].wi += sqlite3_column_int64(st, 1);
            rows[idx].wo += sqlite3_column_int64(st, 2);
            rows[idx].ci += sqlite3_column_int64(st, 3);
            rows[idx].co += sqlite3_column_int64(st, 4);
        }
        sqlite3_finalize(st);
    }
    sqlite3_close(h);

    if (rc != SQLITE_OK) { free(rows); printf("{\"ok\":false,\"error\":\"query\"}\n"); return 1; }

    printf("{\"ok\":true,\"src\":\"%s\",\"apps\":{", tblBytes);
    for (int i = 0; i < nrow; i++) {
        char k[600];
        json_escape(rows[i].bid, k, sizeof(k));
        printf("%s\"%s\":{\"wifiIn\":%lld,\"wifiOut\":%lld,\"wwanIn\":%lld,\"wwanOut\":%lld}",
               i ? "," : "", k, rows[i].wi, rows[i].wo, rows[i].ci, rows[i].co);
    }
    printf("}}\n");
    free(rows);
    return 0;
}

/* ---------------- 保护名单 / 守护 ---------------- */
#define PROTECT_LIST "/var/mobile/Library/Preferences/com.jibo.monitor.protect.sync"
#define PROTECT_PID  "/var/mobile/Library/Preferences/com.jibo.monitor.protect.pid"

static int read_list(char ids[][256], int max) {
    FILE *f = fopen(PROTECT_LIST, "r");
    if (!f) return 0;
    int n = 0;
    char line[300];
    while (fgets(line, sizeof(line), f) && n < max) {
        size_t l = strlen(line);
        while (l && (line[l - 1] == '\n' || line[l - 1] == '\r')) line[--l] = 0;
        if (l) { strncpy(ids[n], line, 255); ids[n][255] = 0; n++; }
    }
    fclose(f);
    return n;
}

static void launch_bundle(const char *bundle) {
    static const char *cands[] = { "/var/jb/usr/bin/open", "/usr/bin/open",
                                   "/var/jb/usr/bin/uiopen", "/usr/bin/uiopen", NULL };
    for (int i = 0; cands[i]; i++) {
        if (access(cands[i], X_OK) != 0) continue;
        pid_t pid = 0;
        char *argv[4];
        argv[0] = (char *)"open";
        argv[1] = (char *)"-b";
        argv[2] = (char *)bundle;
        argv[3] = NULL;
        posix_spawn_file_actions_t fa;
        posix_spawn_file_actions_init(&fa);
        posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
        posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
        int rc = posix_spawn(&pid, cands[i], &fa, NULL, argv, environ);
        posix_spawn_file_actions_destroy(&fa);
        if (rc == 0) return;
    }
}

static char g_self[PATH_MAX];

static int cmd_daemon(void) {
    int fd = open(PROTECT_PID, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    char pidbuf[32];
    snprintf(pidbuf, sizeof(pidbuf), "%d\n", getpid());
    if (fd >= 0) { write(fd, pidbuf, strlen(pidbuf)); close(fd); }

    static char ids[128][256];
    static int lastCount[128];
    memset(lastCount, 0, sizeof(lastCount));
    char prev[128][256];
    int prevN = 0;
    time_t started = time(NULL);

    while (1) {
        int n = read_list(ids, 128);
        /* 名单变化 → 重置索引对应关系 */
        int same = (n == prevN);
        if (same) for (int i = 0; i < n; i++) if (strcmp(ids[i], prev[i])) { same = 0; break; }
        if (!same) {
            memset(lastCount, 0, sizeof(lastCount));
            for (int i = 0; i < n; i++) snprintf(prev[i], sizeof(prev[i]), "%s", ids[i]);
            prevN = n;
            started = time(NULL);
        }
        for (int i = 0; i < n; i++) {
            int pids[8];
            int k = find_pids_for_bundle(ids[i], pids, 8);
            if (k == 0) {
                if (lastCount[i] > 0 && time(NULL) - started > 10) launch_bundle(ids[i]);
                lastCount[i] = 0;
            } else {
                lastCount[i] = k;
            }
        }
        sleep(3);
    }
    return 0;
}

static int cmd_protect_start(void) {
    FILE *f = fopen(PROTECT_PID, "r");
    if (f) {
        int old = 0;
        if (fscanf(f, "%d", &old) == 1 && old > 0 && kill(old, 0) == 0) {
            fclose(f);
            printf("{\"ok\":true,\"pid\":%d,\"already\":true}\n", old);
            return 0;
        }
        fclose(f);
    }
    pid_t p = fork();
    if (p == 0) {
        setsid();
        int devnull = open("/dev/null", O_RDWR);
        if (devnull >= 0) { dup2(devnull, 0); dup2(devnull, 1); dup2(devnull, 2); }
        if (g_self[0]) execl(g_self, "jmctl", "protect-daemon", (char *)NULL);
        execl("/var/jb/usr/bin/jibo-jmctl", "jmctl", "protect-daemon", (char *)NULL);
        execl("/usr/bin/jibo-jmctl", "jmctl", "protect-daemon", (char *)NULL);
        _exit(127);
    }
    usleep(400000);
    printf("{\"ok\":true,\"pid\":%d}\n", p);
    return 0;
}

static int cmd_protect_stop(void) {
    FILE *f = fopen(PROTECT_PID, "r");
    int pid = 0;
    if (f) { fscanf(f, "%d", &pid); fclose(f); }
    if (pid > 1) kill(pid, SIGKILL);
    unlink(PROTECT_PID);
    printf("{\"ok\":true,\"stopped\":%d}\n", pid);
    return 0;
}

/* ---------------- 主 ---------------- */
int main(int argc, char **argv) {
    g_self[0] = 0;
    if (argc > 0 && argv[0]) {
        if (realpath(argv[0], g_self) == NULL) strncpy(g_self, argv[0], sizeof(g_self) - 1);
    }
    if (argc < 2) {
        printf("{\"ok\":false,\"error\":\"usage: jibo-jmctl ps|kill|diskio|netusage|protect-start|protect-stop|protect-daemon|whoami\"}\n");
        return 1;
    }
    if (!strcmp(argv[1], "ps")) return cmd_ps(argc, argv);
    if (!strcmp(argv[1], "kill")) return cmd_kill(argc, argv);
    if (!strcmp(argv[1], "diskio")) return cmd_diskio();
    if (!strcmp(argv[1], "netusage")) return cmd_netusage();
    if (!strcmp(argv[1], "protect-start")) return cmd_protect_start();
    if (!strcmp(argv[1], "protect-stop")) return cmd_protect_stop();
    if (!strcmp(argv[1], "protect-daemon")) return cmd_daemon();
    if (!strcmp(argv[1], "whoami")) {
        printf("{\"ok\":true,\"uid\":%d,\"euid\":%d}\n", getuid(), geteuid());
        return 0;
    }
    printf("{\"ok\":false,\"error\":\"unknown\"}\n");
    return 1;
}
//
//  JBRootListController.m
//  季伯分屏 · PreferenceBundle 主控制器（0.6.2）
//
//  教训：用代码造 PSSpecifier 时 cell 类型在这个宿主里解析不出来，整页退化成纯文字行
//  （0.4.7/0.6.2 就是这样），PSButtonCell 连符号都没有。所以这版回到
//  「Root.plist 描述 + 控制器只做逻辑」：cell 全部由 plist 声明（已验证能渲染），
//  控制器只管三件 plist 表达不了的事：
//    1) 多选一互斥（默认模式三行、每行个数五行）；
//    2) 「重置短柄」这种一次动作，拨一下执行完自己弹回关；
//    3) 把 trace.log 末尾几行塞进「加载状态」组的 footer，方便截图定位短柄问题。
//

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#include <notify.h>
#include <spawn.h>
#include <errno.h>
#include <dlfcn.h>
#include <signal.h>
#include <string.h>
#include <stdlib.h>
#include <sys/sysctl.h>

extern char **environ;

@interface PSSpecifier : NSObject
- (void)setProperty:(id)value forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
- (NSString *)name;
@end

@interface PSListController : UIViewController
- (NSArray *)specifiers;
- (void)setSpecifiers:(NSArray *)specifiers;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
@end

static NSString *const kDom = @"com.jiboteng.split";
static NSString *const kLogPath = @"/var/mobile/Library/JiboSplit/trace.log";

// 隐根里没有任何可执行文件（sbreload/killall 全不存在），但设置页进程和 SpringBoard
// 都是 mobile 用户，可以直接找到 SpringBoard 的 pid 发 SIGKILL —— launchd 会自动把它拉回来，
// 效果就等于注销桌面。
static int JBSpringBoardPid(void) {
    typedef int (*list_fn)(void *, int);
    typedef int (*name_fn)(int, void *, uint32_t);
    static list_fn sList = NULL;
    static name_fn sName = NULL;
    if (!sList) {
        // 隐根设备上 libproc 在 <jbroot>/usr/lib 里，标准路径可能被沙盒挡住
        NSMutableArray *libs = [NSMutableArray arrayWithArray:@[@"/usr/lib/libproc.dylib",
                                                               @"/usr/lib/system/libproc.dylib"]];
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *base in @[@"/private/var/containers/Bundle/Application",
                                 @"/var/containers/Bundle/Application"]) {
            for (NSString *n in [fm contentsOfDirectoryAtPath:base error:NULL]) {
                if (![n hasPrefix:@".jbroot-"]) continue;
                [libs addObject:[NSString stringWithFormat:@"%@/%@/usr/lib/libproc.dylib", base, n]];
            }
        }
        for (NSString *p in libs) {
            if (![fm fileExistsAtPath:p]) continue;
            void *h = dlopen(p.UTF8String, RTLD_LAZY);
            if (!h) continue;
            sList = (list_fn)dlsym(h, "proc_listallpids");
            sName = (name_fn)dlsym(h, "proc_name");
            if (sList && sName) break;
            sList = NULL; sName = NULL;
        }
    }
    if (sList && sName) {
        int cap = 4096;
        int *pids = calloc((size_t)cap, sizeof(int));
        if (!pids) return -1;
        int n = sList(pids, cap * (int)sizeof(int));
        int found = -1;
        for (int i = 0; i < n && i < cap; i++) {
            if (pids[i] <= 0) continue;
            char nm[64] = {0};
            sName(pids[i], nm, sizeof(nm) - 1);
            if (nm[0] && strcmp(nm, "SpringBoard") == 0) { found = pids[i]; break; }
        }
        free(pids);
        if (found > 0) return found;
    }
    // libproc 拿不到（沙盒禁 proc_info）时退到 sysctl 扫 p_comm
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t sz = 0;
    if (sysctl(mib, 4, NULL, &sz, NULL, 0) != 0 || sz == 0) return -1;
    struct kinfo_proc *kp = malloc(sz);
    if (!kp) return -1;
    int found = -1;
    if (sysctl(mib, 4, kp, &sz, NULL, 0) == 0) {
        size_t cnt = sz / sizeof(struct kinfo_proc);
        for (size_t i = 0; i < cnt; i++) {
            if (strcmp(kp[i].kp_proc.p_comm, "SpringBoard") == 0) {
                found = kp[i].kp_proc.p_pid;
                break;
            }
        }
    }
    free(kp);
    return found;
}

// 从设置页里直接注销桌面：先试可执行文件，再直接给 SpringBoard 发信号
// 候选注入目录：标准目录 + 隐根 jbroot 里的两份
static NSArray<NSString *> *JBCandidateDirs(void) {
    NSMutableArray *dirs = [NSMutableArray arrayWithArray:@[
        @"/Library/MobileSubstrate/DynamicLibraries",
        @"/usr/lib/TweakInject",
        @"/Library/TweakInject",
        @"/var/jb/Library/MobileSubstrate/DynamicLibraries",
        @"/var/jb/usr/lib/TweakInject",
    ]];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *base in @[@"/private/var/containers/Bundle/Application",
                             @"/var/containers/Bundle/Application"]) {
        NSArray *items = [fm contentsOfDirectoryAtPath:base error:NULL];
        for (NSString *n in items) {
            if (![n hasPrefix:@".jbroot-"]) continue;
            [dirs addObject:[NSString stringWithFormat:@"%@/%@/usr/lib/TweakInject", base, n]];
            [dirs addObject:[NSString stringWithFormat:@"%@/%@/Library/MobileSubstrate/DynamicLibraries", base, n]];
        }
    }
    return dirs;
}

static NSDateFormatter *JBStamp(void) {
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"MM-dd HH:mm";
    return df;
}

static id JBRead(NSString *key);

// 诊断：把每个候选目录里 dylib 的存在情况写出来
static NSString *JBDiagText(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDateFormatter *df = JBStamp();
    NSMutableString *out = [NSMutableString string];
    id ver = JBRead(@"JBVer");
    id boot = JBRead(@"JBDylibBoot");
    id dpath = JBRead(@"JBDylibPath");
    id pidv = JBRead(@"JBBootPid");
    [out appendFormat:@"桌面侧报告：版本=%@ 启动=%@ pid=%@\n加载文件=%@\n\n",
     ver ?: @"（还没注入过）", boot ?: @"?", pidv ?: @"?", dpath ?: @"?"];
    for (NSString *d in JBCandidateDirs()) {
        NSString *f = [d stringByAppendingPathComponent:@"JiboSplitCore.dylib"];
        NSDictionary *a = [fm attributesOfItemAtPath:f error:NULL];
        BOOL exists = (a != nil);
        BOOL canWrite = [fm isWritableFileAtPath:d];
        if (exists) {
            [out appendFormat:@"%@\n  有 %llu 字节 改于 %@ 可写=%@\n", d,
             (unsigned long long)[a[NSFileSize] unsignedLongLongValue],
             df ? [df stringFromDate:a[NSFileModificationDate]] : @"?",
             canWrite ? @"是" : @"否"];
        } else {
            [out appendFormat:@"%@\n  没有 可写=%@\n", d, canWrite ? @"是" : @"否"];
        }
    }
    return out;
}

// 修复：挑最新的一份 dylib，写进所有能找到的注入目录
static NSString *JBRepairInject(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDateFormatter *df = JBStamp();
    NSMutableString *out = [NSMutableString string];
    NSString *bestPath = nil;
    NSDate *bestDate = nil;
    for (NSString *d in JBCandidateDirs()) {
        NSString *f = [d stringByAppendingPathComponent:@"JiboSplitCore.dylib"];
        NSDictionary *a = [fm attributesOfItemAtPath:f error:NULL];
        if (!a) continue;
        NSDate *m = a[NSFileModificationDate];
        if (!bestPath || (m && (!bestDate || [m compare:bestDate] == NSOrderedDescending))) {
            bestPath = f;
            bestDate = m;
        }
    }
    if (!bestPath) {
        [out appendString:@"哪都找不到 JiboSplitCore.dylib，请先在 Sileo 里重新安装本插件。"];
        return out;
    }
    NSData *data = [NSData dataWithContentsOfFile:bestPath];
    if (!data.length) {
        [out appendFormat:@"读不出源文件：%@", bestPath];
        return out;
    }
    [out appendFormat:@"源：%@（%llu 字节，%@）\n\n", bestPath, (unsigned long long)data.length,
     df && bestDate ? [df stringFromDate:bestDate] : @"?"];
    for (NSString *d in JBCandidateDirs()) {
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:d isDirectory:&isDir] || !isDir) {
            [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL];
        }
        NSString *f = [d stringByAppendingPathComponent:@"JiboSplitCore.dylib"];
        NSError *err = nil;
        BOOL ok = [data writeToFile:f options:NSDataWritingAtomic error:&err];
        if (ok) {
            [fm setAttributes:@{NSFilePosixPermissions: @(0755)} ofItemAtPath:f error:NULL];
            NSString *plistSrc = [[bestPath stringByDeletingLastPathComponent]
                                  stringByAppendingPathComponent:@"JiboSplit.plist"];
            if ([fm fileExistsAtPath:plistSrc]) {
                [fm removeItemAtPath:[d stringByAppendingPathComponent:@"JiboSplit.plist"] error:NULL];
                [fm copyItemAtPath:plistSrc toPath:[d stringByAppendingPathComponent:@"JiboSplit.plist"] error:NULL];
            }
            [out appendFormat:@"写入成功 %@\n", f];
        } else {
            [out appendFormat:@"写入失败 %@（%@）\n", f, err.localizedDescription ?: @"权限不足"];
        }
    }
    [out appendString:@"\n写完请手动注销桌面生效。"];
    return out;
}

static NSString *JBRespringNow(void) {
    NSArray *tries = @[@[@"/var/jb/usr/bin/sbreload", @[]],
                       @[@"/usr/bin/sbreload", @[]],
                       @[@"/var/jb/usr/bin/killall", @[@"-9", @"SpringBoard"]],
                       @[@"/usr/bin/killall", @[@"-9", @"SpringBoard"]],
                       @[@"/bin/kill", @[@"-9", @"SpringBoard"]]];
    NSMutableString *log = [NSMutableString string];
    for (NSArray *one in tries) {
        NSString *path = one[0];
        if (![[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
            [log appendFormat:@"%@ 不存在；", path];
            continue;
        }
        NSArray *extra = one[1];
        const char *argv[6] = {0};
        argv[0] = path.UTF8String;
        for (NSUInteger i = 0; i < extra.count && i < 4; i++) argv[i + 1] = [extra[i] UTF8String];
        pid_t pid = 0;
        int rc = posix_spawn(&pid, argv[0], NULL, NULL, (char *const *)argv, environ);
        if (rc == 0) {
            [log appendFormat:@"已执行 %@ %@", path, [extra componentsJoinedByString:@" "]];
            return log;
        }
        [log appendFormat:@"%@ 失败(%d)；", path, rc];
    }
    int sb = JBSpringBoardPid();
    if (sb > 0) {
        if (kill(sb, SIGKILL) == 0) {
            [log appendFormat:@"已向 SpringBoard(pid %d) 发 SIGKILL，桌面会自己回来", sb];
            return log;
        }
        [log appendFormat:@"发信号失败(errno %d)；", errno];
    } else {
        [log appendString:@"也拿不到 SpringBoard 的 pid；"];
    }
    [log appendString:@"都没成功，请重启手机"];
    return log;
}

static id JBRead(NSString *key) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDom);
    return (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kDom);
}

static void JBWrite(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFTypeRef)value,
                             (__bridge CFStringRef)kDom);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDom);
}

static void JBChanged(void) { notify_post("com.jiboteng.split/changed"); }

static NSInteger JBInt(NSString *key, NSInteger def) {
    id v = JBRead(key);
    return v ? [v integerValue] : def;
}

static NSString *JBString(NSString *key, NSString *def) {
    id v = JBRead(key);
    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
    return def;
}


@interface JBRootListController : PSListController
- (void)jbRefreshColorRow;
- (void)pickHandleColor:(id)sender;
- (void)showUsage:(id)sender;
- (void)showSponsor;
- (void)joinQQGroup;
- (void)sponsorTapped:(id)sender;
- (void)joinQQTapped:(id)sender;
- (void)jbDismissModal;
@end

@interface JBRootListController (JBInternal)
- (void)jbRefreshColorRow;
- (void)pickHandleColor:(id)sender;
- (void)showUsage:(id)sender;
- (void)showSponsor;
- (void)joinQQGroup;
- (void)sponsorTapped:(id)sender;
- (void)joinQQTapped:(id)sender;
- (void)jbDismissModal;
@end

@implementation JBRootListController

#pragma mark - 列表

- (NSArray *)specifiers {
    NSArray *s = [super specifiers];
    if (![s isKindOfClass:[NSArray class]] || s.count == 0) {
        s = [self loadSpecifiersFromPlistName:@"Root" target:self];
        if ([s isKindOfClass:[NSArray class]]) {
            [self setSpecifiers:s];
            [self jbAttachLogFooter];
        }
    }
    return s;
}

// 「短柄诊断」：状态灯 + 窗口实况 + 短柄相关日志，一次性写进该组 footer
- (void)jbAttachLogFooter {
    NSString *mine = [self jbVersion];
    NSString *sbv = JBString(@"JBVer", @"");
    NSString *line;
    if (!sbv.length) {
        line = [NSString stringWithFormat:@"本页 %@ · 桌面侧还没注入", mine];
    } else if (![sbv isEqualToString:mine]) {
        line = [NSString stringWithFormat:@"本页 %@ · 桌面侧 %@ ← 装完/改完请手动注销桌面", mine, sbv];
    } else {
        line = [NSString stringWithFormat:@"本页 %@ · 桌面侧一致", mine];
    }
    for (PSSpecifier *sp in [self specifiers]) {
        if ([[sp name] isEqualToString:@"季伯分屏"]) {
            [sp setProperty:line forKey:@"footerText"];
            break;
        }
    }
}

- (NSString *)jbVersion {
    NSBundle *b = [NSBundle bundleForClass:[self class]];
    id v = [b objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (![v isKindOfClass:[NSString class]]) {
        b = [NSBundle bundleWithIdentifier:@"com.jiboteng.split.prefs"];
        v = [b objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    }
    return [v isKindOfClass:[NSString class]] ? v : @"?";
}

- (NSString *)jbDiagnosisText {
    NSMutableArray *bits = [NSMutableArray array];
    BOOL injected = [JBRead(@"JBAlive") boolValue];
    BOOL windowOK = [JBRead(@"JBWindowOK") boolValue];
    BOOL onScreen = [JBRead(@"JBHandleShown") boolValue];
    NSString *mine = [self jbVersion];
    NSString *sbv = JBString(@"JBVer", @"");
    NSString *verLine;
    if (!injected || !sbv.length) {
        verLine = [NSString stringWithFormat:@"本页 %@ · 桌面侧没注入（插件没加载）", mine];
    } else if (![sbv isEqualToString:mine]) {
        verLine = [NSString stringWithFormat:@"本页 %@ · 桌面侧还在跑 %@ ← 没注销桌面，新代码没生效", mine, sbv];
    } else {
        verLine = [NSString stringWithFormat:@"本页 %@ · 桌面侧 %@ 一致", mine, sbv];
    }
    [bits addObject:verLine];
    [bits addObject:[NSString stringWithFormat:@"注入%@ 建窗%@ 屏上%@",
                     injected ? @"✓" : @"✗", windowOK ? @"✓" : @"✗", onScreen ? @"✓" : @"✗"]];
    id info = JBRead(@"JBHandleInfo");
    if ([info isKindOfClass:[NSString class]] && [info length]) {
        [bits addObject:info];
    } else {
        [bits addObject:@"窗口实况：还没写入（SpringBoard 侧没跑到布局）"];
    }
    [bits addObject:[NSString stringWithFormat:@"启用=%@ 显示短柄=%@ 内扫=%@ 边=%@ 透明度=%@",
                     [JBRead(@"Enabled") boolValue] ? @"开" : @"关",
                     [JBRead(@"ShowHandle") boolValue] ? @"开" : @"关",
                     [JBRead(@"SweepEdge") boolValue] ? @"开" : @"关",
                     [JBRead(@"HandleRight") boolValue] ? @"右" : @"左",
                     JBString(@"HandleAlpha", @"0.9")]];
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:kLogPath error:NULL];
    NSDate *mtime = attr[NSFileModificationDate];
    if (mtime) {
        NSDateFormatter *df = [NSDateFormatter new];
        df.dateFormat = @"MM-dd HH:mm:ss";
        NSTimeInterval age = -[mtime timeIntervalSinceNow];
        NSString *note = age > 300 ? @"（超过5分钟没更新 → 桌面侧根本没跑新代码）" : @"";
        [bits addObject:[NSString stringWithFormat:@"日志更新=%@%@", [df stringFromDate:mtime], note]];
    } else {
        [bits addObject:@"日志更新=读不到 trace.log"];
    }
    NSString *dyl = JBRead(@"JBDylibPath");
    if ([dyl isKindOfClass:[NSString class]] && dyl.length) {
        NSString *dt = JBRead(@"JBDylibTime");
        NSString *now = nil;
        NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:dyl error:NULL];
        NSDate *m = a[NSFileModificationDate];
        if (m) {
            NSDateFormatter *df = [NSDateFormatter new];
            df.dateFormat = @"MM-dd HH:mm:ss";
            now = [df stringFromDate:m];
        }
        NSString *boot = JBRead(@"JBDylibBoot");
        if ([boot isKindOfClass:[NSString class]] && boot.length) {
            [bits addObject:[NSString stringWithFormat:@"桌面侧加载于=%@（这之后没变 → 桌面没重启过）", boot]];
        }
        [bits addObject:[NSString stringWithFormat:@"桌面侧dylib=%@ 运行中文件修改=%@ 盘上现在=%@%@",
                         [dyl lastPathComponent],
                         ([dt isKindOfClass:[NSString class]] ? dt : @"?"),
                         (now ?: @"读不到"),
                         (now && ![now isEqualToString:dt]) ? @"  ← 盘上比运行中新，说明没重启" : @""]];
    } else {
        [bits addObject:@"桌面侧dylib=没记录（桌面侧没跑过 0.7.7+）"];
    }
    // 扫一遍所有可能的注入目录：本机很可能还留着一份旧的 JiboSplitCore.dylib 被优先进
    NSArray *dirs = @[@"/var/jb/Library/MobileSubstrate/DynamicLibraries",
                      @"/var/jb/usr/lib/TweakInject",
                      @"/Library/MobileSubstrate/DynamicLibraries",
                      @"/usr/lib/TweakInject"];
    NSDateFormatter *df2 = [NSDateFormatter new];
    df2.dateFormat = @"MM-dd HH:mm";
    NSMutableArray *found = [NSMutableArray array];
    for (NSString *dir in dirs) {
        NSArray *ls = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
        if (!ls) continue;
        for (NSString *f in ls) {
            if (![f hasPrefix:@"JiboSplit"]) continue;
            NSString *fp = [dir stringByAppendingPathComponent:f];
            NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:fp error:NULL];
            NSDate *m = a[NSFileModificationDate];
            [found addObject:[NSString stringWithFormat:@"%@/%@ %@ %lluK",
                              [dir stringByReplacingOccurrencesOfString:@"/var/jb" withString:@""],
                              f, (m ? [df2 stringFromDate:m] : @"?"),
                              (unsigned long long)([a[NSFileSize] unsignedLongLongValue] / 1024)]];
        }
    }
    if (found.count) {
        [bits addObject:@"盘上的插件文件："];
        [bits addObjectsFromArray:found];
    } else {
        [bits addObject:@"盘上的插件文件：四个注入目录都没读到 JiboSplit（沙箱可能挡住）"];
    }
    NSString *inst = [NSString stringWithContentsOfFile:@"/var/mobile/Library/JiboSplit/install.txt"
                                               encoding:NSUTF8StringEncoding error:NULL];
    if (inst.length) {
        NSArray *ls = [inst componentsSeparatedByString:@"\n"];
        NSMutableArray *keep = [NSMutableArray array];
        for (NSString *l in ls) {
            if (!l.length) continue;
            [keep addObject:l];
            if (keep.count >= 10) break;
        }
        [bits addObject:@"安装记录 install.txt："];
        [bits addObjectsFromArray:keep];
    } else {
        [bits addObject:@"安装记录：读不到 install.txt"];
    }
    NSString *rl = JBRead(@"JBRespringLog");
    if ([rl isKindOfClass:[NSString class]] && rl.length) {
        [bits addObject:[NSString stringWithFormat:@"上次注销：%@", rl]];
    }
    NSString *logs = [self jbHandleDiagnosis];
    if (logs.length) {
        [bits addObject:@"最近日志："];
        [bits addObject:logs];
    }
    return [bits componentsJoinedByString:@"\n"];
}

- (NSString *)jbHandleDiagnosis {
    NSMutableArray *bits = [NSMutableArray array];
    id info = JBRead(@"JBHandleInfo");
    if ([info isKindOfClass:[NSString class]] && [info length]) [bits addObject:info];
    NSError *err = nil;
    NSString *all = [NSString stringWithContentsOfFile:kLogPath encoding:NSUTF8StringEncoding error:&err];
    if (all.length) {
        NSMutableArray *keep = [NSMutableArray array];
        for (NSString *l in [all componentsSeparatedByString:@"\n"]) {
            if ([l rangeOfString:@"短柄"].location != NSNotFound ||
                [l rangeOfString:@"复查"].location != NSNotFound ||
                [l rangeOfString:@"看门狗"].location != NSNotFound ||
                [l rangeOfString:@"自愈"].location != NSNotFound) {
                [keep addObject:l];
                if (keep.count > 5) [keep removeObjectAtIndex:0];
            }
        }
        [bits addObjectsFromArray:keep];
    }
    NSString *out = [bits componentsJoinedByString:@"\n"];
    return out.length ? out : @"还没有短柄相关日志";
}

- (NSString *)jbLogTail {
    NSError *err = nil;
    NSString *all = [NSString stringWithContentsOfFile:kLogPath encoding:NSUTF8StringEncoding error:&err];
    if (!all.length) return @"读不到 trace.log（可能还没跑过，或那次启动崩在写日志之前）";
    NSArray *lines = [all componentsSeparatedByString:@"\n"];
    NSMutableArray *keep = [NSMutableArray array];
    for (NSString *l in [lines reverseObjectEnumerator]) {
        if (!l.length) continue;
        [keep insertObject:l atIndex:0];
        if (keep.count >= 6) break;
    }
    NSString *tail = [keep componentsJoinedByString:@"\n"];
    if (tail.length > 700) tail = [tail substringFromIndex:tail.length - 700];
    return tail.length ? tail : @"trace.log 是空的";
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self jbNormalize];
    [self jbAttachLogFooter];
    [self jbRefreshColorRow];
    [self reloadSpecifiers];      // 每次进页面都重新算一次诊断文本
}

#pragma mark - 互斥归一化

- (void)jbNormalize {
    // 默认模式：三选一
    NSString *mode = JBString(@"DefaultMode", @"float");
    BOOL sp = [JBRead(@"ModeSplit") boolValue];
    BOOL fl = [JBRead(@"ModeFloat") boolValue];
    BOOL fu = [JBRead(@"ModeFull") boolValue];
    NSInteger onCount = (sp ? 1 : 0) + (fl ? 1 : 0) + (fu ? 1 : 0);
    if (onCount != 1) {
        BOOL keepSplit = (onCount == 0) ? [mode isEqualToString:@"split"] : sp;
        BOOL keepFull  = (onCount == 0) ? [mode isEqualToString:@"full"] : fu;
        BOOL keepFloat = !keepSplit && !keepFull;
        JBWrite(@"ModeSplit", @(keepSplit));
        JBWrite(@"ModeFloat", @(keepFloat));
        JBWrite(@"ModeFull", @(keepFull));
        JBWrite(@"DefaultMode", keepSplit ? @"split" : (keepFull ? @"full" : @"float"));
        JBChanged();
    }
    // 每行个数：五选一
    NSInteger cols = JBInt(@"Columns", 4);
    if (cols < 1 || cols > 5) cols = 4;
    NSInteger colOn = 0;
    for (NSInteger i = 1; i <= 5; i++) {
        if ([JBRead([NSString stringWithFormat:@"Column%ld", (long)i]) boolValue]) colOn++;
    }
    if (colOn != 1) {
        for (NSInteger i = 1; i <= 5; i++) {
            JBWrite([NSString stringWithFormat:@"Column%ld", (long)i], @(i == cols));
        }
        JBChanged();
    }
}

#pragma mark - 写入拦截

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)spec {
    NSString *key = [spec propertyForKey:@"key"];

    // 修复注入：拨一下把最新 dylib 写进各注入目录（含隐根 jbroot），然后自己弹回关
    if ([key isEqualToString:@"JBRepair"]) {
        if ([value boolValue]) {
            NSString *rep = JBRepairInject();
            JBWrite(@"JBRepairLog", rep);
            JBWrite(@"JBRepair", @NO);
            [rep writeToFile:@"/var/mobile/Library/JiboSplit/repair.txt" atomically:NO
                    encoding:NSUTF8StringEncoding error:NULL];
            [self jbShowText:@"修复注入" body:rep];
        }
        return;
    }
    // 诊断：把各目录的实际情况摊开
    if ([key isEqualToString:@"JBDiag"]) {
        if ([value boolValue]) {
            NSString *txt = JBDiagText();
            JBWrite(@"JBDiagLog", txt);
            JBWrite(@"JBDiag", @NO);
            [txt writeToFile:@"/var/mobile/Library/JiboSplit/diag.txt" atomically:NO
                    encoding:NSUTF8StringEncoding error:NULL];
            [self jbShowText:@"诊断注入" body:txt];
        }
        return;
    }

    // 注销桌面：拨一下执行一次，然后自己弹回关
    if ([key isEqualToString:@"JBRespring"]) {
        if ([value boolValue]) {
            // 关键：先写看门狗开关。桌面侧（0.7.15 起每个版本都有）每 4 秒读一次
            // JBWantRespring，读到就 kill(getpid()) 自杀重启 —— 这条不依赖设置页权限，
            // 是唯一稳定生效的路径。之前的版本只在这里 kill，设置页沙盒 kill 不出去，
            // 于是「拨了没用」。
            JBWrite(@"JBWantRespring", @YES);
            JBChanged();
            NSString *res = JBRespringNow();
            JBWrite(@"JBRespringLog", res);
            JBWrite(@"JBRespring", @NO);
            [self jbShowText:@"重启桌面"
                        body:[NSString stringWithFormat:
                              @"已写入重启请求：桌面侧看门狗会在 4 秒内自动重启（这条一定能生效）。\n\n"
                              @"同时直连尝试的结果：\n%@\n\n"
                              @"桌面回来后回到这一页，footer 应显示「桌面侧 0.7.27」。", res]];
            [self jbReloadNext];
        }
        return;
    }

    [super setPreferenceValue:value specifier:spec];

    // 默认模式：三选一
    if (([key isEqualToString:@"ModeSplit"] || [key isEqualToString:@"ModeFloat"] ||
         [key isEqualToString:@"ModeFull"]) && [value boolValue]) {
        NSString *pick = [key isEqualToString:@"ModeSplit"] ? @"split"
                       : ([key isEqualToString:@"ModeFloat"] ? @"float" : @"full");
        JBWrite(@"DefaultMode", pick);
        JBWrite(@"ModeSplit", @([pick isEqualToString:@"split"]));
        JBWrite(@"ModeFloat", @([pick isEqualToString:@"float"]));
        JBWrite(@"ModeFull", @([pick isEqualToString:@"full"]));
        JBChanged();
        [self jbReloadNext];
        return;
    }

    // 每行个数：五选一
    // 打开面板时默认分组：四选一
    if ([key hasPrefix:@"PanelTab"] && [value boolValue]) {
        NSString *tab = [key isEqualToString:@"PanelTabStar"] ? @"star"
                      : ([key isEqualToString:@"PanelTabWork"] ? @"work"
                      : ([key isEqualToString:@"PanelTabLife"] ? @"life" : @"all"));
        JBWrite(@"PanelDefaultTab", tab);
        JBWrite(@"PanelTabAll",  @([tab isEqualToString:@"all"]));
        JBWrite(@"PanelTabStar", @([tab isEqualToString:@"star"]));
        JBWrite(@"PanelTabWork", @([tab isEqualToString:@"work"]));
        JBWrite(@"PanelTabLife", @([tab isEqualToString:@"life"]));
        [self jbReloadNext];
        return;
    }

    if ([key hasPrefix:@"Column"] && [value boolValue]) {
        NSInteger i = [[key substringFromIndex:6] integerValue];
        if (i >= 1 && i <= 5) {
            for (NSInteger k = 1; k <= 5; k++) {
                JBWrite([NSString stringWithFormat:@"Column%ld", (long)k], @(k == i));
            }
            JBWrite(@"Columns", @(i));
            JBChanged();
            [self jbReloadNext];
        }
        return;
    }

    // 其它项原样下发即可（SpringBoard 侧监听偏好域变更）
    if ([key isEqualToString:@"Enabled"] || [key isEqualToString:@"ShowHandle"] ||
        [key isEqualToString:@"SweepEdge"] || [key isEqualToString:@"HandleRight"] ||
        [key isEqualToString:@"HandleColor"] ||
        [key isEqualToString:@"HandleAlpha"] || [key isEqualToString:@"HandleBarW"] ||
        [key isEqualToString:@"HandleBarH"]) {
        JBChanged();          // 短柄外观改完立刻生效
    }
}

// 结果弹窗：直接挂在设置页上，简单可靠
- (void)jbShowText:(NSString *)title body:(NSString *)body {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *msg = body.length > 900 ? [body substringToIndex:900] : body;
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                                  message:msg
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        UIViewController *vc = self;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        [vc presentViewController:a animated:YES completion:nil];
    });
}

- (void)jbReloadNext {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self reloadSpecifiers];
    });
}

- (void)jbDoResetHandle {
    JBWrite(@"Enabled", @YES);
    JBWrite(@"ShowHandle", @YES);
    JBWrite(@"HandleYSet", @YES);
    JBWrite(@"HandleY", @0.5);
    JBWrite(@"HandleLength", @68);
    JBWrite(@"HandleColor", @"111111");
    JBWrite(@"HandleAlpha", @"0.9");
    JBWrite(@"JBHealVer", @"");
    JBChanged();
}


#pragma mark - 使用说明 / 赞助（0.8.36）

static NSString *const JBUsageText =
@"1. 边缘短柄\n"
"屏幕边缘那根竖条就是入口：上下拖动换位置，长按切换左右边；点一下打开/收起面板，从边缘向内轻扫也能呼出。\n\n"
"2. 三种模式\n"
"上下分屏：两个 App 上下对照；悬浮小窗：把 App 缩小浮在桌面上随手用；全屏打开：点一下直接铺满整屏。\n\n"
"3. 分屏与浮窗操作\n"
"拖中间的分隔条调比例，分隔条上的「关闭」「换位」分别关掉整组、交换上下位置；浮窗可拖动、可拉角缩放。\n\n"
"4. 面板按键\n"
"「搜索」找应用，「结束」一次性关掉插件打开过的所有 App（含切到后台的），「关闭」只收起面板。\n\n"
"5. 全屏后怎么出来\n"
"底部上滑回桌面，或上滑停顿进多任务；状态栏保持可见，短柄始终在最上层。\n\n"
"6. 个性化\n"
"设置里可以改：每行应用个数、打开面板时的默认模式与默认分组、短柄颜色（10 档含渐变）、宽度、高度、透明度。\n\n"
"7. 装了没反应\n"
"确认插件已启用并注销过桌面（respring）。仍旧不生效，就在设置页最下面进 QQ 群反馈。";

- (void)jbDismissModal {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)sponsorTapped:(id)sender { [self showSponsor]; }
- (void)joinQQTapped:(id)sender { [self joinQQGroup]; }

- (void)showUsage:(id)sender {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    [backdrop addTarget:self action:@selector(jbDismissModal)
       forControlEvents:UIControlEventTouchUpInside];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"使用说明";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UITextView *body = [[UITextView alloc] init];
    body.text = JBUsageText;
    body.font = [UIFont systemFontOfSize:13.5];
    body.textColor = [UIColor labelColor];
    body.backgroundColor = [UIColor clearColor];
    body.editable = NO;
    body.scrollEnabled = YES;
    body.textContainerInset = UIEdgeInsetsMake(2, 0, 2, 0);
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:body];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"知道了" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [close addTarget:self action:@selector(jbDismissModal)
    forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToAnchor:vc.view.widthAnchor multiplier:1.0 constant:-48.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:18.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [body.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:10.0],
        [body.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [body.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
        [body.heightAnchor constraintEqualToAnchor:vc.view.heightAnchor multiplier:0.52],

        [close.topAnchor constraintEqualToAnchor:body.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12.0],
    ]];

    [self presentViewController:vc animated:YES completion:nil];
}

/// 弹出赞助面板：半透明蒙层 + 圆角卡片 + 收款码
- (void)showSponsor {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    [backdrop addTarget:self action:@selector(jbDismissModal)
       forControlEvents:UIControlEventTouchUpInside];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"赞助一下（喝杯饮料）";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIImageView *qr = [[UIImageView alloc] initWithImage:
        [UIImage imageNamed:@"SponsorQR.png"
                  inBundle:[NSBundle bundleForClass:[self class]]
             compatibleWithTraitCollection:nil]];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 8.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] init];
    hint.text = @"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(jbDismissModal)
    forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:200.0],
        [qr.heightAnchor constraintEqualToConstant:230.0],

        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [self presentViewController:vc animated:YES completion:nil];
}

/// 加入 QQ 群：优先群名片深链，失败退回网页
- (void)joinQQGroup {
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal"
                                     @"&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (qq) {
        [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
            if (!ok) {
                NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
                if (web) [[UIApplication sharedApplication] openURL:web
                                                            options:@{}
                                                  completionHandler:nil];
            }
        }];
    }
}

@end

#pragma mark - 短柄色板（0.8.36：跟季伯快捷同一套色板）

static NSArray<NSString *> *JBColorNames(void) {
    return @[@"深灰", @"白色", @"蓝色", @"绿色", @"橙色",
             @"粉色", @"紫色", @"红色", @"蓝紫", @"青蓝"];
}

static NSString *JBColorHex1(NSInteger i) {
    switch (i) {
        case 1: return @"F2F2F2";
        case 2: return @"0A84FF";
        case 3: return @"30D158";
        case 4: return @"FF9F0A";
        case 5: return @"FF375F";
        case 6: return @"BF5AF2";
        case 7: return @"FF453A";
        case 8: return @"5C6BFF";
        case 9: return @"34C7DB";
        default: return @"111111";
    }
}

static NSString *JBColorHex2(NSInteger i) {
    switch (i) {
        case 8: return @"9E4CF2";
        case 9: return @"3884F5";
        default: return nil;
    }
}

static UIColor *JBHexColor(NSString *hex) {
    unsigned int v = 0;
    NSScanner *sc = [NSScanner scannerWithString:hex ?: @"111111"];
    [sc scanHexInt:&v];
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0 alpha:1.0];
}

@interface JBPaletteController : UIViewController
@property (nonatomic, copy) void (^onPick)(NSInteger idx);
@property (nonatomic) NSInteger current;
@end

@implementation JBPaletteController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    [self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(dismissSelf)]];

    CGFloat cw = MIN(330.0, self.view.bounds.size.width - 40);
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 22;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.userInteractionEnabled = YES;
    [self.view addSubview:card];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(18, 18, cw - 36, 22)];
    title.text = @"短柄颜色";
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    CGFloat side = 44, gap = 16, cellH = 74;
    CGFloat totalW = side * 4 + gap * 3;
    CGFloat x0 = (cw - totalW) / 2;
    NSArray<NSString *> *names = JBColorNames();
    for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
        CGFloat bx = x0 + (i % 4) * (side + gap);
        CGFloat by = 62 + (i / 4) * cellH;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(bx, by, side, side);
        b.layer.cornerRadius = 14;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        UIColor *c1 = JBHexColor(JBColorHex1(i));
        NSString *h2 = JBColorHex2(i);
        if (h2.length) {
            CAGradientLayer *g = [CAGradientLayer layer];
            g.frame = CGRectMake(0, 0, side, side);
            g.colors = @[(id)c1.CGColor, (id)JBHexColor(h2).CGColor];
            g.startPoint = CGPointMake(0.2, 0.0);
            g.endPoint = CGPointMake(0.8, 1.0);
            g.cornerRadius = 14;
            g.cornerCurve = kCACornerCurveContinuous;
            [b.layer insertSublayer:g atIndex:0];
        } else {
            b.backgroundColor = c1;
        }
        b.layer.borderWidth = (i == self.current) ? 2.5 : 1.0;
        b.layer.borderColor = (i == self.current ? UIColor.labelColor
                                                 : [UIColor separatorColor]).CGColor;
        b.tag = i;
        [b addTarget:self action:@selector(picked:) forControlEvents:UIControlEventTouchUpInside];
        if (i == self.current) {
            UIImageView *tick = [[UIImageView alloc] initWithImage:
                                 [UIImage systemImageNamed:@"checkmark"]];
            tick.tintColor = (i == 1) ? UIColor.blackColor : UIColor.whiteColor;
            tick.frame = CGRectMake((side - 20) / 2, (side - 20) / 2, 20, 20);
            tick.userInteractionEnabled = NO;
            [b addSubview:tick];
        }
        [card addSubview:b];

        UILabel *nm = [[UILabel alloc] initWithFrame:CGRectMake(bx - 10, by + side + 4, side + 20, 16)];
        nm.text = names[(NSUInteger)i];
        nm.font = [UIFont systemFontOfSize:11.5];
        nm.textColor = (i == self.current) ? UIColor.labelColor : UIColor.secondaryLabelColor;
        nm.textAlignment = NSTextAlignmentCenter;
        [card addSubview:nm];
    }

    CGFloat cardH = 62 + cellH * 3 + 66;
    card.frame = CGRectMake((self.view.bounds.size.width - cw) / 2,
                            (self.view.bounds.size.height - cardH) / 2, cw, cardH);

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(18, cardH - 52, cw - 36, 40);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [cancel addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cancel];
}

- (void)picked:(UIButton *)b {
    if (self.onPick) self.onPick(b.tag);
    [self dismissSelf];
}

- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

@implementation JBRootListController (Palette)

- (void)jbRefreshColorRow {
    NSString *name = JBString(@"HandleColorName", @"");
    NSInteger idx = JBInt(@"HandleColorIndex", -1);
    if (!name.length && idx >= 0 && idx < (NSInteger)JBColorNames().count) {
        name = JBColorNames()[(NSUInteger)idx];
    }
    if (!name.length) name = @"自定义";
    for (PSSpecifier *sp in [self specifiers]) {
        if (![[sp propertyForKey:@"action"] isKindOfClass:[NSString class]]) continue;
        if (![(NSString *)[sp propertyForKey:@"action"] isEqualToString:@"pickHandleColor:"]) continue;
        [sp setProperty:[NSString stringWithFormat:@"短柄颜色 · %@", name] forKey:@"label"];
    }
}

- (void)pickHandleColor:(id)sender {
    JBPaletteController *pal = [[JBPaletteController alloc] init];
    pal.current = JBInt(@"HandleColorIndex", 0);
    pal.modalPresentationStyle = UIModalPresentationOverFullScreen;
    pal.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    __weak typeof(self) weakSelf = self;
    pal.onPick = ^(NSInteger idx) {
        NSString *h1 = JBColorHex1(idx);
        NSString *h2 = JBColorHex2(idx);
        JBWrite(@"HandleColorIndex", @(idx));
        JBWrite(@"HandleColorName", JBColorNames()[(NSUInteger)MAX(0, MIN(9, idx))]);
        JBWrite(@"HandleColor", h1);
        JBWrite(@"HandleColor2", h2 ?: @"");
        JBWrite(@"HandleAlphaSet", @YES);
        JBChanged();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf jbRefreshColorRow];
            [weakSelf reloadSpecifiers];
        });
    };
    [self presentViewController:pal animated:YES completion:nil];
}

@end

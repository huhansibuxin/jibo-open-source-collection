#import "JMInventory.h"
#import "JMCollector.h"
#import "JMAudit.h"
#include <sys/stat.h>
#include <dirent.h>
#include <dlfcn.h>

uint64_t JMDirectorySize(NSString *path);

#pragma mark - 目录体积（带缓存）
static NSMutableDictionary<NSString *, NSNumber *> *g_sizeCache;
static NSLock *g_sizeLock;
static NSTimeInterval g_sizeStamp = 0;

static uint64_t jm_dirSizeInner(const char *path, int depth) {
    if (depth > 12) return 0;
    DIR *d = opendir(path);
    if (!d) return 0;
    uint64_t total = 0;
    struct dirent *e;
    struct stat st;
    char buf[PATH_MAX];
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.' && (e->d_name[1] == 0 ||
            (e->d_name[1] == '.' && e->d_name[2] == 0))) continue;
        int n = snprintf(buf, sizeof(buf), "%s/%s", path, e->d_name);
        if (n <= 0 || n >= (int)sizeof(buf)) continue;
        if (lstat(buf, &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) total += jm_dirSizeInner(buf, depth + 1);
        else if (S_ISREG(st.st_mode)) total += (uint64_t)st.st_size;
    }
    closedir(d);
    return total;
}

uint64_t JMDirectorySize(NSString *path) {
    if (!path.length) return 0;
    static dispatch_once_t o;
    dispatch_once(&o, ^{
        g_sizeCache = [NSMutableDictionary new];
        g_sizeLock = [NSLock new];
    });
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    [g_sizeLock lock];
    NSNumber *cached = g_sizeCache[path];
    BOOL fresh = (now - g_sizeStamp) < 120;
    [g_sizeLock unlock];
    if (cached && fresh) return cached.unsignedLongLongValue;

    uint64_t sz = jm_dirSizeInner(path.fileSystemRepresentation, 0);
    [g_sizeLock lock];
    g_sizeCache[path] = @(sz);
    g_sizeStamp = now;
    [g_sizeLock unlock];
    return sz;
}

#pragma mark - LSApplicationProxy 运行时桥
@interface JMAppProxyBridge : NSObject
+ (NSArray *)allAppProxies;
@end

@implementation JMAppProxyBridge
+ (NSArray *)allAppProxies {
    Class wsCls = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsCls) {
        dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_LAZY);
        wsCls = NSClassFromString(@"LSApplicationWorkspace");
    }
    if (!wsCls) return @[];
    SEL sel = NSSelectorFromString(@"defaultWorkspace");
    if (![wsCls respondsToSelector:sel]) return @[];
    id (*fn)(id, SEL) = (void *)[wsCls methodForSelector:sel];
    id ws = fn(wsCls, sel);
    if (!ws) return @[];
    SEL sel2 = NSSelectorFromString(@"allInstalledApplications");
    if (![ws respondsToSelector:sel2]) return @[];
    id (*fn2)(id, SEL) = (void *)[ws methodForSelector:sel2];
    id arr = fn2(ws, sel2);
    return [arr isKindOfClass:[NSArray class]] ? arr : @[];
}
@end

static id jm_proxy_get(id proxy, NSString *selName) {
    SEL sel = NSSelectorFromString(selName);
    if (![proxy respondsToSelector:sel]) return nil;
    IMP imp = [proxy methodForSelector:sel];
    id (*fn)(id, SEL) = (void *)imp;
    @try { return fn(proxy, sel); } @catch (__unused NSException *e) { return nil; }
}

#pragma mark - 图标
static UIImage *jm_iconForBundle(NSString *bundlePath, NSString *bundleId) {
    if (!bundlePath.length) return nil;
    NSBundle *b = [NSBundle bundleWithPath:bundlePath];
    NSDictionary *info = b.infoDictionary;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSDictionary *icons = info[@"CFBundleIcons"];
    NSDictionary *primary = icons[@"CFBundlePrimaryIcon"];
    NSArray *files = primary[@"CFBundleIconFiles"];
    if ([files isKindOfClass:[NSArray class]]) {
        for (NSString *f in [files reverseObjectEnumerator]) [names addObject:f];
    }
    NSString *iconName = primary[@"CFBundleIconName"];
    if (iconName) [names insertObject:iconName atIndex:0];
    if (info[@"CFBundleIconFile"]) [names addObject:info[@"CFBundleIconFile"]];

    for (NSString *n in names) {
        for (NSString *suffix in @[@"@3x", @"@2x", @""]) {
            for (NSString *ext in @[@"png", @"PNG"]) {
                NSString *cand = [bundlePath stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"%@%@.%@", n, suffix, ext]];
                UIImage *img = [UIImage imageWithContentsOfFile:cand];
                if (img) return img;
            }
        }
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *list = [fm contentsOfDirectoryAtPath:bundlePath error:nil];
    NSString *best = nil; long long bestSz = 0;
    for (NSString *f in list) {
        NSString *lf = [f lowercaseString];
        if (![lf containsString:@"icon"] || ![lf hasSuffix:@"png"]) continue;
        NSString *p = [bundlePath stringByAppendingPathComponent:f];
        long long s = [[fm attributesOfItemAtPath:p error:nil][NSFileSize] longLongValue];
        if (s > bestSz) { bestSz = s; best = p; }
    }
    if (best) {
        UIImage *img = [UIImage imageWithContentsOfFile:best];
        if (img) return img;
    }
    Class iconCls = NSClassFromString(@"UIImage");
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([iconCls respondsToSelector:sel]) {
        id (*fn)(id, SEL, NSString *, int, double) = (void *)[iconCls methodForSelector:sel];
        @try {
            id img = fn(iconCls, sel, bundleId, 2, 2.0);
            if ([img isKindOfClass:[UIImage class]]) return img;
        } @catch (__unused NSException *e) {}
    }
    return nil;
}

#pragma mark - Inventory
@implementation JMInventory

- (NSArray<JMAppInfo *> *)loadAppsWithProcs:(NSArray<JMProcInfo *> *)procs {
    NSMutableArray<JMAppInfo *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSFileManager *fm = [NSFileManager defaultManager];

    for (id p in [JMAppProxyBridge allAppProxies]) {
        NSString *bid = jm_proxy_get(p, @"bundleIdentifier");
        if (!bid.length || [seen containsObject:bid]) continue;
        id u = jm_proxy_get(p, @"bundleURL");
        NSString *bpath = [u isKindOfClass:[NSURL class]] ? [u path] : nil;
        if (!bpath.length || ![fm fileExistsAtPath:bpath]) continue;

        JMAppInfo *a = [JMAppInfo new];
        a.bundleId = bid;
        a.bundlePath = bpath;
        NSString *name = jm_proxy_get(p, @"localizedName");
        if (!name.length) name = [NSBundle bundleWithPath:bpath].infoDictionary[@"CFBundleDisplayName"];
        if (!name.length) name = bpath.lastPathComponent.stringByDeletingPathExtension;
        a.displayName = name;
        NSString *ver = jm_proxy_get(p, @"shortVersionString");
        a.version = ver.length ? ver : @"";
        id durl = jm_proxy_get(p, @"dataContainerURL");
        if ([durl isKindOfClass:[NSURL class]]) a.dataPath = [durl path];
        NSString *type = jm_proxy_get(p, @"applicationType");
        a.isSystem = [type isEqualToString:@"System"] || [bpath hasPrefix:@"/System/"];
        a.bundleSize = JMDirectorySize(bpath);
        if (a.dataPath.length) a.dataSize = JMDirectorySize(a.dataPath);
        a.icon = jm_iconForBundle(bpath, bid);

        NSString *exe = bpath.lastPathComponent.stringByDeletingPathExtension;
        for (JMProcInfo *q in procs) {
            if (!q.path.length) continue;
            if ([q.path hasPrefix:bpath] ||
                [q.path containsString:[NSString stringWithFormat:@"/%@.app/", exe]]) {
                a.pid = q.pid; a.isRunning = YES; a.proc = q; break;
            }
        }
        [seen addObject:bid];
        [out addObject:a];
    }

    /* 文件系统兜底 */
    NSArray *dirs = @[ @"/Applications", [JMPaths path:@"/Applications"] ];
    for (NSString *dir in dirs) {
        for (NSString *it in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![it hasSuffix:@".app"]) continue;
            NSString *bpath = [dir stringByAppendingPathComponent:it];
            NSDictionary *info = [NSBundle bundleWithPath:bpath].infoDictionary;
            NSString *bid = info[@"CFBundleIdentifier"];
            if (!bid.length || [seen containsObject:bid]) continue;
            [seen addObject:bid];
            JMAppInfo *a = [JMAppInfo new];
            a.bundleId = bid;
            a.bundlePath = bpath;
            a.displayName = info[@"CFBundleDisplayName"] ?: (info[@"CFBundleName"] ?: it.stringByDeletingPathExtension);
            a.version = info[@"CFBundleShortVersionString"] ?: @"";
            a.isSystem = [bpath hasPrefix:@"/System/"];
            a.bundleSize = JMDirectorySize(bpath);
            a.icon = jm_iconForBundle(bpath, bid);
            NSString *exe = it.stringByDeletingPathExtension;
            for (JMProcInfo *q in procs) {
                if ([q.path containsString:[NSString stringWithFormat:@"/%@.app/", exe]]) {
                    a.pid = q.pid; a.isRunning = YES; a.proc = q; break;
                }
            }
            [out addObject:a];
        }
    }
    return out;
}

#pragma mark - dpkg 插件
static NSDictionary *jm_parseStanzas(NSString *text) {
    NSMutableDictionary *map = [NSMutableDictionary new];
    for (NSString *blk in [text componentsSeparatedByString:@"\n\n"]) {
        if (blk.length < 8) continue;
        NSMutableDictionary *d = [NSMutableDictionary new];
        NSString *lastKey = nil;
        for (NSString *line in [blk componentsSeparatedByString:@"\n"]) {
            if (!line.length) continue;
            if ([line hasPrefix:@" "]) {
                if (lastKey) {
                    d[lastKey] = [d[lastKey] stringByAppendingFormat:@"\n%@",
                        [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
                }
                continue;
            }
            NSRange c = [line rangeOfString:@":"];
            if (c.location == NSNotFound) continue;
            NSString *k = [line substringToIndex:c.location];
            NSString *v = [[line substringFromIndex:c.location + 1]
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            d[k] = v;
            lastKey = k;
        }
        NSString *pid2 = d[@"Package"];
        if (pid2.length) map[pid2] = d;
    }
    return map;
}

- (NSArray<JMTweakInfo *> *)loadTweaks {
    NSMutableArray<JMTweakInfo *> *out = [NSMutableArray array];
    NSString *text = [NSString stringWithContentsOfFile:[JMPaths dpkgStatusPath]
                                               encoding:NSUTF8StringEncoding error:nil];
    NSDictionary *stanzas = text.length ? jm_parseStanzas(text) : @{};
    NSString *infoDir = [JMPaths dpkgInfoDir];
    NSFileManager *fm = [NSFileManager defaultManager];

    for (NSString *pid in stanzas.allKeys) {
        NSDictionary *d = stanzas[pid];
        NSString *section = d[@"Section"] ?: @"";
        if ([section containsString:@"System"] || [section containsString:@"admin"]) continue;

        NSString *listPath = [[infoDir stringByAppendingPathComponent:pid]
            stringByAppendingPathExtension:@"list"];
        NSMutableArray *dylibs = [NSMutableArray array];
        for (NSString *line in [[NSString stringWithContentsOfFile:listPath
                    encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]) {
            if ([line hasSuffix:@".dylib"]) [dylibs addObject:line];
        }
        if (dylibs.count == 0 && ![section containsString:@"Tweaks"] &&
            ![section containsString:@"MobileSubstrate"]) {
            continue;
        }

        JMTweakInfo *t = [JMTweakInfo new];
        t.packageId = pid;
        NSString *name = d[@"Name"];
        t.name = name.length ? name : pid;
        t.version = d[@"Version"] ?: @"";
        t.author = d[@"Author"] ?: (d[@"Maintainer"] ?: @"");
        t.section = section;
        t.desc = d[@"Description"] ?: @"";
        t.installedSize = (uint64_t)[d[@"Installed-Size"] longLongValue] * 1024;

        uint64_t sum = 0;
        for (NSString *dl in dylibs) {
            NSString *full = [fm fileExistsAtPath:dl] ? dl : [JMPaths path:dl];
            NSDictionary *at = [fm attributesOfItemAtPath:full error:nil];
            if (at) {
                sum += [at[NSFileSize] unsignedLongLongValue];
                if (!t.dylibPath) t.dylibPath = full;
            }
        }
        t.dylibSize = sum;

        NSString *base = [[dylibs.firstObject lastPathComponent] stringByDeletingPathExtension];
        if (base.length) {
            for (NSString *dir in [JMPaths tweakSearchDirs]) {
                NSString *plistPath = [[dir stringByAppendingPathComponent:base]
                    stringByAppendingPathExtension:@"plist"];
                NSDictionary *pl = [NSDictionary dictionaryWithContentsOfFile:plistPath];
                NSDictionary *f = pl[@"Filter"];
                if ([f isKindOfClass:[NSDictionary class]]) {
                    NSArray *bundles = f[@"Bundles"];
                    if ([bundles isKindOfClass:[NSArray class]]) {
                        t.filterDesc = [bundles componentsJoinedByString:@", "];
                    }
                    break;
                }
            }
        }
        [out addObject:t];
    }

    /* 未登记 dylib */
    NSMutableSet *known = [NSMutableSet set];
    for (JMTweakInfo *t in out) if (t.dylibPath) [known addObject:t.dylibPath.lastPathComponent];
    for (NSString *dir in [JMPaths tweakSearchDirs]) {
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![f hasSuffix:@".dylib"] || [known containsObject:f]) continue;
            [known addObject:f];
            NSString *full = [dir stringByAppendingPathComponent:f];
            JMTweakInfo *t = [JMTweakInfo new];
            t.packageId = [NSString stringWithFormat:@"local.%@", f.stringByDeletingPathExtension];
            t.name = f;
            t.version = @"本地";
            t.author = @"未登记";
            t.section = @"未登记 dylib";
            t.desc = @"磁盘存在但不在 dpkg 数据库中（手工放置或残留）";
            t.dylibPath = full;
            t.dylibSize = [[fm attributesOfItemAtPath:full error:nil][NSFileSize] unsignedLongLongValue];
            t.installedSize = t.dylibSize;
            [out addObject:t];
        }
    }
    return [out sortedArrayUsingComparator:^NSComparisonResult(JMTweakInfo *a, JMTweakInfo *b) {
        if (a.dylibSize != b.dylibSize) return a.dylibSize > b.dylibSize ? NSOrderedAscending : NSOrderedDescending;
        return [a.name localizedCompare:b.name];
    }];
}

- (NSUInteger)crashCount {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSUInteger n = 0;
    for (NSString *d in @[ @"/var/mobile/Library/Logs/CrashReporter",
                           @"/var/jb/Library/Logs/CrashReporter" ]) {
        for (NSString *f in [fm contentsOfDirectoryAtPath:d error:nil]) {
            if ([f hasSuffix:@".ips"] || [f hasSuffix:@".crash"]) n++;
        }
    }
    return n;
}

@end
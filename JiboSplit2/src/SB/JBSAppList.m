#import "JBSAppList.h"
#import "JBSCommon.h"
#import <objc/message.h>

@implementation JBSAppItem
@end

/* 分类表：按 bundle id 前缀，命中即归类；未命中的进"全部" */
static NSArray<NSString *> *JBSWorkPrefixes(void) {
    return @[@"com.apple.iWork", @"com.microsoft", @"com.google", @"com.tencent.xin",
             @"com.tencent.wework", @"com.alibaba", @"com.taobao", @"com.jingdong",
             @"com.bytedance", @"com.yinxiang", @"com.evernote", @"com.dropbox"];
}
static NSArray<NSString *> *JBSLifePrefixes(void) {
    return @[@"com.autonavi", @"com.baidu", @"com.sina", @"com.zhihu", @"com.netease",
             @"com.xingin", @"com.sankuai", @"com.dianping", @"com.taobao.idlefish",
             @"com.ss.iphone.ugc", @"com.xunmeng", @"tv.danmaku", @"com.tencent.QQ",
             @"com.tencent.mqq"];
}

@implementation JBSAppList

+ (NSArray<JBSAppItem *> *)allApps {
    static NSMutableArray<JBSAppItem *> *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableArray array];
        Class LSAppProxy = NSClassFromString(@"LSApplicationProxy");
        Class LSWorkspace = NSClassFromString(@"LSApplicationWorkspace");
        if (!LSAppProxy || !LSWorkspace) {
            JBSLOG(@"LS* 类缺失，应用列表为空");
            return;
        }
        id ws = ((id (*)(id, SEL))objc_msgSend)((id)LSWorkspace, sel_registerName("defaultWorkspace"));
        NSArray *all = ((id (*)(id, SEL))objc_msgSend)(ws, sel_registerName("allInstalledApplications"));
        NSArray *keepApple = @[@"com.apple.mobilesafari", @"com.apple.MobileSMS",
                               @"com.apple.mobilemail", @"com.apple.Maps",
                               @"com.apple.mobilenotes", @"com.apple.calculator",
                               @"com.apple.Photos", @"com.apple.camera"];
        for (id proxy in all) {
            NSString *bid = ((id (*)(id, SEL))objc_msgSend)(proxy, sel_registerName("applicationIdentifier"));
            if (bid.length == 0) continue;
            if ([bid hasPrefix:@"com.apple."] && ![keepApple containsObject:bid]) continue;

            NSString *name = ((id (*)(id, SEL))objc_msgSend)(proxy, sel_registerName("localizedName"));
            if (name.length == 0) name = bid;

            JBSAppItem *it = [JBSAppItem new];
            it.bundleID = bid;
            it.name = name;
            NSString *cat = @"其他";
            for (NSString *p in JBSWorkPrefixes()) if ([bid hasPrefix:p]) { cat = @"工作"; break; }
            if ([cat isEqualToString:@"其他"])
                for (NSString *p in JBSLifePrefixes()) if ([bid hasPrefix:p]) { cat = @"生活"; break; }
            it.category = cat;
            [cache addObject:it];
        }
        [cache sortUsingComparator:^NSComparisonResult(JBSAppItem *a, JBSAppItem *b) {
            return [a.name localizedStandardCompare:b.name];
        }];
        JBSLOG(@"枚举到 %lu 个可调用 App", (unsigned long)cache.count);
    });
    return cache;
}

+ (NSArray<JBSAppItem *> *)appsForCategory:(JBSAppCategory)cat {
    NSArray<JBSAppItem *> *all = [self allApps];
    NSArray<NSString *> *favs = [self favoriteBundleIDs];

    if (cat == JBSAppCategoryAll) return all;
    if (cat == JBSAppCategoryCommon) {
        /* 常用 = 收藏在前，其次最近使用，再其次补满 */
        NSMutableArray *out = [NSMutableArray array];
        for (NSString *bid in favs) {
            for (JBSAppItem *it in all) if ([it.bundleID isEqualToString:bid]) { [out addObject:it]; break; }
        }
        NSArray *recents = JBSPrefArray(kJBSRecents);
        for (NSString *bid in recents) {
            BOOL dup = NO;
            for (JBSAppItem *o in out) if ([o.bundleID isEqualToString:bid]) { dup = YES; break; }
            if (dup) continue;
            for (JBSAppItem *it in all) if ([it.bundleID isEqualToString:bid]) { [out addObject:it]; break; }
        }
        if (out.count < 6) {
            for (JBSAppItem *it in all) {
                if (out.count >= 8) break;
                BOOL dup = NO;
                for (JBSAppItem *o in out) if ([o.bundleID isEqualToString:it.bundleID]) { dup = YES; break; }
                if (!dup) [out addObject:it];
            }
        }
        return out;
    }
    NSString *want = (cat == JBSAppCategoryWork) ? @"工作" : @"生活";
    NSMutableArray *out = [NSMutableArray array];
    for (JBSAppItem *it in all) if ([it.category isEqualToString:want]) [out addObject:it];
    return out;
}

+ (NSArray<JBSAppItem *> *)search:(NSString *)query {
    if (query.length == 0) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (JBSAppItem *it in [self allApps]) {
        if ([it.name localizedCaseInsensitiveContainsString:query] ||
            [it.bundleID localizedCaseInsensitiveContainsString:query])
            [out addObject:it];
        if (out.count >= 40) break;
    }
    return out;
}

+ (UIImage *)iconForBundle:(NSString *)bid size:(CGFloat)size {
    static NSCache *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; cache.countLimit = 120; });
    NSString *key = [NSString stringWithFormat:@"%@-%0.f", bid, size];
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;

    Class LSAppProxy = NSClassFromString(@"LSApplicationProxy");
    if (!LSAppProxy) return nil;
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)LSAppProxy,
                sel_registerName("applicationProxyForIdentifier:"), bid);
    if (!proxy) return nil;

    UIImage *img = nil;
    if ([proxy respondsToSelector:sel_registerName("iconForSize:scale:")]) {
        img = ((id (*)(id, SEL, double, double))objc_msgSend)(proxy,
              sel_registerName("iconForSize:scale:"), (double)size, 3.0);
    }
    if (!img) {
        NSURL *url = ((id (*)(id, SEL))objc_msgSend)(proxy, sel_registerName("bundleURL"));
        NSString *path = url.path;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                              [path stringByAppendingPathComponent:@"Info.plist"]];
        NSArray *icons = info[@"CFBundleIcons"][@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"];
        if (!icons) {
            NSString *single = info[@"CFBundleIconFile"];
            icons = single ? @[single] : @[];
        }
        for (NSString *n in [icons reverseObjectEnumerator]) {
            NSString *f = [n hasSuffix:@".png"] ? n : [n stringByAppendingString:@"@3x.png"];
            img = [UIImage imageWithContentsOfFile:[path stringByAppendingPathComponent:f]];
            if (img) break;
        }
    }
    if (img) [cache setObject:img forKey:key];
    return img;
}

+ (NSArray<NSString *> *)favoriteBundleIDs {
    return JBSPrefArray(kJBSFavorites);
}

+ (void)setFavorite:(NSString *)bid on:(BOOL)on {
    if (bid.length == 0) return;
    NSArray *existing = [self favoriteBundleIDs];
    NSMutableArray *arr = [NSMutableArray array];
    if (existing) [arr addObjectsFromArray:existing];
    BOOL has = [arr containsObject:bid];
    if (on && !has) [arr insertObject:bid atIndex:0];
    if (!on && has) [arr removeObject:bid];
    JBSPrefSet(kJBSFavorites, (__bridge CFPropertyListRef)[arr copy]);
}

+ (void)noteRecent:(NSString *)bid {
    if (bid.length == 0) return;
    NSMutableArray *arr = [NSMutableArray array];
    NSArray *existing = JBSPrefArray(kJBSRecents);
    if (existing) [arr addObjectsFromArray:existing];
    [arr removeObject:bid];
    [arr insertObject:bid atIndex:0];
    if (arr.count > 8) {
        NSArray *trimmed = [arr subarrayWithRange:NSMakeRange(0, 8)];
        arr = [NSMutableArray arrayWithArray:trimmed];
    }
    JBSPrefSet(kJBSRecents, (__bridge CFPropertyListRef)[arr copy]);
}

@end
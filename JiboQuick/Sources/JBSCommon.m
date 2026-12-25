#import "JBSQuick.h"
#import "JBSChangelog.h"
#import <objc/message.h>
#include <stdarg.h>

NSString *const kJBSQuickDomain = @"com.jiboteng.quick";
NSString *const kJBSQuickPrefsChanged = @"com.jiboteng.quick/preferences";

CGFloat JBSQuickPrefDouble(NSString *key, CGFloat fallback) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kJBSQuickDomain);
    if ([v respondsToSelector:@selector(doubleValue)]) return [v doubleValue];
    return fallback;
}

BOOL JBSQuickPrefBool(NSString *key, BOOL fallback) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kJBSQuickDomain);
    /* 关键：CFBoolean 只响应 boolValue，NSNumber 也响应。但如果用户存过字符串
     * "0"/"1"（手工改 plist 会这样），boolValue 会返回 YES —— 所以要显式判类型。 */
    if ([v isKindOfClass:NSNumber.class]) return [v boolValue];
    if ([v isKindOfClass:NSString.class]) {
        NSString *s = [(NSString *)v lowercaseString];
        if ([s isEqualToString:@"0"] || [s isEqualToString:@"no"] || [s isEqualToString:@"false"])
            return NO;
        return s.length > 0;
    }
    return fallback;
}

NSString *JBSQuickPrefString(NSString *key, NSString *fallback) {
    if (!key.length) return fallback;
    /* 不再先 Synchronize：那是一次同步落盘 IPC，SpringBoard 主线程上每次读
     * 都要等 cfprefsd 刷盘。CopyAppValue 读到的本来就是 cfprefsd 里的最新值。 */
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           CFSTR("com.jiboteng.quick"));
    if ([v isKindOfClass:NSString.class]) return v;
    return fallback;
}

NSInteger JBSQuickPrefInt(NSString *key, NSInteger fallback) {
    id v = (__bridge_transfer id)CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                           (__bridge CFStringRef)kJBSQuickDomain);
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return fallback;
}

void JBSQuickSetPref(NSString *key, id value) {
    if (!key.length) return;
    if (value) {
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 (__bridge CFPropertyListRef)value,
                                 (__bridge CFStringRef)kJBSQuickDomain);
    } else {
        CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL,
                                 (__bridge CFStringRef)kJBSQuickDomain);
    }
    /* 这里原来还有一次 CFPreferencesAppSynchronize：拖一下短柄、拨一个开关都要
     * 同步等 cfprefsd 落盘，主线程被按住。SetAppValue 之后值已在 cfprefsd 里，
     * 落盘交给它自己合并，跨进程读也立刻是新值。 */
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kJBSQuickPrefsChanged,
                                         NULL, NULL, true);
}

static NSString *JBSQuickLogPath(void) {
    static NSString *path = nil;
    if (path) return path;
    /* rootless 前缀是 /var/jb，但 /var/mobile 在所有方案里都是真实路径
     * （rootless 只把系统分区搬进 /var/jb，数据分区不变）。 */
    NSString *dir = @"/var/mobile/Library/JiboQuick";
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions:@(0755)} error:NULL];
    }
    path = [dir stringByAppendingPathComponent:@"quick.log"];
    return path;
}

/* 日志写盘专用串行队列。
 * 1.3.26：每次日志都 fopen+seek+write+close 是在 SpringBoard 主线程做的同步 IO，
 * 锁屏/解锁那几秒系统正忙着刷盘，几十条日志叠起来就是肉眼可见的卡顿。
 * 改成异步串行写：顺序（FIFO）不变，主线程不再等磁盘。 */
static dispatch_queue_t JBSLogQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.jiboteng.quick.log", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(q, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    });
    return q;
}

static void JBSQuickLogWrite(NSString *line, BOOL allowRotate) {
    @autoreleasepool {
        NSData *payload = [line dataUsingEncoding:NSUTF8StringEncoding];
        /* 编不出 UTF-8（参数里混了坏字符）就整行丢掉：以前这里 writeData:nil
         * 直接抛异常被 @catch 吞掉，fd 也没关，写得越多漏得越多，最后
         * 连新日志都写不进去。 */
        if (!payload.length) return;
        @try {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:JBSQuickLogPath()];
            if (fh) {
                @try {
                    [fh seekToEndOfFile];
                    [fh writeData:payload];
                } @finally {
                    [fh closeFile];
                }
            } else {
                [payload writeToFile:JBSQuickLogPath() atomically:YES];
            }
            /* 超过 512KB 就截一半，防止长期使用撑爆 */
            if (allowRotate) {
                NSDictionary *attr = [NSFileManager.defaultManager
                                      attributesOfItemAtPath:JBSQuickLogPath() error:NULL];
                if ([attr[NSFileSize] unsignedLongLongValue] > 512 * 1024) {
                    NSData *all = [NSData dataWithContentsOfFile:JBSQuickLogPath()];
                    NSUInteger half = all.length / 2;
                    if (all && half > 0) {
                        NSData *tail = [all subdataWithRange:NSMakeRange(half, all.length - half)];
                        [tail writeToFile:JBSQuickLogPath() atomically:YES];
                    }
                }
            }
        } @catch (id e) { }
    }
}

void JBSQuickLog(NSString *format, ...) {
    if (!format) return;
    va_list ap;
    va_start(ap, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"%@ %@\n",
                      [NSDateFormatter localizedStringFromDate:NSDate.date
                                                     dateStyle:NSDateFormatterNoStyle
                                                     timeStyle:NSDateFormatterMediumStyle],
                      msg];
    /* 日志失败必须完全静默：日志本身不能让功能崩。
     * 轮转检查最多一分钟一次，留在写队列里算，避免每条日志都去 stat 文件。 */
    static unsigned long long lastCheck = 0;
    unsigned long long now = (unsigned long long)NSDate.date.timeIntervalSince1970;
    BOOL rotate = NO;
    if (now - lastCheck > 60) {
        lastCheck = now;
        rotate = YES;
    }
    dispatch_async(JBSLogQueue(), ^{
        JBSQuickLogWrite(line, rotate);
    });
}

void JBSQuickSeedDefaults(void) {
    /* 1.3.62 一次性迁移：这个开关以前形同虚设（扫一扫那三行绕开它常显），
     * 老用户域里被播种成 0，开关修好之后如果还停在 0，用户会以为"没修"。
     * 只迁一次，之后完全尊重用户自己的选择。 */
    if (!JBSQuickPrefBool(@"HintDefaultFixed", NO)) {
        /* 这里只写盘、不发 Darwin 通知：本函数在 dylib 载入时调，
         * 那个时间点 controller 的窗口还没建，广播会引一次不必要的重排。 */
        CFPreferencesSetAppValue(CFSTR("ShowHoldHint"),
                                 (__bridge CFPropertyListRef)@YES,
                                 (__bridge CFStringRef)kJBSQuickDomain);
        CFPreferencesSetAppValue(CFSTR("HintDefaultFixed"),
                                 (__bridge CFPropertyListRef)@YES,
                                 (__bridge CFStringRef)kJBSQuickDomain);
        JBSQuickLog(@"偏好：1.3.62 把「行尾长按提示」统一打开一次");
    }

    /* 只补缺失键，绝不覆盖用户已改过的值。
     * 这就是 0.8.9 那个坑：Root.plist 的 default 只是设置页显示用，
     * 偏好域里没有键时 CFPreferencesGetAppBooleanValue 返回 NO（不是 default）。 */
    struct { const char *key; id value; } seeds[] = {
        {"Enabled",            @YES},
        {"HandleLength",       @140},
        {"HandleHotWidth",     @24},
        {"HandleStyle",        @0},      /* 0=短柄竖条 1=悬浮球 */
        {"BallSize",           @44},
        {"HandleColorIndex",    @0},
        {"HandleEdgeRight",    @YES},
        {"SwipeToOpen",        @NO},
        {"HandleLocked",       @NO},
        {"RingRadius",         @86},
        {"RingItemDiameter",   @46},
        {"PanelPerPage",       @6},
        {"RevealThreshold",    @28},
        {"ActionVolume",       @YES},
        {"ActionBrightness",   @YES},
        {"ActionScan",         @YES},
        {"ActionPay",          @YES},
        {"ActionTransit",      @YES},
        {"ActionClipboard",    @YES},
        {"ActionScreenshot",   @YES},
        {"ActionLongShot",     @YES},
        {"ActionRegion",       @NO},
        {"ActionTorch",        @NO},
        {"ActionRecord",       @YES},
        {"ActionMute",         @YES},
        {"ActionSettings",     @NO},
        {"HideInApps",         @"com.apple.camera"},
        {"HideOnScreenshot",   @YES},
        {"ClipHistoryEnabled", @YES},
        {"ClipPublicRead", @NO},
        {"HapticEnabled", @YES},
        {"PanelCentered", @NO},
        {"PanelTheme", @0},
        {"RespringMode", @0},
        {"ShowHoldHint", @1},
        {"PrewarmCustom", @1},
        {"ActionRespring", @NO},
        {"ActionMyQR", @YES},   /* 面板里放「收款码」 */
        {"ActionCustom1", @NO},
        {"ActionCustom2", @NO},
        {"ActionCustom3", @NO},
        {"ActionCustom4", @NO},
        {"ActionCustom5", @NO},
        {"Custom1Title", @""},
        {"Custom2Title", @""},
        {"Custom3Title", @""},
        {"Custom4Title", @""},
        {"Custom5Title", @""},
        {"Custom1Target", @""},
        {"Custom2Target", @""},
        {"Custom3Target", @""},
        {"Custom4Target", @""},
        {"Custom5Target", @""},
        {"ClipMaxEntries",     @200},
    };
    NSInteger added = 0;
    for (size_t i = 0; i < sizeof(seeds) / sizeof(seeds[0]); i++) {
        NSString *key = [NSString stringWithUTF8String:seeds[i].key];
        CFPropertyListRef existing = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                               (__bridge CFStringRef)kJBSQuickDomain);
        if (existing) { CFRelease(existing); continue; }
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 (__bridge CFPropertyListRef)seeds[i].value,
                                 (__bridge CFStringRef)kJBSQuickDomain);
        added++;
    }
    if (added > 0) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)kJBSQuickDomain);
        JBSQuickLog(@"播种默认值 %ld 项", (long)added);
    }
}

/* 触感反馈。设置里可关（有人嫌费电）。 */
void JBSHapticImpact(int style) {
    if (!JBSQuickPrefBool(@"HapticEnabled", YES)) return;
    if (!NSThread.isMainThread) return;
    if (style < 0 || style > 2) style = 1;
    UIImpactFeedbackGenerator *fb =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:(UIImpactFeedbackStyle)style];
    [fb prepare];
    [fb impactOccurred];
}

void JBSHapticNotify(BOOL ok) {
    if (!JBSQuickPrefBool(@"HapticEnabled", YES)) return;
    if (!NSThread.isMainThread) return;
    UINotificationFeedbackGenerator *fb = [UINotificationFeedbackGenerator new];
    [fb prepare];
    [fb notificationOccurred:ok ? UINotificationFeedbackTypeSuccess
                                : UINotificationFeedbackTypeError];
}

/* 现在最前面那个 App 的 bundle id。SpringBoard 里拿它只有这条路：
 * UIApplication 的私有 _accessibilityFrontMostApplication。
 * 剪贴板记录来源、粘贴回前台都要用，所以放公共层。
 * 后台线程调会踩到 UIKit，统一在这里切主线程。 */
static NSString *JBSFrontBundleIdMain(void) {
    UIApplication *app = UIApplication.sharedApplication;
    SEL sel = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if (![app respondsToSelector:sel]) return nil;
    id front = nil;
    @try { front = ((id (*)(id, SEL))objc_msgSend)(app, sel); }
    @catch (id e) { return nil; }
    if (!front) return nil;
    id bid = nil;
    @try { bid = [front valueForKey:@"bundleIdentifier"]; } @catch (id e) { return nil; }
    return [bid isKindOfClass:NSString.class] ? bid : nil;
}

NSString *JBSFrontBundleId(void) {
    if (NSThread.isMainThread) return JBSFrontBundleIdMain();
    __block NSString *r = nil;
    dispatch_sync(dispatch_get_main_queue(), ^{ r = JBSFrontBundleIdMain(); });
    return r;
}

/* bundle id -> App 显示名。查不到就返回 nil，界面回落到 bundle id 尾巴。 */
NSString *JBSAppDisplayName(NSString *bundleId) {
    if (!bundleId.length) return nil;
    static NSMutableDictionary<NSString *, NSString *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    NSString *hit = cache[bundleId];
    if (hit.length) return hit;
    Class wsc = NSClassFromString(@"LSApplicationWorkspace");
    SEL def = NSSelectorFromString(@"defaultWorkspace");
    if (!wsc || ![wsc respondsToSelector:def]) return nil;
    id ws = nil;
    @try { ws = ((id (*)(id, SEL))objc_msgSend)(wsc, def); } @catch (id e) { return nil; }
    SEL one = NSSelectorFromString(@"applicationForBundleIdentifier:");
    if (!ws || ![ws respondsToSelector:one]) return nil;
    id proxy = nil;
    @try { proxy = ((id (*)(id, SEL, id))objc_msgSend)(ws, one, bundleId); } @catch (id e) { return nil; }
    NSString *name = nil;
    @try { name = [proxy valueForKey:@"localizedName"]; } @catch (id e) { name = nil; }
    if ([name isKindOfClass:NSString.class] && name.length) {
        cache[bundleId] = name;
        return name;
    }
    return nil;
}

#pragma mark - 版本与更新内容

/* 版本号唯一来源：control 的 Version、JBSEntry 载入日志、设置页标题、
 * 更新弹窗都从这里取，改版只改这一处（外加 control/Prefs 两处展示）。
 * Tests/test_deployment.py 会核对这里和 control 是否一致。 */
NSString *JBSPluginVersion(void) { return JBSChangelogVersion(); }

/* 每出一版，在最下面追加一条。顺序即时间顺序，弹窗按它挑"漏看的"。
 * 只写用户能感知的变化，不写内部重构。 */
static NSArray<NSDictionary *> *JBSReleaseTable(void) { return JBSChangelogTable(); }

NSArray<NSString *> *JBSReleaseNotesSince(NSString *fromVer) {
    NSArray<NSDictionary *> *t = JBSReleaseTable();
    NSUInteger start = t.count;
    if (fromVer.length) {
        for (NSUInteger i = 0; i < t.count; i++) {
            if ([(NSString *)t[i][@"v"] isEqualToString:fromVer]) { start = i + 1; break; }
        }
    }
    if (start >= t.count) {
        /* 没记录（首次安装）或者上次的版本已经老到不在表里：只回当前版。 */
        start = t.count > 0 ? t.count - 1 : 0;
    }
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSUInteger i = start; i < t.count; i++) {
        [out addObject:[NSString stringWithFormat:@"%@", (NSString *)t[i][@"v"]]];
        for (NSString *line in (NSArray *)t[i][@"n"]) {
            [out addObject:[@"· " stringByAppendingString:line]];
        }
        if (i + 1 < t.count) [out addObject:@""];
    }
    return out;
}

static void JBSUpdateAlert(NSString *title, NSString *text, void (^after)(void)) {
    @try {
        UIWindow *k = UIApplication.sharedApplication.keyWindow;
        UIViewController *vc = k.rootViewController;
        if (!vc) { if (after) after(); return; }
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                                  message:text
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"知道了"
                                              style:UIAlertActionStyleCancel
                                            handler:^(UIAlertAction *x) { if (after) after(); }]];
        [vc presentViewController:a animated:YES completion:nil];
    } @catch (NSException *e) {
        JBSQuickLog(@"更新弹窗：打不开 %@", e.name);
        if (after) after();
    }
}

void JBSShowUpdateNotesIfNeeded(void) {
    static BOOL shown = NO;      /* 一次进程内只弹一次，注销后重新计 */
    if (shown) return;
    NSString *cur = JBSPluginVersion();
    NSString *seen = JBSQuickPrefString(@"LastSeenVersion", @"");
    if (seen.length && [seen isEqualToString:cur]) return;   /* 这版看过 */
    NSArray<NSString *> *lines = JBSReleaseNotesSince(seen.length ? seen : nil);
    if (!lines.count) return;
    shown = YES;
    NSString *body = [lines componentsJoinedByString:@"\n"];
    /* 载入阶段还在建窗，弹窗要等桌面稳住；1.8 秒后仍在锁屏就等解锁再说。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        JBSQuickLog(@"更新弹窗：%@（上次 %@）", cur, seen.length ? seen : @"无记录");
        JBSUpdateAlert([@"季伯快捷 " stringByAppendingString:cur], body, ^{
            JBSQuickSetPref(@"LastSeenVersion", cur);
            JBSQuickLog(@"更新弹窗：已记下 LastSeenVersion=%@", cur);
        });
    });
}

void JBSShowUpdateNotesNow(void) {
    NSString *cur = JBSPluginVersion();
    NSArray<NSString *> *lines = JBSReleaseNotesSince(nil);
    JBSUpdateAlert([@"季伯快捷 " stringByAppendingString:cur],
                   [lines componentsJoinedByString:@"\n"], nil);
}

#pragma mark - 面板顺序与分页

/* 默认顺序：滑条在最上面（手指刚呼出就够得到），扫码付款紧跟，系统类垫底。
 * 这份表是"面板里所有可能的行"，设置页的拖放列表也用它。 */
static NSArray<NSString *> *JBSDefaultPanelIdentOrder(void) {
    return @[@"volume", @"brightness", @"scan", @"pay", @"myqr", @"transit",
             @"clipboard", @"screenshot", @"longshot", @"torch", @"record", @"mute",
             @"respring", @"custom1", @"custom2", @"custom3", @"custom4", @"custom5"];
}

NSArray<NSString *> *JBSPanelAllIdents(void) {
    return JBSDefaultPanelIdentOrder();
}

NSString *JBSPanelTitleForIdent(NSString *ident) {
    static NSDictionary<NSString *, NSString *> *m = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{@"volume": @"音量",
              @"brightness": @"亮度",
              @"scan": @"扫一扫",
              @"pay": @"付款码",
              @"myqr": @"收款码",
              @"transit": @"乘车码",
              @"clipboard": @"剪贴板",
              @"screenshot": @"截屏",
              @"longshot": @"长截图",
              @"torch": @"手电",
              @"record": @"录屏",
              @"mute": @"静音",
              @"respring": @"注销",
              @"custom1": @"自定义 1",
              @"custom2": @"自定义 2",
              @"custom3": @"自定义 3",
              @"custom4": @"自定义 4",
              @"custom5": @"自定义 5"};
    });
    NSString *t = m[ident];
    return t.length ? t : ident;
}

/* 把当前实际存在的 ident 按偏好顺序排；偏好里没写的追加在后面（保持原顺序）。
 * 偏好里写了但这次没出现的（被开关关掉了）自然消失。 */
NSArray<NSString *> *JBSPanelOrderedIdents(NSArray<NSString *> *idents) {
    if (idents.count <= 1) return idents ?: @[];
    NSString *raw = JBSQuickPrefString(@"ActionOrder", nil);
    NSMutableArray<NSString *> *result = [NSMutableArray arrayWithCapacity:idents.count];
    NSMutableArray<NSString *> *rest = [NSMutableArray arrayWithArray:idents];
    if (raw.length) {
        for (NSString *piece in [raw componentsSeparatedByString:@","]) {
            NSString *k = [piece stringByTrimmingCharactersInSet:
                           NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!k.length) continue;
            if ([rest containsObject:k]) {
                [result addObject:k];
                [rest removeObject:k];
            }
        }
    }
    [result addObjectsFromArray:rest];
    return result;
}


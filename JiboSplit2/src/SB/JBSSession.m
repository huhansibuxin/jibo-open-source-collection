#import "JBSSession.h"
#import <objc/runtime.h>
#import <objc/message.h>

@interface JBSSession ()
@property (nonatomic, readwrite, copy) NSString *activeBundleID;
@property (nonatomic, readwrite, assign) BOOL active;
@property (nonatomic, assign) JBSRect activeRect;
@property (nonatomic, assign) JBSMode activeMode;
- (void)restoreFromDisk;
- (CGRect)screenBounds;
- (JBSRect)safeBounds;
- (JBSRect)rectForMode:(JBSMode)mode;
- (BOOL)openApplication:(NSString *)bundleID;
@end

@implementation JBSSession

+ (instancetype)shared {
    static JBSSession *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [JBSSession new];
        [s restoreFromDisk];
    });
    return s;
}

- (void)restoreFromDisk {
    NSString *bid = JBSPrefString(kJBSSessionBundleID, nil);
    BOOL alive = JBSPrefBool(kJBSSessionAlive, NO);
    if (bid.length && alive) {
        JBSMode m = JBSModeFull;
        JBSRect r = {0, 0, 0, 0};
        if (JBSSessionLookup(bid, &m, &r)) {
            self.activeBundleID = bid;
            self.activeMode = m;
            self.activeRect = r;
            self.active = YES;
            JBSLOG(@"恢复上次会话 %@", bid);
        }
    }
}

- (CGRect)screenBounds {
    CGRect b = [UIScreen mainScreen].bounds;
    if (b.size.width > b.size.height && b.size.height > 0) {
        b = CGRectMake(0, 0, b.size.height, b.size.width);
    }
    return b;
}

- (JBSRect)safeBounds {
    CGRect b = [self screenBounds];
    /* 保守留白：顶部状态栏 + 底部手势区 */
    CGFloat top = 59.0, bottom = 34.0;
    if (b.size.height < 700) { top = 24.0; bottom = 0.0; }
    JBSRect s = { b.origin.x, b.origin.y + top, b.size.width, b.size.height - top - bottom };
    return s;
}

- (JBSRect)rectForMode:(JBSMode)mode {
    JBSRect s = [self safeBounds];

    if (mode == JBSModeFull) {
        JBSRect out = { s.x, s.y, s.w, s.h };
        return out;
    }
    if (mode == JBSModeSplit) {
        double frac = JBSPrefDouble(kJBSSplitFraction, 0.45);
        /* 分屏：App 占下半部，上半部留给桌面 */
        JBSSplitResult sp;
        if (!jbs_split(s, frac, 0.0, 120, 200, &sp)) {
            JBSRect out = { s.x, s.y + s.h * 0.45, s.w, s.h * 0.55 };
            return out;
        }
        JBSRect out = { sp.bottom.x, sp.bottom.y, sp.bottom.w, sp.bottom.h };
        return out;
    }
    /* 悬浮小窗 */
    double scale = JBSPrefDouble(kJBSFloatScale, 0.62);
    double ax = JBSPrefDouble(kJBSFloatAnchorX, 0.5);
    double ay = JBSPrefDouble(kJBSFloatAnchorY, 0.38);
    JBSRect out = {0, 0, 0, 0};
    jbs_float_rect(s, scale, ax, ay, 160, &out);
    return out;
}

- (BOOL)launchBundle:(NSString *)bundleID mode:(JBSMode)mode {
    if (bundleID.length == 0) {
        JBSLOG(@"launch 失败：bundleID 为空");
        return NO;
    }
    if (self.active) [self teardownWithReason:@"切换应用"];

    JBSRect r = [self rectForMode:mode];

    self.activeBundleID = bundleID;
    self.activeMode = mode;
    self.activeRect = r;

    JBSPrefSet(kJBSSessionBundleID, (__bridge CFPropertyListRef)bundleID);
    int m = (int)mode;
    CFNumberRef mn = CFNumberCreate(NULL, kCFNumberIntType, &m);
    JBSPrefSet(kJBSSessionMode, mn);
    CFRelease(mn);
    JBSPrefSet(kJBSSessionAlive, kCFBooleanTrue);

    /* notify 通道：App 沙箱读不到本域偏好，走 state */
    JBSSessionPublish(bundleID, mode, r);

    BOOL ok = [self openApplication:bundleID];
    JBSLOG(@"launch %@ mode=%d rect=%.0f,%.0f %.0fx%.0f ok=%d",
           bundleID, (int)mode, r.x, r.y, r.w, r.h, ok);

    if (ok) {
        self.active = YES;
        /* 延迟复核：App 首帧后再推一次，防止启动期被系统覆盖 */
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.active) return;
            if (![strongSelf.activeBundleID isEqualToString:bundleID]) return;
            JBSSessionPublish(bundleID, mode, r);
            JBSLOG(@"会话二次推送完成");
        });
    } else {
        [self teardownWithReason:@"启动失败"];
    }
    return ok;
}

- (BOOL)openApplication:(NSString *)bundleID {
    /* 首选 LSApplicationWorkspace */
    Class LSW = NSClassFromString(@"LSApplicationWorkspace");
    if (LSW) {
        id ws = ((id (*)(id, SEL))objc_msgSend)((id)LSW, sel_registerName("defaultWorkspace"));
        if ([ws respondsToSelector:sel_registerName("openApplicationWithBundleID:")]) {
            BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(ws,
                      sel_registerName("openApplicationWithBundleID:"), bundleID);
            if (ok) return YES;
            JBSLOG(@"LSWorkspace open 返回 NO，尝试 SBUIController");
        }
    }
    /* 退路：SBUIController */
    Class SBAppC = NSClassFromString(@"SBApplicationController");
    Class SBUIC  = NSClassFromString(@"SBUIController");
    if (SBAppC && SBUIC) {
        id c = ((id (*)(id, SEL))objc_msgSend)((id)SBAppC, sel_registerName("sharedInstanceIfExists"));
        id app = c ? ((id (*)(id, SEL, id))objc_msgSend)(c,
                       sel_registerName("applicationWithBundleIdentifier:"), bundleID) : nil;
        id uiCtrl = ((id (*)(id, SEL))objc_msgSend)((id)SBUIC, sel_registerName("sharedInstanceIfExists"));
        SEL launchSel = sel_registerName("launchApplication:");
        if (app && uiCtrl && [uiCtrl respondsToSelector:launchSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(uiCtrl, launchSel, app);
            return YES;
        }
    }
    return NO;
}

- (void)teardownWithReason:(NSString *)reason {
    NSString *bid = self.activeBundleID;
    JBSLOG(@"teardown: %@ (%@)", bid ?: @"-", reason ?: @"-");

    JBSPrefSet(kJBSSessionAlive, kCFBooleanFalse);
    JBSPrefSet(kJBSSessionBundleID, CFSTR(""));
    JBSSessionClear();

    self.active = NO;
    self.activeBundleID = nil;
}

- (void)reapplyCurrentFrame {
    if (!self.active) return;
    JBSRect r = [self rectForMode:self.activeMode];
    self.activeRect = r;
    JBSSessionPublish(self.activeBundleID, self.activeMode, r);
}

@end
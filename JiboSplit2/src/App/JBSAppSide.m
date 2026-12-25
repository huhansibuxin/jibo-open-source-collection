#import "JBSAppSide.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <math.h>

static JBSRect gTarget;
static BOOL    gHasTarget = NO;
static BOOL    gApplying  = NO;
static BOOL    gHooked    = NO;

static void (*orig_setFrame)(id, SEL, CGRect) = NULL;

static CGRect JBSScreenBounds(void) {
    CGRect b = [UIScreen mainScreen].bounds;
    if (b.size.width <= 0 || b.size.height <= 0) b = CGRectMake(0, 0, 390, 844);
    return b;
}

static BOOL JBSIsMainWindowCandidate(CGRect proposed) {
    CGRect screen = JBSScreenBounds();
    if (proposed.size.width >= screen.size.width - 1.0 &&
        proposed.size.height >= screen.size.height - 1.0) return YES;
    if (CGRectEqualToRect(proposed, screen)) return YES;
    return NO;
}

static void JBSPinWindowFrame(id self, SEL _cmd, CGRect proposed) {
    CGRect target = CGRectMake(gTarget.x, gTarget.y, gTarget.w, gTarget.h);

    BOOL force = gApplying;
    if (force || (gHasTarget && JBSIsMainWindowCandidate(proposed))) {
        if (!CGRectEqualToRect(proposed, target)) {
            BOOL prev = gApplying;
            gApplying = YES;
            orig_setFrame(self, @selector(setFrame:), target);
            gApplying = prev;
            JBSLOG(@"pin frame -> %.0f,%.0f %.0fx%.0f",
                   target.origin.x, target.origin.y, target.size.width, target.size.height);
            return;
        }
    }
    orig_setFrame(self, @selector(setFrame:), proposed);
}

static void JBSSwizzleSetFrame(void) {
    if (gHooked) return;
    Method m = class_getInstanceMethod([UIWindow class], @selector(setFrame:));
    if (!m) { JBSLOG(@"UIWindow setFrame: 未找到"); return; }
    orig_setFrame = (void (*)(id, SEL, CGRect))method_getImplementation(m);
    method_setImplementation(m, (IMP)JBSPinWindowFrame);
    gHooked = YES;
    JBSLOG(@"UIWindow setFrame: 已接管");
}

static void JBSForceFrame(UIWindow *w, CGRect f) {
    BOOL prev = gApplying;
    gApplying = YES;
    orig_setFrame(w, @selector(setFrame:), f);
    gApplying = prev;
}

static void JBSApplyToWindows(void) {
    if (!gHasTarget || !gHooked) return;
    CGRect screen = JBSScreenBounds();
    CGRect target = CGRectMake(gTarget.x, gTarget.y, gTarget.w, gTarget.h);
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.bounds.size.width < screen.size.width - 1.0) continue;
            if (CGRectEqualToRect(w.frame, target)) continue;
            JBSForceFrame(w, target);
            JBSLOG(@"已塑形窗口 %@", NSStringFromClass([w class]));
        }
    }
}

static void JBSRestoreAllWindows(void) {
    if (!gHasTarget || !gHooked) { gHasTarget = NO; return; }
    gHasTarget = NO;
    CGRect screen = JBSScreenBounds();
    CGRect full = CGRectMake(0, 0, screen.size.width, screen.size.height);
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (CGRectEqualToRect(w.frame, full)) continue;
            JBSForceFrame(w, full);
        }
    }
    JBSLOG(@"会话结束，窗口恢复全屏");
}

static void JBSRefreshSession(void) {
    JBSMode mode = JBSModeFull;
    JBSRect r = {0, 0, 0, 0};
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    if (JBSSessionLookup(bid, &mode, &r)) {
        gTarget = r;
        gHasTarget = YES;
        JBSLOG(@"刷新会话 mode=%d rect=%.0f,%.0f %.0fx%.0f",
               (int)mode, r.x, r.y, r.w, r.h);
    } else {
        if (gHasTarget) JBSRestoreAllWindows();
        gHasTarget = NO;
    }
}

void JBSStartAppSide(void) {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    JBSMode mode = JBSModeFull;
    JBSRect r = {0, 0, 0, 0};
    if (!JBSSessionLookup(bid, &mode, &r)) {
        JBSLOG(@"App 侧：bid=%@ 无会话，不接管", bid);
        return;
    }

    gTarget = r;
    gHasTarget = YES;
    JBSLOG(@"App 侧接管 bid=%@ mode=%d rect=%.0f,%.0f %.0fx%.0f",
           bid, (int)mode, r.x, r.y, r.w, r.h);

    /* 必须在 UIApplication 建窗前接管，首帧才不闪全屏 */
    JBSSwizzleSetFrame();

    dispatch_async(dispatch_get_main_queue(), ^{
        JBSApplyToWindows();
    });

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        JBSRefreshSession();
        JBSApplyToWindows();
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillEnterForegroundNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        JBSRefreshSession();
        JBSApplyToWindows();
    }];

    static int token = 0;
    notify_register_dispatch(JBS_N_STOP, &token, dispatch_get_main_queue(), ^(int t) {
        JBSRestoreAllWindows();
    });
}
// 拦截「您的访问被拒绝 / 操作过于频繁，请稍后再试」风控弹窗
// 实测该弹窗不是 UIAlertController，而是自定义卡片（DTFCustomAlertView 一类）直接贴到窗口上，
// 因此改为三层：① 文案写入瞬间就动手（hook setText: / setAttributedText:）② 拦截自定义弹窗 show
// ③ presentViewController 兜底 + 定时扫窗口兜底
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "JBPrefs.h"

static BOOL JBRiskOn(void) { return [JBPrefs boolKey:"JBBlockRiskAlert" default:YES]; }

static NSString *JBStrOf(id o) {
    if (!o) return nil;
    if ([o isKindOfClass:[NSString class]]) return (NSString *)o;
    if ([o isKindOfClass:[NSAttributedString class]]) return ((NSAttributedString *)o).string;
    return nil;
}

static BOOL JBStrHit(NSString *s) {
    if (s.length == 0 || s.length > 300) return NO;
    if ([s containsString:@"访问被拒绝"]) return YES;
    if ([s containsString:@"操作过于频繁"]) return YES;
    if ([s containsString:@"访问异常"]) return YES;
    if ([s containsString:@"请稍后再试"]) return YES;
    if ([s containsString:@"请求过于频繁"]) return YES;
    return NO;
}

static BOOL JBViewHit(UIView *v, int depth) {
    if (!v || depth > 24) return NO;
    NSString *cn = NSStringFromClass([v class]);
    if ([cn containsString:@"Label"] || [cn containsString:@"Text"]) {
        if (JBStrHit(JBStrOf([v valueForKey:@"text"]))) return YES;
        if (JBStrHit(JBStrOf([v valueForKey:@"attributedText"]))) return YES;
    }
    if ([v isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)v;
        if (JBStrHit([b titleForState:b.state])) return YES;
        if (JBStrHit([b titleForState:UIControlStateNormal])) return YES;
        if (JBStrHit(JBStrOf(b.currentAttributedTitle))) return YES;
    }
    for (UIView *s in v.subviews) if (JBViewHit(s, depth + 1)) return YES;
    return NO;
}

static void JBKillCardForView(UIView *v) {
    UIView *card = v;
    UIView *best = nil;
    for (int i = 0; i < 8 && card; i++) {
        CGSize s = card.bounds.size;
        if (s.width >= 240.0 && s.height >= 100.0) { best = card; break; }
        card = card.superview;
    }
    if (!best) best = v.window ?: v;
    NSLog(@"[红果增强] 已清除风控弹窗（容器 %@）", NSStringFromClass([best class]));
    [UIView animateWithDuration:0.01 animations:^{ best.alpha = 0.0; } completion:^(BOOL f) {
        [best removeFromSuperview];
    }];
}

static NSArray *JBAllWindows(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) [a addObject:w];
    }
    return a;
}

static void JBScanOnce(void) {
    if (!JBRiskOn()) return;
    for (UIWindow *w in JBAllWindows()) {
        if (w.hidden || w.alpha < 0.01) continue;
        NSMutableArray *stack = [NSMutableArray arrayWithObject:w];
        int guard = 0;
        while (stack.count && guard++ < 8000) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            NSString *cn = NSStringFromClass([v class]);
            if (([cn containsString:@"Label"] || [cn containsString:@"Text"]) &&
                (JBStrHit(JBStrOf([v valueForKey:@"text"])) || JBStrHit(JBStrOf([v valueForKey:@"attributedText"])))) {
                JBKillCardForView(v);
                NSLog(@"[红果增强] 扫窗口命中风控文案（%@）", cn);
                return;
            }
            for (UIView *s in v.subviews) [stack addObject:s];
        }
    }
}

// 文案一写入就判断：命中则下一轮 runloop 直接把卡片收掉
static void JBCheckTextAsync(id obj, NSString *s) {
    if (!JBRiskOn() || !JBStrHit(s)) return;
    if (![obj isKindOfClass:[UIView class]]) return;
    UIView *v = (UIView *)obj;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *cur = v;
        if (!cur.window) return;
        JBKillCardForView(cur);
        NSLog(@"[红果增强] 拦下风控弹窗（写入即拦 %@）", NSStringFromClass([cur class]));
    });
}

%hook UILabel
- (void)setText:(NSString *)text {
    %orig;
    JBCheckTextAsync(self, text);
}
- (void)setAttributedText:(NSAttributedString *)text {
    %orig;
    JBCheckTextAsync(self, JBStrOf(text));
}
%end

@interface DTFCustomAlertView : UIView
- (instancetype)initWithTitle:(NSString *)title message:(NSString *)message;
- (void)show;
@end

%hook DTFCustomAlertView

- (instancetype)initWithTitle:(NSString *)title message:(NSString *)message {
    id r = %orig;
    if (r && JBRiskOn() && (JBStrHit(title) || JBStrHit(message))) {
        objc_setAssociatedObject(r, "JBRiskBlocked", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSLog(@"[红果增强] DTFCustomAlertView 文案命中，标记拦截：%@", title);
    }
    return r;
}

- (void)show {
    if (JBRiskOn()) {
        NSString *t = JBStrOf([self valueForKey:@"titleText"]);
        NSString *m = JBStrOf([self valueForKey:@"messageText"]);
        BOOL marked = [objc_getAssociatedObject(self, "JBRiskBlocked") boolValue];
        if (marked || JBStrHit(t) || JBStrHit(m)) {
            NSLog(@"[红果增强] 拦下风控弹窗（DTFCustomAlertView.show 不发）");
            return;
        }
    }
    %orig;
}

%end

%hook UIViewController

- (void)presentViewController:(UIViewController *)vc animated:(BOOL)animated completion:(void (^)(void))completion {
    if (JBRiskOn() && vc) {
        @try {
            if ([vc isKindOfClass:[UIAlertController class]]) {
                UIAlertController *ac = (UIAlertController *)vc;
                if (JBStrHit(ac.title) || JBStrHit(ac.message)) {
                    NSLog(@"[红果增强] 拦下风控弹窗（UIAlertController）");
                    if (completion) completion();
                    return;
                }
            }
            NSString *t = JBStrOf([vc valueForKey:@"title"]);
            NSString *m = JBStrOf([vc valueForKey:@"message"]);
            if (JBStrHit(t) || JBStrHit(m)) {
                NSLog(@"[红果增强] 拦下风控弹窗（%@ 属性命中）", NSStringFromClass([vc class]));
                if (completion) completion();
                return;
            }
            UIView *vv = [vc view];                 // 强制 loadView，再扫树
            if (vv && JBViewHit(vv, 0)) {
                NSLog(@"[红果增强] 拦下风控弹窗（%@ 视图命中）", NSStringFromClass([vc class]));
                if (completion) completion();
                return;
            }
        } @catch (NSException *e) { (void)e; }
    }
    %orig(vc, animated, completion);
}

%end

%ctor {
    NSLog(@"[红果增强] 风控拦截模块加载 开关=%d DTFCustomAlertView=%d",
          (int)JBRiskOn(), objc_getClass("DTFCustomAlertView") != NULL);
    static dispatch_source_t t;
    t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                              (uint64_t)(0.5 * NSEC_PER_SEC), (uint64_t)(0.2 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(t, ^{ JBScanOnce(); });
    dispatch_resume(t);
}

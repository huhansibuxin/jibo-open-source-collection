// JBTTrailTweak.m — 季伯轨迹 触摸轨迹运行时（注入 SpringBoard）
// 目标 iOS 15.0–17.3.1；rootless / roothide 双引擎。
//
// 思路：hook UIApplication -sendEvent:，在一个不拦截触摸的透明覆盖层上，
// 为每根手指绘制圆点 + 轨迹连线；抬起后放大淡出。颜色 / 尺寸 / 圆角 /
// 动画时长 / 抬起倍数全部走偏好域，设置页改完发 Darwin 通知即时生效。
//
// 实现约束（此前实测结论，直接规避）：
//   * 主 dylib 只编 arm64（roothide 下 ellekit/TweakInject 接受 arm64）。
//   * 不用 ObjC block：动画走 CAAnimation，延迟移除走 dispatch_after_f。
//   * selector 一律 sel_registerName；CFString 由 C 字符串创建后释放。
//   * 圆角半径统一 clamp 到短边一半，避免 _CGHandleAssert → SIGABRT。

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdlib.h>
#include <stdio.h>
#include <stdarg.h>
#import "JBTShared.h"

// 临时文件诊断：绕开窗口显示，记录 constructor / hook / 事件是否跑到。
static void jbt_diag(const char *fmt, ...) {
    FILE *f = fopen("/var/mobile/Library/Preferences/local.jibo.trail.diag.txt", "a");
    if (!f) return;
    va_list ap; va_start(ap, fmt);
    vfprintf(f, fmt, ap); va_end(ap);
    fputc('\n', f);
    fclose(f);
}

// ---------------------------------------------------------------- 配置快照
static JBTConfig g_cfg;

static void jbt_reload(void) {
    g_cfg = JBTReadConfig();
}

static void jbt_reload_fn(void *ctx) {
    (void)ctx;
    jbt_reload();
}

// ---------------------------------------------------------------- 单根手指的轨迹项
@interface JBTTraceItem : NSObject
@property (nonatomic, strong) UIView *dot;
@property (nonatomic, strong) CAShapeLayer *trail;
@property (nonatomic, strong) NSMutableArray<NSValue *> *points;
@property (nonatomic, assign) BOOL lifting;
@end

@implementation JBTTraceItem
@end

// ---------------------------------------------------------------- 内容视图
@interface JBTTraceView : UIView
@property (nonatomic, strong) NSMutableDictionary<NSString *, JBTTraceItem *> *items;
- (void)handleTouch:(UITouch *)touch config:(JBTConfig)cfg;
@end

static void jbt_free_item(void *ctx) {
    JBTTraceItem *item = (__bridge_transfer JBTTraceItem *)ctx;
    [item.dot removeFromSuperview];
    [item.trail removeFromSuperlayer];
}

@implementation JBTTraceView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.items = [NSMutableDictionary dictionary];
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)refreshTrail:(JBTTraceItem *)item {
    if (item.points.count == 0) {
        item.trail.path = NULL;
        return;
    }
    UIBezierPath *path = [UIBezierPath bezierPath];
    for (NSUInteger i = 0; i < item.points.count; i++) {
        CGPoint pt = item.points[i].CGPointValue;
        if (i == 0) [path moveToPoint:pt];
        else [path addLineToPoint:pt];
    }
    item.trail.path = path.CGPath;
}

- (void)liftItem:(JBTTraceItem *)item config:(JBTConfig)cfg {
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(item.dot.layer.opacity);
    fade.toValue = @0;
    fade.duration = cfg.animDuration;

    CABasicAnimation *scale = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = @1;
    scale.toValue = @(cfg.liftScale);
    scale.duration = cfg.animDuration;

    [item.dot.layer addAnimation:fade forKey:@"jbt.fade"];
    [item.dot.layer addAnimation:scale forKey:@"jbt.scale"];

    CABasicAnimation *trailFade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    trailFade.fromValue = @(item.trail.opacity);
    trailFade.toValue = @0;
    trailFade.duration = cfg.animDuration;
    [item.trail addAnimation:trailFade forKey:@"jbt.trailFade"];

    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW,
                     (int64_t)(cfg.animDuration * NSEC_PER_SEC)),
                     dispatch_get_main_queue(),
                     (__bridge_retained void *)item, jbt_free_item);
}

- (void)handleTouch:(UITouch *)touch config:(JBTConfig)cfg {
    NSString *key = [NSString stringWithFormat:@"%p", (void *)touch];
    JBTTraceItem *item = self.items[key];
    CGPoint p = [touch locationInView:self];

    switch (touch.phase) {
        case UITouchPhaseBegan: {
            if (!cfg.enabled) return;

            item = [[JBTTraceItem alloc] init];
            item.points = [NSMutableArray array];

            UIColor *fill = JBTColorFromHex(cfg.fillHex, UIColor.systemPinkColor);
            UIColor *stroke = JBTColorFromHex(cfg.strokeHex, UIColor.systemRedColor);
            double size = cfg.fillSize;
            if (!isfinite(size) || size < 8.0) size = 40.0;
            double radius = cfg.cornerRadius;
            if (!isfinite(radius) || radius < 0) radius = 0;
            radius = MIN(radius, size / 2.0);

            UIView *dot = [[UIView alloc] init];
            dot.bounds = CGRectMake(0, 0, size, size);
            dot.center = p;
            dot.layer.backgroundColor = fill.CGColor;
            dot.layer.opacity = cfg.opacity;
            dot.layer.cornerRadius = radius;
            dot.layer.borderColor = stroke.CGColor;
            dot.layer.borderWidth = cfg.strokeWidth;
            item.dot = dot;

            CAShapeLayer *trail = [CAShapeLayer layer];
            trail.strokeColor = stroke.CGColor;
            trail.lineWidth = cfg.strokeWidth;
            trail.lineCap = kCALineCapRound;
            trail.lineJoin = kCALineJoinRound;
            trail.opacity = cfg.opacity;
            trail.fillColor = NULL;
            item.trail = trail;

            [self addSubview:dot];
            [self.layer insertSublayer:trail below:dot.layer];
            [item.points addObject:[NSValue valueWithCGPoint:p]];
            [self refreshTrail:item];
            self.items[key] = item;
            break;
        }
        case UITouchPhaseMoved: {
            if (!item) break;
            [item.points addObject:[NSValue valueWithCGPoint:p]];
            item.dot.center = p;
            [self refreshTrail:item];
            break;
        }
        case UITouchPhaseEnded:
        case UITouchPhaseCancelled: {
            if (!item || item.lifting) break;
            item.lifting = YES;
            [self liftItem:item config:cfg];
            [self.items removeObjectForKey:key];
            break;
        }
        default:
            break;
    }
}

@end

// ---------------------------------------------------------------- 诊断探针（临时）
static UILabel *g_probe;
static NSUInteger g_probeEvents;

static void jbt_probe_refresh(void) {
    if (!g_probe) return;
    const char *state = g_cfg.enabled ? "偏好:开" : "偏好:关";
    g_probe.text = [NSString stringWithFormat:@"季伯轨迹 · %s · 事件:%lu",
                    state, (unsigned long)g_probeEvents];
}

static void jbt_probe_hide(void *ctx) {
    (void)ctx;
    [g_probe removeFromSuperview];
    g_probe = nil;
}

static void jbt_probe_show(void) {
    UIWindow *host = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w && !w.hidden && w.bounds.size.width > 0) { host = w; break; }
    }
    if (!host) return;
    if (!g_probe) {
        g_probe = [[UILabel alloc] initWithFrame:CGRectMake(0, 80, host.bounds.size.width, 40)];
        g_probe.backgroundColor = [UIColor colorWithRed:0.13 green:0.42 blue:0.86 alpha:0.95];
        g_probe.textColor = UIColor.whiteColor;
        g_probe.textAlignment = NSTextAlignmentCenter;
        g_probe.font = [UIFont boldSystemFontOfSize:13];
    }
    [host addSubview:g_probe];
    jbt_probe_refresh();
    dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                     dispatch_get_main_queue(), NULL, jbt_probe_hide);
}

// ---------------------------------------------------------------- 窗口与事件 hook
static JBTTraceView *g_trace;
typedef void (*JBT_sender_t)(id, SEL, UIEvent *);
static JBT_sender_t g_o_sendEvent;

static void jbt_ensure_window(void) {
    if (g_trace && g_trace.superview) return;

    // 优先复用现有可见窗口；没有再从前台活跃场景绑定新建。
    UIWindow *host = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (!w || w.hidden) continue;
        if (w.bounds.size.width > 0 && w.bounds.size.height > 0) { host = w; break; }
    }
    if (!host) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:UIWindowScene.class] &&
                scene.activationState == UISceneActivationStateForegroundActive) {
                host = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
                host.hidden = NO;
                break;
            }
        }
    }
    if (!host) return;

    g_trace = [[JBTTraceView alloc] initWithFrame:host.bounds];
    [host addSubview:g_trace];
}

static void jbt_send_event(id self, SEL _cmd, UIEvent *event) {
    (void)_cmd;
    if (g_o_sendEvent) g_o_sendEvent(self, _cmd, event);
    g_probeEvents++;
    if (g_probeEvents % 10 == 1) {
        jbt_diag("hit=%lu enabled=%d",
                 (unsigned long)g_probeEvents, g_cfg.enabled);
    }
    jbt_probe_refresh();
    if (!g_cfg.enabled) return;
    if (!event) return;
    jbt_ensure_window();
    if (!g_trace) return;
    NSSet *touches = event.allTouches;
    for (UITouch *t in touches) {
        [g_trace handleTouch:t config:g_cfg];
    }
}

static void jbt_on_change(CFNotificationCenterRef center, void *observer,
                         CFStringRef name, const void *object,
                         CFDictionaryRef info) {
    (void)center; (void)observer; (void)name; (void)object; (void)info;
    dispatch_async_f(dispatch_get_main_queue(), NULL, jbt_reload_fn);
}

// 主线程异步安装：constructor 早期 UIApplication/SB 可能尚未就绪（参照成熟模板范式），
// 不在构造函数内同步做 swizzle，统一延迟到主线程再挂。
static void jbt_install_main(void *ctx) {
    (void)ctx;
    @autoreleasepool {
        @try {
            jbt_reload();
            jbt_diag("install_main: enabled=%d", g_cfg.enabled);

            CFStringRef note = CFStringCreateWithCString(kCFAllocatorDefault, JBT_CHANGED,
                                                         kCFStringEncodingUTF8);
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            NULL, jbt_on_change, note, NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
            CFRelease(note);

            Class app = objc_getClass("UIApplication");
            if (!app) { jbt_diag("install_main: UIApplication class nil"); return; }
            SEL sel = sel_registerName("sendEvent:");
            Method m = class_getInstanceMethod(app, sel);
            if (!m) { jbt_diag("install_main: sendEvent: method nil"); return; }
            g_o_sendEvent = (JBT_sender_t)method_getImplementation(m);
            method_setImplementation(m, (IMP)jbt_send_event);
            jbt_diag("install_main: hook installed");

            dispatch_async_f(dispatch_get_main_queue(), NULL,
                             (void (*)(void *))jbt_probe_show);
        } @catch (NSException *e) {
            jbt_diag("install_main exception: %s", e.reason.UTF8String ?: "?");
        }
    }
}

__attribute__((constructor))
static void jbt_load(void) {
    @autoreleasepool {
        jbt_diag("ctor enter");
        if (!objc_getClass("UIApplication")) {
            jbt_diag("ctor: UIApplication not ready, defer");
        }
        dispatch_async_f(dispatch_get_main_queue(), NULL, jbt_install_main);
    }
}

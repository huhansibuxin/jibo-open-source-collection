// JVTapWatcher.m — 三指轻点 / 四指长按 观察器
//
// 为什么用 sendEvent: 旁听而不是 UIGestureRecognizer：
//   1. 频谱隐藏时我们的窗口是穿透的，挂在上面的识别器收不到事件
//   2. 识别器会进 UI 手势栈，可能和抖音自己的手势竞争（抖音手势极多）
//   3. sendEvent: 是纯观察 —— 不改 responder chain、不改 touchesBegan、不抢事件
//
// 作者：季伯腾

#import "JVTapWatcher.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "JVOverlayWindow.h"

@interface JVTapWatcher ()
- (void)startLongPressTimer;
- (void)cancelLongPressTimer;
- (void)inspectEvent:(UIEvent *)event;
@end

/* 原方法指针，供 hook 调用 */
static void (*gJVOrigSendEvent)(id, SEL, UIEvent *);

/* 前置声明：-start 里要用 */
static void jv_sendEvent(id self_, SEL _cmd, UIEvent *event);

@implementation JVTapWatcher {
    BOOL _hooked;
    NSUInteger _maxTouches;
    CFTimeInterval _batchStart;
    BOOL _consumed;
    BOOL _inBatch;
    NSTimer *_longPressTimer;
}

+ (instancetype)shared {
    static JVTapWatcher *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JVTapWatcher new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _maxTouches = 0;
        _consumed = NO;
        _inBatch = NO;
    }
    return self;
}

- (void)start {
    if (_hooked) return;
    Class winCls = NSClassFromString(@"UIWindow");
    Method m = winCls ? class_getInstanceMethod(winCls, @selector(sendEvent:)) : NULL;
    if (!m) {
        NSLog(@"[Jiyin] 找不到 UIWindow sendEvent:，三指手势不可用");
        return;
    }
    gJVOrigSendEvent = (void (*)(id, SEL, UIEvent *))method_getImplementation(m);
    method_setImplementation(m, (IMP)jv_sendEvent);
    _hooked = YES;
    NSLog(@"[Jiyin] 三指观察器已挂载");
}

#pragma mark - 事件分析

- (void)inspectEvent:(UIEvent *)event {
    NSSet<UITouch *> *all = [event allTouches];
    if (!all || all.count == 0) return;

    NSUInteger active = 0, finished = 0;
    for (UITouch *t in all) {
        switch (t.phase) {
            case UITouchPhaseBegan:
            case UITouchPhaseMoved:
            case UITouchPhaseStationary:
                active++;
                break;
            case UITouchPhaseEnded:
            case UITouchPhaseCancelled:
                finished++;
                break;
            default:
                /* iOS 17 新增 UITouchPhaseRegionEntered/Moved/Exited，
                   以及往后可能再加的枚举 —— 一律按「手指仍在屏上」处理 */
                active++;
                break;
        }
    }

    CFTimeInterval now = CACurrentMediaTime();

    /* 开始新的一批 */
    if (active > 0 && !_inBatch) {
        _inBatch = YES;
        _batchStart = now;
        _maxTouches = 0;
        _consumed = NO;
    }

    if (active > _maxTouches) {
        _maxTouches = active;
        if (active >= 4 && !_consumed) [self startLongPressTimer];
    }

    /* 收尾 */
    if (active == 0 && finished > 0 && _inBatch) {
        NSUInteger n = _maxTouches;
        CFTimeInterval dur = now - _batchStart;
        BOOL consumed = _consumed;

        _inBatch = NO;
        _maxTouches = 0;
        _consumed = NO;
        [self cancelLongPressTimer];

        /* 三指快速点一下：切换显示（比双击更可靠，抖音里三指动作很少见） */
        if (!consumed && n == 3 && dur < 0.7) {
            void (^cb)(void) = self.onThreeFingerDoubleTap;
            if (cb) {
                if ([NSThread isMainThread]) cb();
                else dispatch_async(dispatch_get_main_queue(), cb);
            }
        }
    }
}

- (void)startLongPressTimer {
    if (_longPressTimer) return;
    __weak typeof(self) weakSelf = self;
    _longPressTimer = [NSTimer scheduledTimerWithTimeInterval:0.65
                                                      repeats:NO
                                                        block:^(NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (strongSelf->_maxTouches >= 4 && !strongSelf->_consumed) {
            strongSelf->_consumed = YES;
            void (^cb)(void) = strongSelf.onFourFingerLongPress;
            if (cb) {
                dispatch_async(dispatch_get_main_queue(), cb);
            }
        }
    }];
}

- (void)cancelLongPressTimer {
    [_longPressTimer invalidate];
    _longPressTimer = nil;
}

@end

#pragma mark - Hook

static void jv_sendEvent(id self_, SEL _cmd, UIEvent *event) {
    /* 只观察别人的窗口；自己的悬浮窗不参与判手势 */
    if (event && ![self_ isKindOfClass:[JVOverlayWindow class]]) {
        @try {
            if ([event respondsToSelector:@selector(type)] &&
                event.type == UIEventTypeTouches) {
                JVTapWatcher *w = [JVTapWatcher shared];
                [w inspectEvent:event];
            }
        } @catch (NSException *e) {
            /* 观察失败绝不能影响抖音自己的事件派发 */
        }
    }
    if (gJVOrigSendEvent) {
        gJVOrigSendEvent(self_, _cmd, event);
    }
}
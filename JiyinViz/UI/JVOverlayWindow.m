// JVOverlayWindow.m — 透明悬浮窗口（只在管辖范围内拦截触摸）
// 作者：季伯腾
#import "JVOverlayWindow.h"

@implementation JVOverlayWindow

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.windowLevel = UIWindowLevelNormal + 1.0;
    }
    return self;
}

/* 从命中视图往上走到本窗口，途中是否经过任一允许拦截的视图 */
- (BOOL)jv_isAllowed:(UIView *)view {
    NSArray<UIView *> *allowed = self.interactiveViews;
    if (allowed.count == 0) return NO;

    for (UIView *node = view; node && node != self; node = node.superview) {
        for (UIView *v in allowed) {
            if (node != v) continue;
            /* 隐藏 / 全透明 / 关掉交互的视图一律不当拦截目标 */
            if (v.hidden) return NO;
            if (v.alpha < 0.01f) return NO;
            if (!v.userInteractionEnabled) return NO;
            return YES;
        }
    }
    return NO;
}

/* 关键：不在管辖区域内的点返回 nil，事件会继续派给下面的抖音窗口 */
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit || hit == self) return nil;
    if (![self jv_isAllowed:hit]) return nil;
    return hit;
}

@end
// JVTapWatcher.h — 三指双击 / 四指长按 观察器（挂在抖音主窗口上旁听）
//
// 为什么不用 UIGestureRecognizer：
//   1. 频谱隐藏时我们的窗口是穿透的，挂在上面的识别器收不到事件
//   2. 识别器会进 UI 手势栈，可能和抖音自己的手势竞争（抖音手势极多）
//   3. sendEvent: 旁听是纯观察，零侵入 —— 不改 touchesBegan，不改 responder chain
//
// 作者：季伯腾
#ifndef JV_TAP_WATCHER_H
#define JV_TAP_WATCHER_H

#import <UIKit/UIKit.h>

@interface JVTapWatcher : NSObject

+ (instancetype)shared;

// 开始旁听（幂等）。会 hook UIWindow 的 sendEvent:，
// 只对「不是我们自己的窗口」生效。
- (void)start;

// 三指双击
@property (nonatomic, copy) void (^onThreeFingerDoubleTap)(void);
// 四指长按 0.6 秒
@property (nonatomic, copy) void (^onFourFingerLongPress)(void);

@end

#endif
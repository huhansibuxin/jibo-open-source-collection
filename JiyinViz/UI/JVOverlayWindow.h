// JVOverlayWindow.h — 透明悬浮窗口（触摸穿透 + 三指双击呼出）
//
// 关键设计（这层错了会直接让抖音无法操作）：
//   · hitTest 只在自己管辖的视图范围内返回目标，其余一律返回 nil
//     → 事件会继续派发给下层的抖音窗口，不会被打断
//   · 三指双击在 sendEvent: 里观察，不注册手势识别器
//     → 不受抖音自身手势竞争影响，也不占 UI 手势栈
//
// 作者：季伯腾
#ifndef JV_OVERLAY_WINDOW_H
#define JV_OVERLAY_WINDOW_H

#import <UIKit/UIKit.h>

@interface JVOverlayWindow : UIWindow

// 允许拦截触摸的视图清单（按优先级）。不在此列表里的区域全部穿透。
@property (nonatomic, copy) NSArray<UIView *> *interactiveViews;

// 三指双击屏幕任意处时回调（频谱隐藏状态下也有效）
@property (nonatomic, copy) void (^onTripleTap)(void);

@end

#endif
// JVOverlay.h — 悬浮层管理（窗口 + 小组件 + 设置面板 + 持久化）
//
// 行为：
//   · 三指轻点屏幕任意处 / 点悬浮图标  → 开关频谱
//   · 频谱上单指拖动                   → 摆位置（锁定时无效）
//   · 频谱上双指捏合                   → 调大小
//   · 轻点频谱                         → 打开设置面板
//
// 作者：季伯腾
#ifndef JV_OVERLAY_H
#define JV_OVERLAY_H

#import <UIKit/UIKit.h>

@interface JVOverlay : NSObject

+ (instancetype)shared;

// 挂载 / 卸载（幂等）
- (void)attach;
- (void)detach;

@property (nonatomic, readonly) BOOL attached;
// 频谱当前是否可见
@property (nonatomic, readonly) BOOL visible;
// 位置是否锁定
@property (nonatomic, readonly) BOOL locked;

// 开关频谱（悬浮图标与三指手势都走这里）
- (void)toggleVisible;
- (void)setVisible:(BOOL)visible;

// 设置
- (void)setPalette:(NSInteger)palette;
- (void)setSensitivity:(CGFloat)sensitivity;
- (void)setWidthFraction:(CGFloat)fraction;
- (void)setLocked:(BOOL)locked;
// 自动大小：按屏幕宽度自动算一个合适尺寸并居中偏上
- (void)applyAutoSize;
// 位置复位（居中偏上）
- (void)resetPosition;
- (void)showSettings;
- (void)hideSettings;

// 当前宽度占比（给面板滑块用）
- (CGFloat)widthFraction;

@end

#endif
// JVBadgeView.h — 可点击 / 可拖动的悬浮图标（频谱的唯一入口）
// 作者：季伯腾
#ifndef JV_BADGE_VIEW_H
#define JV_BADGE_VIEW_H

#import <UIKit/UIKit.h>

@interface JVBadgeView : UIView

// 轻点
@property (nonatomic, copy) void (^onTap)(void);
// 拖到新位置（归一化中心）
@property (nonatomic, copy) void (^onMoved)(CGPoint normCenter);

// 频谱开着时图标亮一点，关着时暗一点
- (void)setActive:(BOOL)active;
- (void)setLocked:(BOOL)locked;

@end

#endif
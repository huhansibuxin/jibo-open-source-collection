// JVVizView.h — 频谱渲染视图（GLES2，透明背景）
// 作者：季伯腾
#ifndef JV_VIZ_VIEW_H
#define JV_VIZ_VIEW_H

#import <UIKit/UIKit.h>
#import <OpenGLES/ES2/gl.h>

@class JVVizView;

@protocol JVVizViewDelegate <NSObject>
@optional
// 用户轻点（用于呼出设置）
- (void)vizViewDidTap:(JVVizView *)view;
// 用户拖到新位置（传归一化的中心点）
- (void)vizView:(JVVizView *)view didMoveToCenter:(CGPoint)normCenter;
// 双指捏合改完大小
- (void)vizView:(JVVizView *)view didChangeWidthFraction:(CGFloat)fraction;
@end

@interface JVVizView : UIView

@property (nonatomic, weak) id<JVVizViewDelegate> delegate;

// 外观
@property (nonatomic, assign) NSInteger palette;        // 0..3
@property (nonatomic, assign) CGFloat   sensitivity;    // 0.2..4
@property (nonatomic, assign) CGFloat   widthFraction;  // 占屏宽 0.12..1.0
@property (nonatomic, assign) BOOL      locked;         // 锁定后拖动无效

// 位置（归一化中心，0..1）
@property (nonatomic, assign) CGPoint   normCenter;
// 应用归一化中心（会 clamp 到屏幕内）
- (void)applyNormCenter:(CGPoint)nc inBounds:(CGSize)screen;

// 开始/停止渲染。视图加入窗口后调用 start。
- (void)start;
- (void)stop;

// 供外部驱动（测试用）：推进一帧
- (void)renderOneFrame;

@end

#endif
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface WXGlassView : UIView

@property (nonatomic, assign) CGFloat wxCornerRadius;
@property (nonatomic, assign) CGFloat wxBlurRadius;
@property (nonatomic, assign) CGFloat wxSaturation;
@property (nonatomic, assign) CGFloat wxContrast;
@property (nonatomic, assign) CGFloat wxSpecularOpacity;

+ (instancetype)glassWithFrame:(CGRect)frame cornerRadius:(CGFloat)radius;

/// 在宿主 bar（导航栏 / 标签栏）内部安装一层玻璃背景，幂等。
+ (void)applyToHost:(UIView *)host cornerRadius:(CGFloat)radius;

/// 偏好变更后刷新所有已安装玻璃。
+ (void)refreshAll;

/// 当前已成功安装玻璃的宿主 bar 数量（诊断用）。
+ (NSUInteger)installedHostCount;

- (void)refreshParameters;

@end

NS_ASSUME_NONNULL_END

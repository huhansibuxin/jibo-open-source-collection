#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 注入诊断 + 微信 UI 类侦察（0.1.1 诊断版）。
/// 目的：在不依赖 Mac Console / 沙盒外目录的情况下，让以下信息可被肉眼或文件确认：
/// 1) dylib 是否真的被加载进微信进程；
/// 2) UINavigationBar / UITabBar 的 hook 是否命中（命中计数）；
/// 3) 微信 8.0.81 实际使用的导航栏 / 标签栏 / 输入栏 / 气泡 / 菜单类名与父类链。
@interface WXDiag : NSObject

@property (class, nonatomic, readonly) WXDiag *shared;

/// ctor 最早期调用：写多路径诊断文件，记录进程 / 架构 / 系统 / 镜像信息。
- (void)boot;

/// 微信进入前台后调用：显示独立悬浮诊断条（不 makeKey，不抢键盘焦点）。
- (void)showOverlay;

/// hook 命中计数（均在主线程 layoutSubviews 中调用）。
- (void)noteNavBarHit;
- (void)noteTabBarHit;

/// 扫描当前已加载的微信 UI 相关类，写入 WXLiquid_classes.txt。
- (void)dumpClasses;

/// hook 命中时调用：把某个导航栏/标签栏的完整子视图层级写入 WXLiquid_bars.txt（每个栏最多 2 次）。
- (void)dumpBarHierarchy:(UIView *)bar kind:(NSString *)kind;

/// 点击诊断条时调用：导出当前屏幕上所有可见导航栏/标签栏的层级。
- (void)dumpVisibleBars;

/// 追加一行诊断日志到所有可写路径，同时输出 NSLog。
- (void)log:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);

@end

NS_ASSUME_NONNULL_END

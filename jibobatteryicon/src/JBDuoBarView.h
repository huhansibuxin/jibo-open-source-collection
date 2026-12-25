/*
 * JBDuoBarView.h — 季伯状态栏 · iPhone Duo 三合一聚合视图管理器（SpringBoard 侧）
 *
 * 职责：
 *   1. 在状态栏容器（STUIStatusBar / _UIStatusBar / UIStatusBar，沿电池视图
 *      superview 链按类名 "StatusBar" 查找）上挂载一个 UIImageView，显示
 *      JBDuoDraw 生成的三合一圆形图；
 *   2. 以原生电池/WiFi/信号/蜂窝 glyph 的联合 frame（cluster union）中心定位，
 *      适配 iOS 15.0–17.3.1 不同状态栏布局；
 *   3. 递归隐藏原生电池/WiFi/信号/蜂窝/飞行模式 glyph（UIView.hidden + 关联对象
 *      记录原始 hidden，关闭时精确还原），实现互斥接管——Duo 开启时只显示聚合图，
 *      关闭时原样恢复；
 *   4. 定时重绘 + 重新挂载，自愈容器重建 / App 切换 / 布局变化。
 *
 * 数据：JBTweak.m 采集后写 C 全局 JBDuoState（JBDuoStateUpdate），
 *       本管理器定时器每秒 JBDuoStateGet 读取并重绘，避免高频重绘。
 *
 * 规范：主 dylib 禁 CFString 字面量与 block——字符串/选择器运行时构造，
 *       NSTimer 用 target-action。
 */
#import <UIKit/UIKit.h>
#import "JBDuoDraw.h"

NS_ASSUME_NONNULL_BEGIN

/* JBTweak.m 实现：每秒轮询 STStatusBarData 权威模型 + 各 host 表兜底采集最新状态。
 * Duo 接管后原生 glyph 被 UIView.hidden 隐藏，系统可能不再回调 layoutSubviews，
 * 仅靠 Apply 采集会停在旧值/空值，故由 JBDuoManager 定时器在启用时每秒调用。 */
void JBDuoPollCollect(void);

@interface JBDuoManager : NSObject

+ (instancetype)shared;

/* 总开关：YES=挂载聚合图 + 隐藏原生 glyph + 启动定时刷新；
 *         NO =移除聚合图 + 恢复全部原生 glyph + 停止定时器。 */
- (void)setDuoEnabled:(BOOL)on;

/* 偏好变化（JBReload）：更新绘制偏好，并立即重绘一次。 */
- (void)applyPrefs:(const JBDuoPrefs *)pf;

/* 用当前全局状态快照对所有已挂载且启用的 bar 立即重绘一次（不等 1s tick）。
 * 用于切颜色模式 / 自适应背景深浅变化后即时刷新。 */
- (void)refreshAllBars;

/* 电池视图 layout 时调用：以 anchor 为锚点查找容器、定位、隐藏 glyph、重绘。
 * 内部幂等，可在每次电池 layoutSubviews 重复调用。 */
- (void)attachWithAnchor:(UIView *)anchor;

@end

NS_ASSUME_NONNULL_END

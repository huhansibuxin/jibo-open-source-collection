#import <UIKit/UIKit.h>
#import "JBSQuick.h"

NS_ASSUME_NONNULL_BEGIN

/* SpringBoard 侧的总控制器。
 *
 * 关键约束（都是 0.9.0 踩出来的，不要重犯）：
 *  1) iOS 13+ 的窗口必须 initWithWindowScene:，只给 frame 的窗口设 hidden=NO 也不会上屏。
 *  2) 窗口要挂在"当前前台"的 scene 上；scene 变了（切应用/旋转/分屏）必须重建，
 *     旧的 non-nil scene 是"粘住"的，attach 不上新 scene。
 *  3) 短柄只在桌面（或我们自己的面板未开时）显示；App 全屏时收起，避免挡住系统边缘手势。
 *  4) 任何 CFPreferences 读取都必须有 fallback —— 键不存在时 CFPreferences 返回 NO/0，
 *     不是 Root.plist 里的 default。首次安装必须显式播种（见 JBSQuickSeedDefaults）。 */
@interface JBSQuickController : NSObject
+ (instancetype)shared;

- (void)install;
- (void)reloadPreferences;
- (void)refreshHandle;

/* 截图时临时收起短柄：短柄和面板收起，截完再放回来。
 * 设置里 HideOnScreenshot 关掉时这两个方法什么都不做。 */
- (void)beginScreenshotHiding;
- (void)endScreenshotHiding;
- (BOOL)screenshotHidingEnabled;

/* 锁屏状态变化（由 JBSEntry 的 Darwin 通知转进来）。 */
- (void)handleLockStateChanged;
- (void)startHandleKeeper;

/* 区域截屏用：不管 HideOnScreenshot 开关怎么设，都强制收起/恢复短柄。
 * 选区的画面里出现一根短柄，用户会当成 bug。 */
- (void)hideHandleForRegionShot;
- (void)restoreHandleAfterRegionShot;

/* 呼出环（点按短柄）。 */
- (void)presentRingFromHandle;
- (void)dismissRing;

@property(nonatomic, readonly) BOOL ringVisible;
/* 软注销：重读偏好、拆掉并重建短柄、重开剪贴板监控，不重启 SpringBoard。 */
- (void)softReload;
@end

NS_ASSUME_NONNULL_END
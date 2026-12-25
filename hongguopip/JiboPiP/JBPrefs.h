#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 偏好 suite（设置面板与注入 App 的 dylib 共用一套偏好的域名）
extern const char *kJBSuiteName;
/// 设置变更后广播的 Darwin 通知名
extern const char *kJBPrefsChanged;

/// 总开关（bool）
extern const char *kJBEnabled;
/// 是否显示悬浮球（bool）
extern const char *kJBShowBall;
/// 悬浮球直径（double，pt，36 – 76）
extern const char *kJBBallSize;
/// 悬浮球不透明度（double，0.4 – 1.0）
extern const char *kJBBallAlpha;
/// 悬浮球贴边（int：0 = 靠左，1 = 靠右）
extern const char *kJBEdgeSide;
/// 拖动后贴边吸附（bool，默认关 = 停在任意位置）
extern const char *kJBSnapEdge;
/// 自由位置：球心在屏幕上的归一化坐标（double，-1 表示未设置）
extern const char *kJBFreeX;
extern const char *kJBFreeY;
/// 悬浮球纵向位置比例（double，0 – 1）
extern const char *kJBBallY;

/// 点击悬浮球的动作（int：0 = 开 / 关切换，1 = 只开小窗，2 = 只关小窗）
extern const char *kJBTapAction;
/// 小窗比例（int：0 = 跟随片源，1 = 横屏 16:9，2 = 竖屏 9:16，3 = 方形 1:1）
extern const char *kJBAspect;
/// 小窗宽度占屏幕比例（double，0.22 – 0.75）
extern const char *kJBWindowScale;
/// 退到后台自动开小窗（bool）
extern const char *kJBAutoOnBackground;
/// 双击悬浮球的动作（int：0 = 循环倍速，1 = 静音切换，2 = 关闭双击）
extern const char *kJBDoubleTap;
/// 球外圈显示播放进度（bool）
extern const char *kJBShowRing;
/// 写诊断日志（bool）
extern const char *kJBLogEnabled;

/// 安静模式：关掉一切自动化动作，只保留手动点击（bool）
extern const char *kJBQuietMode;
/// 小窗模式（int：0 = 系统画中画，1 = 自建悬浮窗）
extern const char *kJBWindowMode;
/// 自建悬浮窗的位置与尺寸（"x,y,w,h"，按屏幕归一化）
extern const char *kJBWinRect;

/// 悬浮球配色（int：0 = 红，1 = 墨黑，2 = 纯白）
extern const char *kJBTheme;
/// 悬浮球文字（string，默认「红果」）
extern const char *kJBBallText;
/// 闲置自动淡化（bool）
extern const char *kJBIdleFade;

/// 记住静音状态（bool）
extern const char *kJBRememberMute;
/// 上次静音状态（bool）
extern const char *kJBLastMuted;
/// 记住倍速（bool）
extern const char *kJBRememberRate;
/// 上次使用的倍速（double）
extern const char *kJBLastRate;
/// 自动跳过片头秒数（double，0 = 关）
extern const char *kJBSkipIntro;
/// 自动跳过片尾秒数（double，0 = 关）
extern const char *kJBSkipOutro;

@interface JBPrefs : NSObject

/// 本进程自己的 NSUserDefaults（写本地状态用，例如上次倍速）
+ (NSUserDefaults *)defaults;

/// 跨进程读取偏好：CFPreferences 全局域 → plist 直读 → suite 兜底，并做进程内缓存
+ (NSDictionary *)snapshot;
/// 清掉进程内缓存（收到设置变更通知后调用）
+ (void)invalidate;
/// 最近一次读取的诊断描述（各来源命中情况）
+ (NSString *)diag;

+ (BOOL)boolKey:(const char *)key default:(BOOL)def;
+ (NSInteger)intKey:(const char *)key default:(NSInteger)def;
+ (double)doubleKey:(const char *)key default:(double)def;
+ (NSString *)stringKey:(const char *)key default:(NSString *)def;

@end

NS_ASSUME_NONNULL_END
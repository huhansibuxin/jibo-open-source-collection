#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 偏好设置 suite（设置面板与 SpringBoard dylib 读取同一套 NSUserDefaults）
extern const char *kBMSuiteName;

/// 总开关（bool）
extern const char *kBMEnabled;
/// 灯带宽度（double，pt，1.0 – 12.0，按屏宽自适应换算）
extern const char *kBMWidth;
/// 追光流星滚动速度（double，0.0 慢 ~ 1.0 快）
extern const char *kBMSpeed;
/// 滚动方向（int）：0 = 顺时针，1 = 逆时针
extern const char *kBMDirection;
/// 光晕强度（double，0.0 – 1.0）
extern const char *kBMGlow;
/// 整体亮度（double，0.2 – 1.0）
extern const char *BMBrightness;
/// 来消息显示 Siri 流光（bool）
extern const char *BMNotifyFlash;
/// 显示七彩追光流星（bool，默认开；关闭后主屏 / 锁屏不再显示小珠转圈）
extern const char *kBMMeteorEnabled;
/// 来消息流光停留时长（double，秒，1.0 – 15.0）
extern const char *kBMNotifySeconds;
/// 圆角半径（pt，0 = 跟随屏幕曲率自动计算，8 – 40 固定）
extern const char *BMCornerRadius;
/// 灵动岛跑马灯开关（bool，仅灵动岛机型有效）
extern const char *BMIslandEnabled;
/// 灵动岛环大小（double，0.7 – 1.5，按岛体基准尺寸缩放）
extern const char *BMIslandScale;
/// 灵动岛环左右微调（double，pt，-40 – 40）
extern const char *BMIslandOffsetX;
/// 灵动岛环上下微调（double，pt，-10 – 10）
extern const char *BMIslandOffsetY;
/// 来消息 Siri 光带宽度（double，pt，12 – 48，贴边向内淡出的范围）
extern const char *kBMSiriWidth;
/// 调试日志开关（bool，默认开；关闭后不写 debug.log）
extern const char *kBMEnableLog;

@interface BMPrefs : NSObject

+ (NSUserDefaults *)defaults;
/// 跨进程偏好变更后调用：丢弃旧缓存并重新从磁盘同步（否则 SpringBoard 侧读到旧值）
+ (void)reloadDefaults;
+ (BOOL)boolKey:(const char *)key default:(BOOL)def;
+ (NSInteger)intKey:(const char *)key default:(NSInteger)def;
+ (double)doubleKey:(const char *)key default:(double)def;

@end

NS_ASSUME_NONNULL_END

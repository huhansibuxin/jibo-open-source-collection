#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 偏好设置 suite（设置面板与 SpringBoard dylib 读取同一套 NSUserDefaults）
extern const char *kBMSuiteName;

/// 启用插件（bool）
extern const char *kBMEnabled;
/// 灯光模式（int）：0 彩色渐变 / 1 呼吸 / 2 流星 / 3 霓虹 / 4 氛围 / 5 爆闪 / 6 流水 / 7 屏幕流水灯 / 8 静止 / 9 七彩呼吸 / 10 七彩爆闪 / 11 七彩渐变 / 12 七彩追光流星 / 13 环绕跑马灯 / 14 双向对流 / 15 乒乓往返
extern const char *kBMMode;
/// 灯带宽度（double，pt，1.0 – 12.0）
extern const char *kBMWidth;
/// 滚动速度（double，0.0 慢 ~ 1.0 快）
extern const char *kBMSpeed;
/// 触发场景（int）：0 = 常亮，1 = 仅充电，2 = 通知提醒
extern const char *kBMTrigger;
/// 单色呼吸颜色预设（int，0 ~ 10）
extern const char *kBMColor;
/// 通知点亮时长（double，秒，1.0 – 15.0）
extern const char *kBMNotifySeconds;

/// 滚动方向（int）：0 = 顺时针，1 = 逆时针
extern const char *kBMDirection;
/// 光点长度（double，pt，2.0 – 12.0）
extern const char *kBMBeadSize;
/// 灯珠间隙（double，pt，2.0 – 12.0）
extern const char *kBMBeadGap;
/// 离屏幕边缘距离（double，pt，0.0 – 8.0）
extern const char *kBMEdgeInset;
/// 光晕强度（double，0.0 – 1.0）
extern const char *kBMGlow;
/// 显示范围（int）：0 = 全部，1 = 仅主屏，2 = 仅锁屏
extern const char *kBMScope;
/// 夜间定时熄灭开关（bool）
extern const char *kBMNightEnabled;
/// 夜间开始小时（double，0 – 23）
extern const char *kBMNightStart;
/// 夜间结束小时（double，0 – 23）
extern const char *kBMNightEnd;
/// 低电量红色闪烁提醒（bool）
extern const char *kBMLowPowerFlash;
extern const char *BMWidthAuto;
extern const char *BMNotifyFlash;
/// 通知提醒专用颜色预设（int，0 ~ 10）
extern const char *BMNotifyColor;
/// 充电时显示电量进度环（bool）
extern const char *BMShowProgress;
/// 单色是否使用 RGB 自定义色（bool）
extern const char *BMCustomColor;
/// 自定义红 0 – 255（int）
extern const char *BMColorR;
/// 自定义绿 0 – 255（int）
extern const char *BMColorG;
/// 自定义蓝 0 – 255（int）
extern const char *BMColorB;
/// 顶部额外内缩（pt，避让灵动岛 / 刘海，0.0 – 40.0）
extern const char *BMTopInset;
/// 边框整体缩放（0.5 – 1.0，围绕屏幕中心缩放）
extern const char *BMScale;
/// 圆角半径（pt，0 = 跟随屏幕曲率自动计算，8 – 40 固定）
extern const char *BMCornerRadius;
/// 呼吸频率（double，0.0 慢 – 1.0 快，独立于滚动速度）
extern const char *BMBreathSpeed;
/// 渐变是否使用彩虹（bool，NO 时用起止两色）
extern const char *BMGradRainbow;
/// 渐变起始色预设（int，0 – 10）
extern const char *BMGradStart;
/// 渐变结束色预设（int，0 – 10）
extern const char *BMGradEnd;
/// 整体亮度（double，0.2 – 1.0，透明度倍率）
extern const char *BMBrightness;
/// 充电 / 通知状态下暂停滚动（bool）
extern const char *BMPauseOnState;
/// 灵动岛机型自动避让（bool，手动顶部内缩为 0 时生效）
extern const char *BMAutoNotch;
/// 流水灯配色方案（int：0 全彩，1 暖色，2 冷色，3 荧光）
extern const char *BMFlowScheme;
/// 夜间时段降亮而非全灭（bool，开启后夜间保留微光）
extern const char *BMNightDim;
/// 灵动岛跑马灯开关（bool，仅灵动岛机型有效）
extern const char *BMIslandEnabled;
/// 灵动岛灯带离岛边缘距离（double，pt，0.0 – 8.0）
extern const char *BMIslandGap;
/// 灵动岛灯带粗细（double，pt，0 = 跟随主灯带宽度）
extern const char *BMIslandWidth;
/// 灵动岛灯带上下微调（double，pt，-10 – 10）
extern const char *BMIslandOffsetY;
/// 灵动岛环大小（double，0.7 – 1.5，按岛体基准尺寸缩放）
extern const char *BMIslandScale;
/// 灵动岛环左右微调（double，pt，-40 – 40）
extern const char *BMIslandOffsetX;
/// 刘海屏灯带绕行开关（bool，灯带在刘海处下凹绕过刘海，仅刘海机型竖屏生效）
extern const char *kBMNotchWrap;
/// 刘海宽度占屏宽比例（double，25 – 60，单位 %）
extern const char *kBMNotchWidth;
/// 进入前台 App（游戏 / 视频等全屏界面）时自动隐藏灯带（bool）
extern const char *BMFullscreenHide;

@interface BMPrefs : NSObject

+ (NSUserDefaults *)defaults;
+ (BOOL)boolKey:(const char *)key default:(BOOL)def;
+ (NSInteger)intKey:(const char *)key default:(NSInteger)def;
+ (double)doubleKey:(const char *)key default:(double)def;

@end

NS_ASSUME_NONNULL_END

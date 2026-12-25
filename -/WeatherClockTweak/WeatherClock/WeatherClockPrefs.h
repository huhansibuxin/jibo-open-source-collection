#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 偏好设置 suite 名（与设置 bundle 读取同一套 NSUserDefaults）
extern NSString *const kWCPreferenceSuite;

/// 开关：实时秒级时钟（YES 显示 HH:mm:ss，NO 显示 HH:mm）
extern NSString *const kWCShowSeconds;
/// 开关：卡片公历日期下方显示农历年月日
extern NSString *const kWCShowLunar;
/// 开关：卡片各行之间显示分隔横线
extern NSString *const kWCShowDivider;
/// 开关：定位天气（当前温度 / 高低温 / AQI / 定位）
extern NSString *const kWCShowWeather;
/// 开关：天气预报区域
extern NSString *const kWCShowForecast;
/// 预报天数：@1 或 @3
extern NSString *const kWCForecastDays;
/// 开关：底部实时网速（上行 / 下行）
extern NSString *const kWCShowSpeed;
/// 开关：开机时长（本次开机以来运行时间）
extern NSString *const kWCShowUptime;
/// 开关：充电功率
extern NSString *const kWCShowPower;
/// 开关：电池温度
extern NSString *const kWCShowBattery;
/// 开关：节假日倒计时（未来若干法定节日及剩余天数）
extern NSString *const kWCShowHoliday;
/// 倒计时显示的节日个数（1 / 2 / 3）
extern NSString *const kWCHolidayCount;
/// 开关：自定义节日/纪念日倒计时
extern NSString *const kWCShowCustomHoliday;
/// 自定义节日名称（如 生日、纪念日）
extern NSString *const kWCCustomHolidayName;
/// 自定义节日日期（YYYY-MM-DD）
extern NSString *const kWCCustomHolidayDate;
/// 城市名（手动填写，作为定位显示）
extern NSString *const kWCCityName;
/// 天气城市名（用于查询天气，与上方个性名称独立）
extern NSString *const kWCWeatherCity;
/// 自定义配色开关
extern NSString *const kWCCustomColor;
/// 卡片背景色（hex 字符串，如 #F6F6F7）
extern NSString *const kWCCardBgColor;
/// 卡片背景透明度（0-100，百分比）
extern NSString *const kWCCardBgAlpha;
/// 字体颜色（hex 字符串，如 #1A1A1A）
extern NSString *const kWCCardTextColor;
/// 总开关：关闭后插件不拦截状态栏触摸、不呼出卡片
extern NSString *const kWCEnabled;
/// 呼出方式：single=单击 / double=双击 / long=长按
extern NSString *const kWCGestureMode;
/// 开关：卡片边框跑马灯特效
extern NSString *const kWCBorderEffect;
/// 边框颜色（hex 字符串，留空跟随字体颜色）
extern NSString *const kWCBorderColor;
/// 边框样式：flash=常亮实线 / marquee=跑马灯转圈
extern NSString *const kWCBorderStyle;
/// 边框颜色模式：rainbow=七彩色 / custom=自定义颜色
extern NSString *const kWCBorderColorMode;
/// 开关：点击卡片外的空白区域自动关闭卡片
extern NSString *const kWCTapOutsideDismiss;

/// 触发热区：预览开关（红色显示）
extern NSString *const kWCZonePreview;
/// 触发热区：左距 x（pt）
extern NSString *const kWCZoneX;
/// 触发热区：上距 y（pt）
extern NSString *const kWCZoneY;
/// 触发热区：宽度（pt）
extern NSString *const kWCZoneW;
/// 触发热区：高度（pt）
extern NSString *const kWCZoneH;

/// 开关：系统信息-电池循环次数
extern NSString *const kWCShowCycleCount;
/// 开关：系统信息-充电电流
extern NSString *const kWCShowAmperage;

/// 设备分组：机型名称（手填，留空不显示）
extern NSString *const kWCDeviceModel;
/// 设备分组：iOS 版本（手填，留空不显示）
extern NSString *const kWCDeviceiOS;
/// 开关：点状态栏灵动岛呼出卡片（iPhone 14 Pro 及以上）
extern NSString *const kWCDynamicIsland;

@interface WCPPrefs : NSObject

+ (NSUserDefaults *)defaults;
+ (BOOL)boolForKey:(NSString *)key default:(BOOL)def;
+ (NSInteger)integerForKey:(NSString *)key default:(NSInteger)def;
+ (NSString *)stringForKey:(NSString *)key default:(NSString *)def;
+ (void)setBool:(BOOL)value forKey:(NSString *)key;
+ (void)setInteger:(NSInteger)value forKey:(NSString *)key;
+ (void)setString:(NSString *)value forKey:(NSString *)key;

@end

NS_ASSUME_NONNULL_END

#import "WeatherClockPrefs.h"

NSString *const kWCPreferenceSuite = @"com.doubao.weatherclock";
NSString *const kWCShowSeconds      = @"WCShowSeconds";
NSString *const kWCShowLunar       = @"WCShowLunar";
NSString *const kWCShowDivider     = @"WCShowDivider";
NSString *const kWCShowWeather      = @"WCShowWeather";
NSString *const kWCShowForecast     = @"WCShowForecast";
NSString *const kWCForecastDays     = @"WCForecastDays";
NSString *const kWCShowSpeed        = @"WCShowSpeed";
NSString *const kWCShowUptime       = @"WCShowUptime";
NSString *const kWCShowPower        = @"WCShowPower";
NSString *const kWCShowBattery      = @"WCShowBattery";
NSString *const kWCShowHoliday      = @"WCShowHoliday";
NSString *const kWCHolidayCount    = @"WCHolidayCount";
NSString *const kWCShowCustomHoliday = @"WCShowCustomHoliday";
NSString *const kWCCustomHolidayName = @"WCCustomHolidayName";
NSString *const kWCCustomHolidayDate = @"WCCustomHolidayDate";
NSString *const kWCCityName         = @"WCCityName";
NSString *const kWCWeatherCity      = @"WCWeatherCity";
NSString *const kWCCustomColor      = @"WCCustomColor";
NSString *const kWCCardBgColor      = @"WCCardBgColor";
NSString *const kWCCardBgAlpha      = @"WCCardBgAlpha";
NSString *const kWCCardTextColor    = @"WCCardTextColor";
NSString *const kWCEnabled          = @"WCEnabled";
NSString *const kWCGestureMode      = @"WCGestureMode";
NSString *const kWCBorderEffect     = @"WCBorderEffect";
NSString *const kWCBorderColor      = @"WCBorderColor";
NSString *const kWCBorderStyle     = @"WCBorderStyle";
NSString *const kWCBorderColorMode  = @"WCBorderColorMode";
NSString *const kWCTapOutsideDismiss = @"WCTapOutsideDismiss";
NSString *const kWCZonePreview     = @"WCZonePreview";
NSString *const kWCZoneX           = @"WCZoneX";
NSString *const kWCZoneY           = @"WCZoneY";
NSString *const kWCZoneW           = @"WCZoneW";
NSString *const kWCZoneH           = @"WCZoneH";
NSString *const kWCShowCycleCount  = @"WCShowCycleCount";
NSString *const kWCShowAmperage    = @"WCShowAmperage";
NSString *const kWCDeviceModel     = @"WCDeviceModel";
NSString *const kWCDeviceiOS       = @"WCDeviceiOS";
NSString *const kWCDynamicIsland   = @"WCDynamicIsland";

@implementation WCPPrefs

+ (NSUserDefaults *)defaults {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCPreferenceSuite];
    // 设置在 Preferences 进程写入，注入 SpringBoard 的本进程需先与磁盘对齐，避免读到内存里的旧值
    [d synchronize];
    return d;
}

+ (BOOL)boolForKey:(NSString *)key default:(BOOL)def {
    NSNumber *n = [[self defaults] objectForKey:key];
    return n ? n.boolValue : def;
}

+ (NSInteger)integerForKey:(NSString *)key default:(NSInteger)def {
    NSNumber *n = [[self defaults] objectForKey:key];
    return n ? n.integerValue : def;
}

+ (NSString *)stringForKey:(NSString *)key default:(NSString *)def {
    NSString *s = [[self defaults] stringForKey:key];
    return s.length ? s : def;
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    [[self defaults] setBool:value forKey:key];
}

+ (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    [[self defaults] setInteger:value forKey:key];
}

+ (void)setString:(NSString *)value forKey:(NSString *)key {
    [[self defaults] setObject:value ?: @"" forKey:key];
}

@end

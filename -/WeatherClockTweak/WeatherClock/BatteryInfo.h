#import <Foundation/Foundation.h>

/// 通过 IOKit 读取电池温度与充电功率（不使用 UIDevice 私有 KVC）
@interface BatteryInfo : NSObject

+ (instancetype)shared;

/// 电池温度（摄氏度）；读不到返回 NAN
- (double)temperatureCelsius;

/// 充电功率（瓦）；未充电或读不到返回 NAN
- (double)chargingPowerW;

/// 电池循环次数；读不到返回 -1
- (NSInteger)cycleCount;

/// 充电电流（毫安 mA）；未充电或读不到返回 NAN
- (double)amperageMA;

@end

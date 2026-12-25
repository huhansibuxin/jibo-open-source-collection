#import "BatteryInfo.h"
#import <UIKit/UIKit.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/IOKitLib.h>
#import <math.h>

@interface BatteryInfo ()
@property (nonatomic, copy) NSDictionary *lastSource;
@end

@implementation BatteryInfo

+ (instancetype)shared {
    static BatteryInfo *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

/// 路径一：IOPS 电源字典
- (NSDictionary *)iopsBattery {
    CFTypeRef blob = IOPSCopyPowerSourcesInfo();
    if (!blob) return nil;

    CFArrayRef list = IOPSCopyPowerSourcesList(blob);
    NSDictionary *battery = nil;

    if (list && CFArrayGetCount(list) > 0) {
        for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
            CFTypeRef ps = CFArrayGetValueAtIndex(list, i);
            CFDictionaryRef info = IOPSGetPowerSourceDescription(blob, ps);
            if (!info) continue;
            NSString *type = (__bridge NSString *)CFDictionaryGetValue(info, CFSTR("Type"));
            if ([type isEqualToString:@"Internal Battery"] || type == nil) {
                battery = (__bridge NSDictionary *)info;
                break;
            }
        }
    }

    if (list) CFRelease(list);
    CFRelease(blob);
    return battery;
}

/// 路径二：直接遍历 IOKit 电源服务注册表读取电池属性
- (NSDictionary *)ioServiceBattery {
    io_iterator_t iter = 0;
    CFMutableDictionaryRef match = IOServiceMatching("IOPMPowerSource");
    if (!match) return nil;

    NSDictionary *found = nil;
    if (IOServiceGetMatchingServices(0, match, &iter) == KERN_SUCCESS) {
        io_service_t svc;
        while ((svc = IOIteratorNext(iter)) != 0) {
            CFMutableDictionaryRef props = NULL;
            if (IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS && props) {
                NSDictionary *d = (__bridge NSDictionary *)props;
                if (d[@"Temperature"] != nil || d[@"Voltage"] != nil || d[@"Amperage"] != nil) {
                    found = d;
                    CFRelease(props);
                    IOObjectRelease(svc);
                    break;
                }
                CFRelease(props);
            }
            IOObjectRelease(svc);
        }
        IOObjectRelease(iter);
    }
    return found;
}

/// 合并两条路径：优先 IOPS，取不到再用 IOKit
- (NSDictionary *)currentBatterySource {
    @try {
        NSDictionary *src = [self iopsBattery];
        if (src && (src[@"Temperature"] != nil || src[@"Voltage"] != nil)) return src;
        return [self ioServiceBattery];
    } @catch (NSException *e) {
        return nil;
    }
}

/// 按候选键名顺序取第一个非空数值
- (NSNumber *)valueForKey:(NSDictionary *)src keys:(NSArray<NSString *> *)keys {
    for (NSString *k in keys) {
        NSNumber *n = src[k];
        if (n) return n;
    }
    return nil;
}

- (double)temperatureCelsius {
    @try {
        NSDictionary *src = [self currentBatterySource];
        NSNumber *temp = src[@"Temperature"] ?: src[@"TemperatureInCelsius"];
        if (!temp) return NAN;
        double raw = temp.doubleValue;
        // 单位可能是 0.1°C、0.01°C，或已经是摄氏度；在合理区间 [-20, 60] 内取第一个成立的换算
        double t1 = raw / 10.0;
        double t2 = raw / 100.0;
        double t = isnan(t1) ? NAN : t1;
        if (t1 >= -20.0 && t1 <= 60.0) t = t1;
        else if (t2 >= -20.0 && t2 <= 60.0) t = t2;
        else if (raw >= -20.0 && raw <= 60.0) t = raw;
        if (t > 60.0 || t < -20.0) return NAN;
        return t;
    } @catch (NSException *e) { }
    return NAN;
}

/// 当前是否处于充电状态
- (BOOL)isCharging {
    @try {
        // 优先用系统 UIDevice 电池状态，比 IOKit 键名可靠
        UIDevice *dev = [UIDevice currentDevice];
        dev.batteryMonitoringEnabled = YES;
        UIDeviceBatteryState state = dev.batteryState;
        if (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull) return YES;
        if (state == UIDeviceBatteryStateUnplugged) return NO;

        // Unknown 时兜底读 IOKit 字典
        NSDictionary *src = [self currentBatterySource];
        if (!src) return NO;
        NSNumber *charging = src[@"IsCharging"] ?: src[@"ExternalChargeCapable"];
        if (charging) return charging.boolValue;
        NSNumber *amperage = [self valueForKey:src keys:@[@"Amperage", @"Current", @"AmperageNow", @"CurrentAmperage"]];
        if (amperage) return fabs(amperage.doubleValue) / 1000.0 > 0.05;
        return NO;
    } @catch (NSException *e) { }
    return NO;
}

- (double)chargingPowerW {
    @try {
        NSDictionary *src = [self currentBatterySource];
        if (!src) return NAN;
        // 未充电时不计算功率，避免自放电噪声显示成小功率
        if (![self isCharging]) return NAN;

        // 优先读取字典里直接给出的功率字段（单位 W）
        NSArray *powerKeys = @[@"Power", @"Wattage", @"ChargingPower", @"PowerW", @"ExternalChargePower"];
        for (NSString *k in powerKeys) {
            NSNumber *p = src[k];
            if (p) {
                double w = p.doubleValue;
                if (w > 0.01) return w;
            }
        }

        // 否则用电池端电压 × 电流估算（补全不同系统版本的候选键名）
        NSNumber *voltage = [self valueForKey:src keys:@[@"Voltage", @"VoltageNow", @"BatteryVoltage"]];
        NSNumber *amperage = [self valueForKey:src keys:@[@"Amperage", @"Current", @"AmperageNow", @"CurrentAmperage"]];
        if (voltage && amperage) {
            double v = voltage.doubleValue / 1000.0;
            double a = fabs(amperage.doubleValue) / 1000.0;
            if (v > 0 && a > 0.001) return v * a;
        }
    } @catch (NSException *e) { }
    return NAN;
}

- (NSInteger)cycleCount {
    @try {
        NSDictionary *src = [self currentBatterySource];
        NSNumber *n = [self valueForKey:src keys:@[@"CycleCount", @"CycleCountAvg", @"BatteryCycleCount", @"Cycle Count"]];
        return n ? n.integerValue : -1;
    } @catch (NSException *e) { }
    return -1;
}

- (double)amperageMA {
    @try {
        NSDictionary *src = [self currentBatterySource];
        if (![self isCharging]) return NAN;  // 未充电显示 --
        NSNumber *a = [self valueForKey:src keys:@[@"Amperage", @"Current", @"AmperageNow", @"CurrentAmperage"]];
        if (!a) return NAN;
        double raw = fabs(a.doubleValue);
        if (raw <= 0.001) return NAN;
        // 与充电功率同一口径，raw 视为毫安（mA）
        return raw;
    } @catch (NSException *e) { }
    return NAN;
}

@end

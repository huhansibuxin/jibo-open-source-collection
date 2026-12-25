// SSShared.h — 季伯传感器 共享定义
// 目标 iOS 15.0–17.3.1；rootless / roothide 双引擎
#ifndef SS_SHARED_H
#define SS_SHARED_H

#import <Foundation/Foundation.h>
#include <stdint.h>

#define SS_VERSION  @"0.1.0"
#define SS_DOMAIN   "local.jibo.sensor"
#define SS_STATUS   "local.jibo.sensor.status"
#define SS_CHANGED  "local.jibo.sensor/changed"

// 传感器位掩码：置位 = 屏蔽该类传感器
enum {
    SS_GYRO      = 1u << 0,   // 陀螺仪（CMMotionManager gyro + CMGyroData）
    SS_ACCEL     = 1u << 1,   // 加速度计
    SS_MAG       = 1u << 2,   // 磁力计
    SS_MOTION    = 1u << 3,   // 设备运动 / 姿态 / 耳机运动
    SS_ALTIMETER = 1u << 4,   // 气压计
    SS_PEDOMETER = 1u << 5,   // 计步
    SS_ACTIVITY  = 1u << 6,   // 运动状态识别
    SS_ALL_BITS  = 0x7fu
};

typedef struct {
    BOOL     enabled;      // 总开关
    BOOL     springboard;  // 是否同时作用于 SpringBoard
    BOOL     appsOnly;     // 是否只对白名单里的 App 生效
    uint32_t mask;         // 被屏蔽的位
} SSConfig;

SSConfig  SSDefaultConfig(void);
SSConfig  SSReadConfig(void);
void      SSNotifyChange(void);

NSString *SSKeyForBit(uint32_t bit);
uint32_t  SSBitForKey(NSString *key);
NSArray  *SSAllBits(void);

// --- 应用白名单 ---
// 存的是 bundle identifier 字符串数组，键为 ss.apps。
// 语义：appsOnly 打开时，只有当前进程的 bundle id 在列表里才屏蔽。
NSArray  *SSReadAppList(void);
BOOL      SSWriteAppList(NSArray *apps);
NSString *SSProcessBundleID(void);   // 当前进程的 bundle id（进程内缓存）
BOOL      SSProcessAllowed(void);    // 白名单判定；未配置/无法识别时按"不生效"处理

#endif
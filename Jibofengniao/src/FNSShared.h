// FNSShared.h — 蜂鸟超速屏蔽 共享定义
// 目标 iOS 15.0–17.3.1；rootless / roothide 双引擎
#ifndef FNS_SHARED_H
#define FNS_SHARED_H

#import <Foundation/Foundation.h>
#include <stdint.h>

#define FNS_VERSION  @"0.1.7"
#define FNS_DOMAIN   "local.jibo.fengniao.overspeed"
#define FNS_STATUS   "local.jibo.fengniao.overspeed.status"
#define FNS_CHANGED  "local.jibo.fengniao.overspeed/changed"

// 功能位（置位 = 启用该层拦截）
enum {
    FNS_SPEED_ZERO  = 1u << 0,  // A 层：定位速度归零
    FNS_DRIFT_LIMIT = 1u << 1,  // A 层：平均速度归零（判定真正用的数字）
    FNS_KILL_SIGNAL = 1u << 2,  // C 层：斩断超速判定与累积
    FNS_KILL_UI     = 1u << 3,  // C 层：不弹超速提示
    FNS_BLOCK_UPLOAD= 1u << 4,  // B 层：拦截上报请求
    FNS_ALL_BITS    = 0x1fu
};

typedef struct {
    BOOL     enabled;        // 总开关
    BOOL     keepCourse;     // 抹速度时是否保留 course（航向）
    uint32_t mask;           // 启用的层
    double   maxSpeed;       // 允许上报的最大速度（保留字段，当前未使用）
} FNSConfig;

FNSConfig FNSTrueConfig(void);
FNSConfig FNSReadConfig(void);
void      FNSNotifyChange(void);
NSString *FNSKeyForBit(uint32_t bit);
uint32_t  FNSBitForKey(NSString *key);
NSArray  *FNSAllBits(void);

// 已生效的功能位快照（tweak 侧实现，无锁读）。B 层热路径只许用它。
uint32_t  FNSCurrentMask(void);

#endif
// JBTShared.h — 季伯轨迹 共享定义
// 目标 iOS 15.0–17.3.1；rootless / roothide 双引擎
#ifndef JBT_SHARED_H
#define JBT_SHARED_H

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#include <stdint.h>

#define JBT_VERSION  @"0.1.0"
#define JBT_DOMAIN   "local.jibo.trail"
#define JBT_CHANGED  "local.jibo.trail/changed"

typedef struct {
    BOOL     enabled;       // 总开关
    BOOL     trackEffect;   // 轨迹连线效果
    NSString *fillHex;      // 填充颜色 #RRGGBB
    NSString *strokeHex;    // 边框颜色 #RRGGBB
    double   opacity;       // 不透明度 0..1
    double   fillSize;      // 圆点直径 pt
    double   strokeWidth;   // 边框宽度 pt
    double   cornerRadius;  // 圆角半径 pt
    double   animDuration;  // 动画时长 s
    double   liftScale;     // 抬起放大倍数
} JBTConfig;

JBTConfig JBTDefaultConfig(void);
JBTConfig JBTReadConfig(void);
void      JBTNotifyChange(void);
UIColor  *JBTColorFromHex(NSString *hex, UIColor *fallback);

#endif

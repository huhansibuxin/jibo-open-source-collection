//
//  JBDCommon.h
//  JiboDancer — 季伯桌面舞者
//
//  偏好域 + 默认值播种 + 日志。所有取值都带 fallback，
//  避免 0.8.9 那次「Root.plist 默认值只是显示值、代码里读不到键就直接 return」的坑。
//

#ifndef JBD_COMMON_H
#define JBD_COMMON_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

#ifdef __cplusplus
extern "C" {
#endif

#define JBD_VERSION @"1.0.0"
#define JBD_DOMAIN  @"com.zaka.jibodancer"

// 偏好键
extern NSString *const JBDKeyEnabled;
extern NSString *const JBDKeyStyle;
extern NSString *const JBDKeySize;
extern NSString *const JBDKeyTempo;
extern NSString *const JBDKeyOpacity;
extern NSString *const JBDKeyWander;
extern NSString *const JBDKeyTapJump;
extern NSString *const JBDKeyAnchorX;
extern NSString *const JBDKeyAnchorY;

#define JBD_NOTIFY_PREFS  "com.zaka.jibodancer.prefs"
#define JBD_NOTIFY_CMD    "com.zaka.jibodancer.cmd"

typedef NS_ENUM(NSInteger, JBDStyle) {
    JBDStyleGroove = 0,
    JBDStyleRobot = 1,
    JBDStyleDisco = 2,
    JBDStyleMania = 3,
};

typedef struct {
    BOOL enabled;
    NSInteger style;
    CGFloat size;
    CGFloat tempo;
    CGFloat opacity;
    BOOL wander;
    BOOL tapJump;
    CGFloat anchorX;
    CGFloat anchorY;
} JBDConfig;

JBDConfig JBDReadConfig(void);
void JBDSeedDefaultsIfNeeded(void);
BOOL JBDGetBool(NSString *key, BOOL fallback);
CGFloat JBDGetDouble(NSString *key, CGFloat fallback);
NSInteger JBDGetInt(NSString *key, NSInteger fallback);
void JBDSetValue(NSString *key, id value);
void JBDPostPrefsChanged(void);
void JBDLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

#ifdef __cplusplus
}
#endif
#endif

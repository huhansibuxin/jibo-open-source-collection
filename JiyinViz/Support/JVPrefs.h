// JVPrefs.h — 轻量偏好存储（不依赖 PreferenceLoader）
// 用 NSUserDefaults 的独立 suite，抖音沙盒里可读写，卸载重装会清空。
// 作者：季伯腾
#ifndef JV_PREFS_H
#define JV_PREFS_H

#import <Foundation/Foundation.h>

BOOL  JVPrefsBool (NSString *key, BOOL def);
int   JVPrefsInt  (NSString *key, int def);
float JVPrefsFloat(NSString *key, float def);

void  JVPrefsSetBool (NSString *key, BOOL v);
void  JVPrefsSetInt  (NSString *key, int v);
void  JVPrefsSetFloat(NSString *key, float v);

#endif
#import <Foundation/Foundation.h>
#import "JMModel.h"

NS_ASSUME_NONNULL_BEGIN

/* ---------- 异常 ---------- */
typedef NS_ENUM(NSInteger, JMSeverity) {
    JMSeverityInfo = 0,
    JMSeverityWarn,
    JMSeverityCritical
};

typedef NS_ENUM(NSInteger, JMAnomalyKind) {
    JMAnomalyCpuSpin = 0,      // CPU 长期满载
    JMAnomalyMemoryHog,        // 内存异常大
    JMAnomalyMemoryLeak,       // 内存持续增长
    JMAnomalyEnergyDrain,      // 耗电异常
    JMAnomalyThermalCritical,  // 机身热压力
    JMAnomalyDiskHog,          // 占用存储过大
    JMAnomalyNetHog,           // 流量异常
    JMAnomalyZombie,           // 僵尸/孤儿进程
    JMAnomalyCrashLoop,        // 崩溃日志堆积
    JMAnomalyTweakConflict,    // 多插件注入同一 App
    JMAnomalyStrayDylib,       // 未登记残留 dylib
    JMAnomalyBgDrain,          // 后台驻留被抓
    JMAnomalyFdBloat,          // 句柄暴涨
};

@interface JMAnomaly : NSObject
@property (nonatomic, assign) JMAnomalyKind kind;
@property (nonatomic, assign) JMSeverity severity;
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, copy)   NSString *detail;
@property (nonatomic, copy)   NSString *suggestion;
@property (nonatomic, copy, nullable) NSString *bundleId;
@property (nonatomic, assign) int pid;
@property (nonatomic, assign) double score;      // 0..100 严重度
@property (nonatomic, strong, nullable) UIImage *icon;
@property (nonatomic, assign) BOOL killable;
@property (nonatomic, assign) BOOL isProcess;    // 是否进程类（可杀）
@property (nonatomic, copy)   NSString *metricText;
@end

@interface JMScanReport : NSObject
@property (nonatomic, strong) NSArray<JMAnomaly *> *anomalies;
@property (nonatomic, assign) NSTimeInterval scannedAt;
@property (nonatomic, assign) NSUInteger criticalCount;
@property (nonatomic, assign) NSUInteger warnCount;
@property (nonatomic, assign) NSUInteger checkedProcs;
@property (nonatomic, assign) NSUInteger checkedApps;
@property (nonatomic, assign) NSUInteger checkedTweaks;
@property (nonatomic, assign) double healthScore;   // 0..100 整机健康
- (NSString *)plainSummary;
@end

@interface JMAnomalyDetector : NSObject
+ (instancetype)shared;
- (void)feed:(NSArray<JMProcInfo *> *)procs
        apps:(NSArray<JMAppInfo *> *)apps
      tweaks:(NSArray<JMTweakInfo *> *)tweaks;
- (JMScanReport *)analyzeWithSystem:(JMSystemInfo *)sys
                              procs:(NSArray<JMProcInfo *> *)procs
                               apps:(NSArray<JMAppInfo *> *)apps
                             tweaks:(NSArray<JMTweakInfo *> *)tweaks;
@end

/* ---------- 保护 ---------- */
@interface JMProtectEntry : NSObject
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, assign) int pid;
@property (nonatomic, assign) NSTimeInterval addedAt;
@property (nonatomic, assign) NSUInteger respawnCount;
@property (nonatomic, assign) NSTimeInterval lastRespawn;
@property (nonatomic, strong, nullable) UIImage *icon;
@end

@interface JMProtector : NSObject
@property (nonatomic, readonly) NSArray<JMProtectEntry *> *entries;
@property (nonatomic, readonly) BOOL daemonRunning;
+ (instancetype)shared;
- (void)reload;
- (BOOL)addProtection:(NSString *)bundleId name:(NSString *)name;
- (BOOL)removeProtection:(NSString *)bundleId;
- (BOOL)isProtected:(NSString *)bundleId;
- (void)setDaemonEnabled:(BOOL)on;
@end

#pragma mark - 助手二进制桥（root 权限）
@interface JMRootBridge : NSObject
+ (BOOL)available;
+ (NSString *)helperPath;
+ (nullable NSDictionary *)runJSON:(NSArray<NSString *> *)args timeout:(NSTimeInterval)to;
+ (BOOL)killPid:(int)pid;
+ (BOOL)killBundleId:(NSString *)bundleId;
+ (NSArray<NSDictionary *> *)rootProcessList;
@end

NS_ASSUME_NONNULL_END
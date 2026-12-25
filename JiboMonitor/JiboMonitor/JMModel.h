#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/* ---------- 进程 ---------- */
@interface JMProcInfo : NSObject
@property (nonatomic, assign) int pid;
@property (nonatomic, assign) int ppid;
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, copy)   NSString *path;
@property (nonatomic, copy)   NSString *bundleId;
@property (nonatomic, copy)   NSString *owner;
@property (nonatomic, assign) BOOL isApp;
@property (nonatomic, assign) BOOL isForeground;
@property (nonatomic, assign) double cpuPercent;      // 0..100*ncpu
@property (nonatomic, assign) double cpuPercentNorm;  // 0..100
@property (nonatomic, assign) uint64_t cpuTimeNs;
@property (nonatomic, assign) uint64_t memPhys;       // phys_footprint
@property (nonatomic, assign) uint64_t memResident;   // RSS
@property (nonatomic, assign) uint64_t memVirtual;
@property (nonatomic, assign) uint64_t diskRead;
@property (nonatomic, assign) uint64_t diskWrite;
@property (nonatomic, assign) uint64_t wakeups;
@property (nonatomic, assign) int threads;
@property (nonatomic, assign) NSTimeInterval startedAt;
@property (nonatomic, assign) NSTimeInterval uptime;
@property (nonatomic, assign) uint64_t netWifiIn, netWifiOut, netWwanIn, netWwanOut;
@property (nonatomic, assign) double heatScore;      // 0..100 发热指数
@property (nonatomic, assign) double powerScore;     // 0..100 耗电指数
@property (nonatomic, assign) double energyJoules;    // 真实计费能耗（焦耳）
@property (nonatomic, assign) BOOL hasEnergy;
- (uint64_t)netTotal;
@end

/* ---------- 应用（已安装，含未运行） ---------- */
@interface JMAppInfo : NSObject
@property (nonatomic, copy)   NSString *bundleId;
@property (nonatomic, copy)   NSString *displayName;
@property (nonatomic, copy)   NSString *bundlePath;
@property (nonatomic, copy)   NSString *dataPath;
@property (nonatomic, copy)   NSString *version;
@property (nonatomic, assign) uint64_t bundleSize;
@property (nonatomic, assign) uint64_t dataSize;
@property (nonatomic, strong, nullable) UIImage *icon;
@property (nonatomic, assign) BOOL isSystem;
@property (nonatomic, assign) BOOL isRunning;
@property (nonatomic, assign) int pid;
@property (nonatomic, strong, nullable) JMProcInfo *proc;
@property (nonatomic, assign) uint64_t netWifiIn, netWifiOut, netWwanIn, netWwanOut;
@property (nonatomic, assign) NSTimeInterval lastUsed;
- (uint64_t)totalSize;
- (uint64_t)netTotal;
@end

/* ---------- 插件 ---------- */
@interface JMTweakInfo : NSObject
@property (nonatomic, copy)   NSString *packageId;
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, copy)   NSString *version;
@property (nonatomic, copy)   NSString *author;
@property (nonatomic, copy)   NSString *section;
@property (nonatomic, copy)   NSString *desc;
@property (nonatomic, assign) uint64_t installedSize;   // dpkg Installed-Size (KB→bytes)
@property (nonatomic, assign) uint64_t dylibSize;       // 磁盘实测
@property (nonatomic, copy, nullable) NSString *dylibPath;
@property (nonatomic, copy, nullable) NSString *filterDesc;   // 生效应用
@property (nonatomic, assign) BOOL isLoaded;            // 是否已注入到运行进程
@property (nonatomic, assign) BOOL hasIconFile;
@property (nonatomic, strong, nullable) UIImage *icon;
@end

/* ---------- 电池 / 系统 ---------- */
@interface JMBatteryInfo : NSObject
@property (nonatomic, assign) double percent;
@property (nonatomic, assign) double healthPercent;   // MaxCapacity/DesignCapacity
@property (nonatomic, assign) int cycleCount;
@property (nonatomic, assign) double temperatureC;
@property (nonatomic, assign) double voltageV;
@property (nonatomic, assign) double amperageA;
@property (nonatomic, assign) double powerW;
@property (nonatomic, assign) BOOL charging;
@property (nonatomic, assign) BOOL externalPower;
@property (nonatomic, assign) int timeRemainingMin;
@property (nonatomic, assign) uint64_t designCapacity;
@property (nonatomic, assign) uint64_t maxCapacity;
@property (nonatomic, assign) uint64_t currentCapacity;
@end

@interface JMMemInfo : NSObject
@property (nonatomic, assign) uint64_t total, used, free, active, inactive, wired, compressed, appMemory;
@property (nonatomic, assign) uint64_t swapTotal, swapUsed;
@property (nonatomic, assign) double pressure;   // 0..1
@end

@interface JMDiskInfo : NSObject
@property (nonatomic, assign) uint64_t total, used, free;
@property (nonatomic, assign) uint64_t readBps, writeBps;
@end

@interface JMNetInfo : NSObject
@property (nonatomic, assign) uint64_t wifiIn, wifiOut, wwanIn, wwanOut;
@property (nonatomic, assign) uint64_t wifiRxBps, wifiTxBps, wwanRxBps, wwanTxBps;
@property (nonatomic, assign) int tcpConnections;
@end

@interface JMSystemInfo : NSObject
@property (nonatomic, copy)   NSString *deviceModel;
@property (nonatomic, copy)   NSString *productType;
@property (nonatomic, copy)   NSString *systemVersion;
@property (nonatomic, copy)   NSString *kernelVersion;
@property (nonatomic, copy)   NSString *jailbreakType;   // rootless / roothide / rootful
@property (nonatomic, copy)   NSString *socName;
@property (nonatomic, assign) int cpuCores;
@property (nonatomic, assign) double load1, load5, load15;
@property (nonatomic, assign) uint64_t uptime;
@property (nonatomic, assign) double cpuTotalUsage;      // 0..100
@property (nonatomic, assign) int thermalState;          // 0 nominal 1 fair 2 serious 3 critical
@property (nonatomic, assign) double thermalLevel;       // 0..100 估算机身温度等级
@property (nonatomic, assign) NSUInteger crashCount;
@property (nonatomic, assign) NSUInteger appCount;
@property (nonatomic, assign) NSUInteger tweakCount;
@property (nonatomic, assign) NSUInteger procCount;
@property (nonatomic, strong) JMBatteryInfo *battery;
@property (nonatomic, strong) JMMemInfo *mem;
@property (nonatomic, strong) JMDiskInfo *disk;
@property (nonatomic, strong) JMNetInfo *net;
@end

NS_ASSUME_NONNULL_END
#import <Foundation/Foundation.h>
#import "JMModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface JMInventory : NSObject

/* 扫描所有已安装应用（含系统），合并进程占用 */
- (NSArray<JMAppInfo *> *)loadAppsWithProcs:(NSArray<JMProcInfo *> *)procs;

/* 读取 dpkg 数据库 + 磁盘实测，得到插件列表 */
- (NSArray<JMTweakInfo *> *)loadTweaks;

/* 崩溃日志条数 */
- (NSUInteger)crashCount;

@end

NS_ASSUME_NONNULL_END
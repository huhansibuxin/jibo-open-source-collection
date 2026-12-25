#import <Foundation/Foundation.h>
#import "JMModel.h"
#import "JMAudit.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - 越狱路径
@interface JMPaths : NSObject
+ (NSString *)jbRoot;
+ (NSString *)path:(NSString *)rel;
+ (NSString *)dpkgStatusPath;
+ (NSString *)dpkgInfoDir;
+ (NSArray<NSString *> *)tweakSearchDirs;
@end

typedef NS_ENUM(NSInteger, JMSortKey) {
    JMSortCPU = 0, JMSortMem, JMSortNet, JMSortDisk, JMSortHeat, JMSortPower, JMSortName
};

@interface JMCollector : NSObject

@property (nonatomic, strong, readonly) JMSystemInfo *system;
@property (nonatomic, strong, readonly) NSArray<JMAppInfo *> *apps;
@property (nonatomic, strong, readonly) NSArray<JMTweakInfo *> *tweaks;
@property (nonatomic, strong, readonly) NSArray<JMProcInfo *> *procs;
@property (nonatomic, assign) NSTimeInterval lastRefresh;

+ (instancetype)shared;

- (void)refreshAll;
- (void)refreshFast;
- (BOOL)isJailbroken;

- (NSArray<JMAppInfo *> *)appsSortedBy:(JMSortKey)key ascending:(BOOL)asc;
- (NSArray<JMAppInfo *> *)searchApps:(NSString *)kw;
- (void)killProcess:(int)pid;
- (NSString *)exportSummaryText;

@end

NS_ASSUME_NONNULL_END
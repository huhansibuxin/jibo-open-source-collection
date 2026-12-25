#import <UIKit/UIKit.h>
#import "JMTheme.h"
#import "JMAudit.h"

NS_ASSUME_NONNULL_BEGIN

@class JMCollector;

/* ---------- 概览 ---------- */
@interface JMOverviewVC : UIViewController
@end

/* ---------- 应用列表 ---------- */
@interface JMAppsVC : UIViewController
@property (nonatomic, strong) NSString *initialSort;   // cpu/mem/net/disk/heat/power/name
@end

/* ---------- 插件列表 ---------- */
@interface JMTweaksVC : UIViewController
@end

/* ---------- 扫描 / 异常 ---------- */
@interface JMScanVC : UIViewController
@property (nonatomic, copy, nullable) void (^onFinished)(JMScanReport *report);
@end

/* ---------- 保护 ---------- */
@interface JMProtectVC : UIViewController
@end

/* ---------- 应用详情 ---------- */
@interface JMAppDetailVC : UIViewController
- (instancetype)initWithApp:(JMAppInfo *)app collector:(JMCollector *)c;
@end

/* ---------- 根 TabBar ---------- */
@interface JMRootTBC : UITabBarController
@end

/* ---------- 系统页 ---------- */
@interface JMSystemVC : UIViewController
@end

NS_ASSUME_NONNULL_END
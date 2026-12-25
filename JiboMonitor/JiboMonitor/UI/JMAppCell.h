#import <UIKit/UIKit.h>
#import "JMTheme.h"
#import "JMAudit.h"
#import "JMCollector.h"

NS_ASSUME_NONNULL_BEGIN

@interface JMAppCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIImageView *badgeView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *subLabel;
@property (nonatomic, strong) UILabel *metricLabel;
@property (nonatomic, strong) UILabel *metricUnit;
@property (nonatomic, strong) JMBarView *bar;
@property (nonatomic, strong) UIView *dot;
@property (nonatomic, strong) UILabel *rankLabel;
@property (nonatomic, assign) BOOL showsProtectBadge;
- (void)configureWithApp:(JMAppInfo *)app sort:(JMSortKey)key rank:(NSInteger)rank;
- (void)configureWithAnomaly:(JMAnomaly *)a;
- (UIColor *)colorForSeverity:(JMSeverity)s;
- (void)setIcon:(nullable UIImage *)img fallback:(nullable NSString *)text color:(UIColor *)c;
@end

/* 排序名 / 颜色 / 数值，供各页面共用 */
NSString *JMSortTitle(JMSortKey k);
UIColor *JMSortColor(JMSortKey k);
JMSortKey JMSortFromString(NSString *s);
double JMAppMetric(JMAppInfo *a, JMSortKey k);
NSString *JMAppMetricText(JMAppInfo *a, JMSortKey k, NSString *_Nullable *_Nullable unitOut, double *_Nullable fracOut);

NS_ASSUME_NONNULL_END
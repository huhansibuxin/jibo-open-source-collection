#import "JMAppCell.h"
#import "JMCollector.h"
#import "JMAudit.h"

NSString *JMSortTitle(JMSortKey k) {
    switch (k) {
        case JMSortCPU:   return @"CPU";
        case JMSortMem:   return @"内存";
        case JMSortNet:   return @"流量";
        case JMSortDisk:  return @"存储";
        case JMSortHeat:  return @"发热";
        case JMSortPower: return @"耗电";
        default:          return @"名称";
    }
}
JMSortKey JMSortFromString(NSString *s) {
    if ([s isEqualToString:@"mem"])   return JMSortMem;
    if ([s isEqualToString:@"net"])   return JMSortNet;
    if ([s isEqualToString:@"disk"])  return JMSortDisk;
    if ([s isEqualToString:@"heat"])  return JMSortHeat;
    if ([s isEqualToString:@"power"]) return JMSortPower;
    if ([s isEqualToString:@"name"])  return JMSortName;
    return JMSortCPU;
}
UIColor *JMSortColor(JMSortKey k) {
    switch (k) {
        case JMSortCPU:   return [JMTheme accent];
        case JMSortMem:   return [JMTheme mem];
        case JMSortNet:   return [JMTheme net];
        case JMSortDisk:  return [JMTheme disk];
        case JMSortHeat:  return [JMTheme heat];
        case JMSortPower: return [JMTheme battery];
        default:          return [JMTheme ok];
    }
}
double JMAppMetric(JMAppInfo *a, JMSortKey k) {
    switch (k) {
        case JMSortCPU:   return a.proc.cpuPercent;
        case JMSortMem:   return (double)a.proc.memPhys;
        case JMSortNet:   return (double)a.netTotal;
        case JMSortDisk:  return (double)a.totalSize;
        case JMSortHeat:  return a.proc.heatScore;
        case JMSortPower: return a.proc.powerScore;
        default:          return 0;
    }
}
NSString *JMAppMetricText(JMAppInfo *a, JMSortKey k, NSString **unitOut, double *fracOut) {
    double f = 0;
    NSString *t = @"—", *u = @"";
    switch (k) {
        case JMSortCPU:
            t = a.isRunning ? [NSString stringWithFormat:@"%.1f", a.proc.cpuPercent] : @"0";
            u = @"%"; f = MIN(1.0, a.proc.cpuPercent / 100.0);
            break;
        case JMSortMem:
            t = a.isRunning ? [NSString stringWithFormat:@"%.0f", a.proc.memPhys / 1048576.0] : @"0";
            u = @"MB"; f = MIN(1.0, a.proc.memPhys / (1024.0 * 1024 * 1024));
            break;
        case JMSortNet:
            t = [JMFormat bytesShort:a.netTotal];
            u = @""; f = MIN(1.0, a.netTotal / (1024.0 * 1024 * 1024));
            break;
        case JMSortDisk:
            t = [JMFormat bytesShort:a.totalSize];
            u = @""; f = MIN(1.0, a.totalSize / (8.0 * 1024 * 1024 * 1024));
            break;
        case JMSortHeat:
            t = a.isRunning ? [NSString stringWithFormat:@"%.0f", a.proc.heatScore] : @"0";
            u = @"/100"; f = a.proc.heatScore / 100.0;
            break;
        case JMSortPower:
            t = a.isRunning ? [NSString stringWithFormat:@"%.0f", a.proc.powerScore] : @"0";
            u = @"/100"; f = a.proc.powerScore / 100.0;
            break;
        default:
            t = a.isRunning ? @"运行中" : @"未运行";
            u = @""; f = a.isRunning ? 1 : 0;
            break;
    }
    if (unitOut) *unitOut = u;
    if (fracOut) *fracOut = f;
    return t;
}

@implementation JMAppCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        UIView *bg = [UIView new];
        bg.backgroundColor = [JMTheme card];
        bg.layer.cornerRadius = 14;
        self.backgroundView = bg;

        _iconView = [UIImageView new];
        _iconView.layer.cornerRadius = 11;
        _iconView.clipsToBounds = YES;
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        [self.contentView addSubview:_iconView];

        _dot = [UIView new];
        _dot.layer.cornerRadius = 3.5;
        [self.contentView addSubview:_dot];

        _badgeView = [UIImageView new];
        _badgeView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:_badgeView];

        _nameLabel = [UILabel new];
        _nameLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
        _nameLabel.textColor = [JMTheme text];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_nameLabel];

        _subLabel = [UILabel new];
        _subLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightRegular];
        _subLabel.textColor = [JMTheme sub];
        _subLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [self.contentView addSubview:_subLabel];

        _metricLabel = [UILabel new];
        _metricLabel.font = [JMTheme font:17 weight:UIFontWeightBold];
        _metricLabel.textColor = [JMTheme text];
        _metricLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_metricLabel];

        _metricUnit = [UILabel new];
        _metricUnit.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium];
        _metricUnit.textColor = [JMTheme sub];
        _metricUnit.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_metricUnit];

        _bar = [JMBarView new];
        _bar.barHeight = 4;
        [self.contentView addSubview:_bar];

        _rankLabel = [UILabel new];
        _rankLabel.font = [JMTheme font:10 weight:UIFontWeightBold];
        _rankLabel.textColor = [JMTheme sub];
        _rankLabel.textAlignment = NSTextAlignmentCenter;
        [self.contentView addSubview:_rankLabel];
    }
    return self;
}

- (void)configureWithApp:(JMAppInfo *)app sort:(JMSortKey)key rank:(NSInteger)rank {
    _badgeView.image = nil;
    _rankLabel.text = rank > 0 ? [NSString stringWithFormat:@"%ld", (long)rank] : @"";
    [self setIcon:app.icon fallback:app.displayName color:[JMFormat colorForKey:app.bundleId]];
    _nameLabel.text = app.displayName;
    NSMutableArray *sb = [NSMutableArray array];
    [sb addObject:app.bundleId];
    [sb addObject:app.version.length ? [@"v" stringByAppendingString:app.version] : @"v?"];
    if (app.isSystem) [sb addObject:@"系统"];
    _subLabel.text = [sb componentsJoinedByString:@" · "];

    NSString *unit = nil; double frac = 0;
    NSString *v = JMAppMetricText(app, key, &unit, &frac);
    _metricLabel.text = v;
    _metricUnit.text = unit;
    UIColor *c = JMSortColor(key);
    _metricLabel.textColor = (key == JMSortCPU || key == JMSortHeat || key == JMSortPower)
        ? [JMTheme colorForPercent:frac * 100] : c;
    _bar.barColor = _metricLabel.textColor;
    _bar.progress = frac;
    _dot.backgroundColor = app.isRunning ? [JMTheme ok] : [[UIColor whiteColor] colorWithAlphaComponent:0.15];

    BOOL prot = [[JMProtector shared] isProtected:app.bundleId];
    _showsProtectBadge = prot;
    if (prot) {
        _badgeView.image = [UIImage systemImageNamed:@"lock.shield.fill"];
        _badgeView.tintColor = [JMTheme ok];
    }
    [self setNeedsLayout];
}

- (void)configureWithAnomaly:(JMAnomaly *)a {
    _badgeView.image = nil;
    _rankLabel.text = @"";
    [self setIcon:a.icon fallback:a.title color:[self colorForSeverity:a.severity]];
    _nameLabel.text = a.title;
    _subLabel.text = [NSString stringWithFormat:@"%@ · %@", a.metricText ?: @"", a.detail ?: @""];
    _metricLabel.text = a.severity == JMSeverityCritical ? @"严重" :
                        (a.severity == JMSeverityWarn ? @"警告" : @"提示");
    _metricLabel.textColor = [self colorForSeverity:a.severity];
    _metricUnit.text = @"";
    _bar.barColor = _metricLabel.textColor;
    _bar.progress = a.score / 100.0;
    _dot.backgroundColor = [self colorForSeverity:a.severity];
    _badgeView.image = [UIImage systemImageNamed:(a.killable ? @"bolt.circle.fill" : @"info.circle.fill")];
    _badgeView.tintColor = _metricLabel.textColor;
    [self setNeedsLayout];
}

- (UIColor *)colorForSeverity:(JMSeverity)s {
    if (s == JMSeverityCritical) return [JMTheme danger];
    if (s == JMSeverityWarn) return [JMTheme heat];
    return [JMTheme accent];
}

- (void)setIcon:(UIImage *)img fallback:(NSString *)text color:(UIColor *)c {
    if (img) {
        _iconView.image = JMAppIconImage(img, 44, 11);
    } else {
        _iconView.image = [JMFormat glyphIconForText:text color:c size:44];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat pad = 12, icon = 44, mw = 76;
    _iconView.frame = CGRectMake(pad, (b.size.height - icon) / 2, icon, icon);
    _dot.frame = CGRectMake(pad - 2, (b.size.height - 7) / 2, 7, 7);
    _dot.hidden = YES;
    CGFloat tx = CGRectGetMaxX(_iconView.frame) + 10;
    _rankLabel.frame = CGRectMake(tx, 0, 0, 0);
    _rankLabel.hidden = YES;
    _nameLabel.frame = CGRectMake(tx, b.size.height / 2 - 19, b.size.width - tx - mw - pad - 6, 18);
    _subLabel.frame = CGRectMake(tx, b.size.height / 2 + 1, b.size.width - tx - mw - pad - 6, 13);
    _bar.frame = CGRectMake(tx, b.size.height / 2 + 17, MIN(120, b.size.width - tx - pad - mw), 4);
    _metricLabel.frame = CGRectMake(b.size.width - pad - mw, b.size.height / 2 - 20, mw, 22);
    _metricUnit.frame = CGRectMake(b.size.width - pad - mw, b.size.height / 2 + 1, mw, 12);
    _badgeView.frame = CGRectMake(b.size.width - pad - 16, 8, 14, 14);
    if (!_badgeView.image) _badgeView.frame = CGRectZero;
}
@end


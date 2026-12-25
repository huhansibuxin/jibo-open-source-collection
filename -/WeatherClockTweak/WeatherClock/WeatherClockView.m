#import "WeatherClockView.h"
#import "WeatherClockPrefs.h"
#import "SpeedMonitor.h"
#import "BatteryInfo.h"
#import <sys/sysctl.h>
#import <math.h>

@interface WeatherClockView ()
@property (nonatomic, strong) UIStackView *mainStack;

@property (nonatomic, strong) UILabel *cityLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *lunarLabel;
@property (nonatomic, strong) UILabel *clockLabel;

// 天气区块
@property (nonatomic, strong) UIStackView *weatherContainer;
@property (nonatomic, strong) UILabel *weatherNowLabel;
@property (nonatomic, strong) UIStackView *forecastStack;
@property (nonatomic, strong) NSMutableArray<UILabel *> *forecastWeekLabels;
@property (nonatomic, strong) NSMutableArray<UILabel *> *forecastCondLabels;
@property (nonatomic, strong) NSMutableArray<UILabel *> *forecastTempLabels;
@property (nonatomic, strong) UILabel *dressLabel;
@property (nonatomic, strong) UILabel *holidayLabel;
@property (nonatomic, strong) UILabel *customHolidayLabel;

@property (nonatomic, strong) UIStackView *bottomStack;
@property (nonatomic, strong) UILabel *speedLabel;
@property (nonatomic, strong) UILabel *uptimeLabel;
@property (nonatomic, strong) UILabel *powerLabel;
@property (nonatomic, strong) UILabel *batteryLabel;
@property (nonatomic, strong) UILabel *cycleCountLabel;
@property (nonatomic, strong) UILabel *amperageLabel;
@property (nonatomic, strong) UIStackView *cycleRowStack;
@property (nonatomic, strong) UIStackView *powerRowStack;
@property (nonatomic, strong) UILabel *deviceModelLabel;
@property (nonatomic, strong) UILabel *updateLabel;

@property (nonatomic, strong) SpeedMonitor *speedMonitor;
@property (nonatomic, strong) NSTimer *ticker;
@property (nonatomic, strong, nullable) WCCurrentCondition *condition;
@property (nonatomic, strong) CAShapeLayer *arrowLayer;
@property (nonatomic, strong) NSMutableArray<UIView *> *dividers;
@property (nonatomic, strong) NSMutableArray<UIView *> *dividerOwners;
@property (nonatomic, strong) CAShapeLayer *borderLayer;
@property (nonatomic, assign) CGFloat borderPerimeter;
@property (nonatomic, strong) UIColor *textColor;
@end

@implementation WeatherClockView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self setupCard];
        [self setupSubviews];
    }
    return self;
}

- (void)setupCard {
    self.backgroundColor = [UIColor colorWithWhite:0.965 alpha:1];
    self.layer.cornerRadius = 24;
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOpacity = 0.16;
    self.layer.shadowRadius = 18;
    self.layer.shadowOffset = CGSizeMake(0, 8);

    self.arrowLayer = [CAShapeLayer layer];
    self.arrowLayer.fillColor = self.backgroundColor.CGColor;
    [self.layer addSublayer:self.arrowLayer];

    // 边框跑马灯层：圆角矩形描边，dash 段沿边框循环转动（开关控制显隐与动画）
    self.borderLayer = [CAShapeLayer layer];
    self.borderLayer.fillColor = [UIColor clearColor].CGColor;
    self.borderLayer.lineWidth = 2;
    self.borderLayer.lineJoin = kCALineJoinRound;
    self.borderLayer.hidden = YES;
    [self.layer addSublayer:self.borderLayer];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutArrow];
    [self layoutBorder];
}

- (void)layoutBorder {
    CGRect inset = CGRectInset(self.bounds, 1, 1);
    if (inset.size.width <= 0 || inset.size.height <= 0) return;
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:inset cornerRadius:23];
    self.borderLayer.path = p.CGPath;
    self.borderPerimeter = 2 * (inset.size.width + inset.size.height);
    NSString *style = [WCPPrefs stringForKey:kWCBorderStyle default:@"marquee"];
    if ([style isEqualToString:@"flash"]) {
        // 爆闪：整条四边实线，不使用虚线分段
        self.borderLayer.lineDashPattern = nil;
    } else {
        CGFloat arc = self.borderPerimeter * 0.25;
        self.borderLayer.lineDashPattern = @[@(arc), @(self.borderPerimeter - arc)];
    }
}

- (void)layoutArrow {
    // 三角在卡片顶部、偏左对准状态栏时间
    CGFloat cx = self.bounds.size.width / 2.0 - 26;
    CGFloat aw = 16;
    CGFloat ah = 10;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(cx, -ah)];
    [p addLineToPoint:CGPointMake(cx - aw / 2, 0)];
    [p addLineToPoint:CGPointMake(cx + aw / 2, 0)];
    [p closePath];
    self.arrowLayer.path = p.CGPath;
}

- (UILabel *)makeLabel {
    UILabel *l = [[UILabel alloc] init];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    // 单行标签随宽度自动缩小字号，避免不同机型/系统大字体下显示不全
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.7;
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    return l;
}

- (UIStackView *)columnStack {
    UIStackView *s = [[UIStackView alloc] init];
    s.axis = UILayoutConstraintAxisVertical;
    s.alignment = UIStackViewAlignmentFill;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}

/// 一行两列：两列等宽、各自居中，中间留出固定间隔
- (UIStackView *)pairRowWithLeft:(UILabel *)left right:(UILabel *)right {
    UIStackView *s = [[UIStackView alloc] init];
    s.axis = UILayoutConstraintAxisHorizontal;
    s.alignment = UIStackViewAlignmentCenter;
    s.distribution = UIStackViewDistributionFillEqually;
    s.spacing = 12;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [s addArrangedSubview:left];
    [s addArrangedSubview:right];
    return s;
}

- (void)setupSubviews {
    self.mainStack = [self columnStack];
    self.mainStack.spacing = 7;
    self.mainStack.alignment = UIStackViewAlignmentCenter;
    [self addSubview:self.mainStack];

    UILayoutGuide *g = self.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.mainStack.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [self.mainStack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:14],
        [self.mainStack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14],
        [self.mainStack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10],
    ]];

    // 城市名称（日期上方，可留空）
    self.cityLabel = [self makeLabel];
    self.cityLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.cityLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    self.cityLabel.textAlignment = NSTextAlignmentCenter;
    self.cityLabel.adjustsFontSizeToFitWidth = NO;
    [self.mainStack addArrangedSubview:self.cityLabel];

    // 日期
    self.dateLabel = [self makeLabel];
    self.dateLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.dateLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    self.dateLabel.textAlignment = NSTextAlignmentCenter;
    self.dateLabel.numberOfLines = 0;
    self.dateLabel.adjustsFontSizeToFitWidth = NO;
    [self.mainStack addArrangedSubview:self.dateLabel];

    // 农历日期（公历日期下方一行）
    self.lunarLabel = [self makeLabel];
    self.lunarLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.lunarLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    self.lunarLabel.textAlignment = NSTextAlignmentCenter;
    self.lunarLabel.adjustsFontSizeToFitWidth = NO;
    [self.mainStack addArrangedSubview:self.lunarLabel];

    // 时钟
    self.clockLabel = [self makeLabel];
    self.clockLabel.font = [UIFont systemFontOfSize:28 weight:UIFontWeightHeavy];
    self.clockLabel.textColor = [UIColor colorWithWhite:0.1 alpha:1];
    self.clockLabel.textAlignment = NSTextAlignmentCenter;
    self.clockLabel.minimumScaleFactor = 0.62;
    [self.mainStack addArrangedSubview:self.clockLabel];

    // 天气区块
    [self setupWeatherBlock];

    // 节假日倒计时（单独一行）
    self.holidayLabel = [self makeLabel];
    self.holidayLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.holidayLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.holidayLabel.textAlignment = NSTextAlignmentCenter;
    self.holidayLabel.numberOfLines = 0;
    [self.mainStack addArrangedSubview:self.holidayLabel];

    // 自定义节日/纪念日倒计时（单独一行）
    self.customHolidayLabel = [self makeLabel];
    self.customHolidayLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.customHolidayLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.customHolidayLabel.textAlignment = NSTextAlignmentCenter;
    self.customHolidayLabel.numberOfLines = 0;
    [self.mainStack addArrangedSubview:self.customHolidayLabel];

    // 网速（单独一行）
    self.speedLabel = [self makeLabel];
    self.speedLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.speedLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.speedLabel.textAlignment = NSTextAlignmentCenter;
    [self.mainStack addArrangedSubview:self.speedLabel];

    // 循环次数 / 充电电流（同一行，两列居中，中间隔开）
    self.cycleCountLabel = [self makeLabel];
    self.cycleCountLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.cycleCountLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.cycleCountLabel.textAlignment = NSTextAlignmentCenter;

    self.amperageLabel = [self makeLabel];
    self.amperageLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.amperageLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.amperageLabel.textAlignment = NSTextAlignmentCenter;

    self.cycleRowStack = [self pairRowWithLeft:self.cycleCountLabel right:self.amperageLabel];
    [self.mainStack addArrangedSubview:self.cycleRowStack];

    // 充电功率 / 手机温度（同一行，两列居中，中间隔开）
    self.powerLabel = [self makeLabel];
    self.powerLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.powerLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.powerLabel.textAlignment = NSTextAlignmentCenter;

    self.batteryLabel = [self makeLabel];
    self.batteryLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.batteryLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.batteryLabel.textAlignment = NSTextAlignmentCenter;

    self.powerRowStack = [self pairRowWithLeft:self.powerLabel right:self.batteryLabel];
    [self.mainStack addArrangedSubview:self.powerRowStack];

    // 底部行：开机时长靠左、更新时间靠右
    self.bottomStack = [[UIStackView alloc] init];
    self.bottomStack.axis = UILayoutConstraintAxisHorizontal;
    self.bottomStack.alignment = UIStackViewAlignmentCenter;
    self.bottomStack.distribution = UIStackViewDistributionFill;
    self.bottomStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.mainStack addArrangedSubview:self.bottomStack];

    self.uptimeLabel = [self makeLabel];
    self.uptimeLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.uptimeLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.uptimeLabel.textAlignment = NSTextAlignmentLeft;
    [self.bottomStack addArrangedSubview:self.uptimeLabel];

    UIView *spacer = [UIView new];
    spacer.translatesAutoresizingMaskIntoConstraints = NO;
    [spacer setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.bottomStack addArrangedSubview:spacer];

    self.updateLabel = [self makeLabel];
    self.updateLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    self.updateLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1];
    self.updateLabel.textAlignment = NSTextAlignmentRight;
    [self.bottomStack addArrangedSubview:self.updateLabel];

    // 机型 · 系统版本：置于卡片最下方，合并成一行居中（留空不显示）
    self.deviceModelLabel = [self makeLabel];
    self.deviceModelLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.deviceModelLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.deviceModelLabel.textAlignment = NSTextAlignmentCenter;
    [self.mainStack addArrangedSubview:self.deviceModelLabel];

    [self setupDividers];
    [self applyConstraints];
}

- (void)setupWeatherBlock {
    self.forecastWeekLabels = [NSMutableArray array];
    self.forecastCondLabels = [NSMutableArray array];
    self.forecastTempLabels = [NSMutableArray array];

    self.weatherContainer = [self columnStack];
    self.weatherContainer.spacing = 5;

    self.weatherNowLabel = [self makeLabel];
    self.weatherNowLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.weatherNowLabel.textColor = [UIColor colorWithWhite:0.25 alpha:1];
    self.weatherNowLabel.textAlignment = NSTextAlignmentCenter;
    [self.weatherContainer addArrangedSubview:self.weatherNowLabel];

    self.forecastStack = [[UIStackView alloc] init];
    self.forecastStack.axis = UILayoutConstraintAxisHorizontal;
    self.forecastStack.distribution = UIStackViewDistributionFillEqually;
    self.forecastStack.alignment = UIStackViewAlignmentCenter;
    self.forecastStack.spacing = 6;
    self.forecastStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.forecastStack addArrangedSubview:[self makeDayColumn]];
    [self.forecastStack addArrangedSubview:[self makeDayColumn]];
    [self.forecastStack addArrangedSubview:[self makeDayColumn]];
    [self.weatherContainer addArrangedSubview:self.forecastStack];

    self.dressLabel = [self makeLabel];
    self.dressLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    self.dressLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    self.dressLabel.textAlignment = NSTextAlignmentCenter;
    self.dressLabel.numberOfLines = 0;
    self.dressLabel.adjustsFontSizeToFitWidth = NO;
    [self.weatherContainer addArrangedSubview:self.dressLabel];

    [self.mainStack addArrangedSubview:self.weatherContainer];
}

- (UIView *)makeDayColumn {
    UIStackView *col = [self columnStack];
    col.spacing = 2;

    UILabel *week = [self makeLabel];
    week.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    week.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    week.textAlignment = NSTextAlignmentCenter;
    [col addArrangedSubview:week];

    UILabel *cond = [self makeLabel];
    cond.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    cond.textColor = [UIColor colorWithWhite:0.2 alpha:1];
    cond.textAlignment = NSTextAlignmentCenter;
    [col addArrangedSubview:cond];

    UILabel *temp = [self makeLabel];
    temp.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    temp.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    temp.textAlignment = NSTextAlignmentCenter;
    [col addArrangedSubview:temp];

    [self.forecastWeekLabels addObject:week];
    [self.forecastCondLabels addObject:cond];
    [self.forecastTempLabels addObject:temp];
    return col;
}

- (void)applyThemeColors {
    BOOL custom = [WCPPrefs boolForKey:kWCCustomColor default:NO];
    UIColor *defaultBg = [UIColor colorWithWhite:0.965 alpha:1];
    UIColor *defaultTxt = [UIColor colorWithWhite:0.1 alpha:1];
    UIColor *bg = defaultBg;
    UIColor *txt = defaultTxt;
    if (custom) {
        bg = [self wc_colorFromHex:[WCPPrefs stringForKey:kWCCardBgColor default:@""] default:defaultBg];
        txt = [self wc_colorFromHex:[WCPPrefs stringForKey:kWCCardTextColor default:@""] default:defaultTxt];
    }
    self.backgroundColor = [bg colorWithAlphaComponent:[self bgAlpha]];
    self.arrowLayer.fillColor = self.backgroundColor.CGColor;
    self.textColor = txt;

    self.clockLabel.textColor = txt;
    self.weatherNowLabel.textColor = txt;

    UIColor *sub = [txt colorWithAlphaComponent:0.7];
    UIColor *weak = [txt colorWithAlphaComponent:0.55];
    self.dateLabel.textColor = sub;
    self.cityLabel.textColor = weak;
    self.lunarLabel.textColor = weak;
    self.speedLabel.textColor = sub;
    self.holidayLabel.textColor = sub;
    self.customHolidayLabel.textColor = sub;
    self.powerLabel.textColor = sub;
    self.batteryLabel.textColor = sub;
    self.cycleCountLabel.textColor = sub;
    self.amperageLabel.textColor = sub;
    self.deviceModelLabel.textColor = sub;
    self.uptimeLabel.textColor = sub;
    self.updateLabel.textColor = weak;
    self.dressLabel.textColor = weak;
    for (UILabel *l in self.forecastWeekLabels) l.textColor = weak;
    for (UILabel *l in self.forecastCondLabels) l.textColor = txt;
    for (UILabel *l in self.forecastTempLabels) l.textColor = sub;
    for (UIView *d in self.dividers) d.backgroundColor = weak;
}

/// 解析 #RGB / #RRGGBB hex 颜色，失败回退默认色
- (UIColor *)wc_colorFromHex:(NSString *)hex default:(UIColor *)def {
    if (!hex.length) return def;
    NSScanner *sc = [NSScanner scannerWithString:hex];
    [sc scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@"#"] intoString:nil];
    unsigned int rgb = 0;
    if (![sc scanHexInt:&rgb]) return def;
    CGFloat r = ((rgb >> 16) & 0xff) / 255.0;
    CGFloat g = ((rgb >> 8) & 0xff) / 255.0;
    CGFloat b = (rgb & 0xff) / 255.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:1];
}

/// 背景透明度：滑块 0-100（百分比），回主线程数值区间并换算为 0~1
- (CGFloat)bgAlpha {
    NSNumber *n = [[WCPPrefs defaults] objectForKey:kWCCardBgAlpha];
    double v = n ? n.doubleValue : 100.0;
    if (v < 0) v = 0;
    if (v > 100) v = 100;
    return v / 100.0;
}

- (void)applyConstraints {
    // 底部行撑满卡片宽度：开机靠左、更新靠右
    [self.bottomStack.leadingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.leadingAnchor].active = YES;
    [self.bottomStack.trailingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.trailingAnchor].active = YES;
}

/// 为主 stack 每个可见行的底部生成一条分隔横线（开关控制显隐）
- (void)setupDividers {
    self.dividers = [NSMutableArray array];
    self.dividerOwners = [NSMutableArray array];
    NSArray<UIView *> *subs = self.mainStack.arrangedSubviews;
    for (NSInteger i = 0; i < (NSInteger)subs.count - 1; i++) {
        UIView *v = subs[i];
        UIView *d = [UIView new];
        d.translatesAutoresizingMaskIntoConstraints = NO;
        d.backgroundColor = [UIColor colorWithWhite:0.85 alpha:1];
        [self addSubview:d];
        [NSLayoutConstraint activateConstraints:@[
            [d.leadingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.leadingAnchor],
            [d.trailingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.trailingAnchor],
            [d.bottomAnchor constraintEqualToAnchor:v.bottomAnchor],
            [d.heightAnchor constraintEqualToConstant:0.5],
        ]];
        [self.dividers addObject:d];
        [self.dividerOwners addObject:v];
    }
}

/// 边框特效：样式爆闪/跑马灯可选；颜色七彩循环或自定义；开关控制显隐
- (void)applyBorderEffect {
    BOOL on = [WCPPrefs boolForKey:kWCBorderEffect default:NO];
    if (!on) {
        self.borderLayer.hidden = YES;
        [self.borderLayer removeAllAnimations];
        return;
    }
    NSString *style = [WCPPrefs stringForKey:kWCBorderStyle default:@"marquee"];
    NSString *colorMode = [WCPPrefs stringForKey:kWCBorderColorMode default:@"rainbow"];
    BOOL rainbow = [colorMode isEqualToString:@"rainbow"];

    if (!rainbow) {
        NSString *hex = [WCPPrefs stringForKey:kWCBorderColor default:@""];
        UIColor *border = [self wc_colorFromHex:hex default:self.textColor];
        self.borderLayer.strokeColor = border.CGColor;
    } else {
        self.borderLayer.strokeColor = [UIColor colorWithRed:1.0 green:0.231 blue:0.188 alpha:1.0].CGColor;
    }
    self.borderLayer.hidden = NO;
    [self.borderLayer removeAllAnimations];

    if ([style isEqualToString:@"flash"]) {
        // 爆闪：整条四边实线，整体同步一亮一灭（不做分段虚线）
        self.borderLayer.lineDashPattern = nil;
        self.borderLayer.opacity = 1.0;
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @1.0;
        a.toValue = @0.2;
        a.duration = 0.55;
        a.repeatCount = INFINITY;
        a.autoreverses = YES;
        [self.borderLayer addAnimation:a forKey:@"borderFlash"];
    } else {
        // 跑马灯：dash 段沿边框循环转圈
        CGFloat arc = self.borderPerimeter * 0.25;
        self.borderLayer.lineDashPattern = @[@(arc), @(self.borderPerimeter - arc)];
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"lineDashPhase"];
        anim.fromValue = @0;
        anim.toValue = @(-self.borderPerimeter);
        anim.duration = 2.4;
        anim.repeatCount = INFINITY;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [self.borderLayer addAnimation:anim forKey:@"borderSpin"];
    }

    // 七彩：边框颜色按红橙黄绿青蓝紫循环
    if (rainbow) {
        NSArray *rainbowHex = @[@"FF3B30", @"FF9500", @"FFCC00", @"34C759", @"5AC8FA", @"007AFF", @"AF52DE"];
        NSMutableArray *colors = [NSMutableArray array];
        for (NSString *h in rainbowHex) {
            UIColor *c = [self wc_colorFromHex:h default:self.textColor];
            [colors addObject:(id)c.CGColor];
        }
        CAKeyframeAnimation *ca = [CAKeyframeAnimation animationWithKeyPath:@"strokeColor"];
        ca.values = colors;
        ca.duration = 4.0;
        ca.repeatCount = INFINITY;
        [self.borderLayer addAnimation:ca forKey:@"borderRainbow"];
    }
}

#pragma mark - 数据刷新

- (void)setCurrentCondition:(WCCurrentCondition *)condition {
    _condition = condition;
    [self refreshPreferences];
}

- (void)refreshWeather {
    WCCurrentCondition *c = self.condition;
    if (!c) {
        self.weatherNowLabel.text = @"天气获取中…";
        self.forecastStack.hidden = YES;
        self.dressLabel.hidden = YES;
        return;
    }

    BOOL valid = c.conditionText.length && ![c.conditionText isEqualToString:@"--"];
    if (valid) {
        self.weatherNowLabel.text = [NSString stringWithFormat:@"%@  %ld°  体感%ld°  %@",
                                     c.locationName, (long)c.tempC, (long)c.feelsLikeC, c.conditionText];
    } else {
        self.weatherNowLabel.text = @"天气暂不可用";
    }

    NSArray<WCDayForecast *> *days = c.forecasts;
    BOOL showForecast = [WCPPrefs boolForKey:kWCShowForecast default:YES];
    self.forecastStack.hidden = !showForecast || (days.count == 0);
    NSArray *dayPrefix = @[@"今天", @"明天", @"后天"];
    for (NSInteger i = 0; i < self.forecastWeekLabels.count; i++) {
        UILabel *week = self.forecastWeekLabels[i];
        UILabel *cond = self.forecastCondLabels[i];
        UILabel *temp = self.forecastTempLabels[i];
        if (i < days.count) {
            WCDayForecast *d = days[i];
            week.hidden = NO; cond.hidden = NO; temp.hidden = NO;
            week.text = i < dayPrefix.count ? dayPrefix[i] : d.weekday;
            cond.text = d.conditionText;
            temp.text = [NSString stringWithFormat:@"%ld~%ld°", (long)d.lowC, (long)d.highC];
        } else {
            week.hidden = YES; cond.hidden = YES; temp.hidden = YES;
        }
    }

    self.dressLabel.hidden = (c.dressTip.length == 0);
    self.dressLabel.text = c.dressTip;
}

- (void)refreshPreferences {
    [self applyThemeColors];
    BOOL showSeconds = [WCPPrefs boolForKey:kWCShowSeconds default:YES];
    BOOL showSpeed = [WCPPrefs boolForKey:kWCShowSpeed default:YES];
    BOOL showUptime = [WCPPrefs boolForKey:kWCShowUptime default:YES];
    BOOL showPower = [WCPPrefs boolForKey:kWCShowPower default:YES];
    BOOL showBattery = [WCPPrefs boolForKey:kWCShowBattery default:YES];
    BOOL showCycle = [WCPPrefs boolForKey:kWCShowCycleCount default:NO];
    BOOL showAmperage = [WCPPrefs boolForKey:kWCShowAmperage default:NO];

    NSString *city = [WCPPrefs stringForKey:kWCCityName default:@""];
    self.cityLabel.text = city;
    self.cityLabel.hidden = (city.length == 0);

    BOOL showLunar = [WCPPrefs boolForKey:kWCShowLunar default:YES];
    self.lunarLabel.hidden = !showLunar;

    [self refreshClockWithSeconds:showSeconds];

    // 天气区块：开关开启且填了天气城市才显示
    BOOL showWeather = [WCPPrefs boolForKey:kWCShowWeather default:NO];
    NSString *wCity = [[WCPPrefs stringForKey:kWCWeatherCity default:@""]
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL weatherOn = showWeather && (wCity.length > 0);
    self.weatherContainer.hidden = !weatherOn;
    if (weatherOn) [self refreshWeather];

    self.speedLabel.hidden = !showSpeed;
    self.uptimeLabel.hidden = !showUptime;
    self.powerLabel.hidden = !showPower;
    self.batteryLabel.hidden = !showBattery;
    self.cycleCountLabel.hidden = !showCycle;
    self.amperageLabel.hidden = !showAmperage;
    // 两列都关闭时整行收起，避免留下空行与多余分隔线
    self.powerRowStack.hidden = (!showPower && !showBattery);
    self.cycleRowStack.hidden = (!showCycle && !showAmperage);

    // 设备信息：手填，合并成「机型 · 系统版本」一行；只填一项时不带分隔点，全空则整行收起
    NSString *model = [[WCPPrefs stringForKey:kWCDeviceModel default:@""]
                        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *iosVer = [[WCPPrefs stringForKey:kWCDeviceiOS default:@""]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *deviceText = nil;
    if (model.length && iosVer.length) deviceText = [NSString stringWithFormat:@"%@ · %@", model, iosVer];
    else if (model.length) deviceText = model;
    else if (iosVer.length) deviceText = iosVer;
    self.deviceModelLabel.text = deviceText ?: @"";
    self.deviceModelLabel.hidden = (deviceText.length == 0);

    BOOL showHoliday = [WCPPrefs boolForKey:kWCShowHoliday default:YES];
    if (showHoliday) {
        NSString *ht = [self holidayCountdownText];
        self.holidayLabel.text = ht;
        self.holidayLabel.hidden = (ht.length == 0);
    } else {
        self.holidayLabel.hidden = YES;
    }

    BOOL showCustom = [WCPPrefs boolForKey:kWCShowCustomHoliday default:NO];
    if (showCustom) {
        NSString *ct = [self customHolidayText];
        self.customHolidayLabel.text = ct;
        self.customHolidayLabel.hidden = (ct.length == 0);
    } else {
        self.customHolidayLabel.hidden = YES;
    }

    self.uptimeLabel.text = [self uptimeText];
    self.powerLabel.text = [self powerText];
    self.batteryLabel.text = [self batteryText];
    self.cycleCountLabel.text = [self cycleCountText];
    self.amperageLabel.text = [self amperageText];

    // 分隔线：总开关开启，且所属行未隐藏时才显示
    BOOL showDivider = [WCPPrefs boolForKey:kWCShowDivider default:NO];
    for (NSInteger i = 0; i < (NSInteger)self.dividers.count; i++) {
        UIView *owner = self.dividerOwners[i];
        self.dividers[i].hidden = !showDivider || owner.hidden;
    }

    [self applyBorderEffect];
    [self setNeedsLayout];
}

#pragma mark - 时钟

- (void)refreshClockWithSeconds:(BOOL)showSeconds {
    // 时钟/更新时间用 en_US_POSIX  locale，强制 24 小时制、阿拉伯数字，不受系统 12/24 小时制与本地化影响
    NSLocale *posix = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];

    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = posix;
    f.dateFormat = showSeconds ? @"HH:mm:ss" : @"HH:mm";
    self.clockLabel.text = [f stringFromDate:[NSDate date]];

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"zh_CN"];
    df.dateFormat = @"yyyy年M月d日 EEEE";
    self.dateLabel.text = [df stringFromDate:[NSDate date]];
    self.lunarLabel.text = [self lunarTextForDate:[NSDate date]];

    NSDateFormatter *uf = [[NSDateFormatter alloc] init];
    uf.locale = posix;
    uf.dateFormat = @"HH:mm";
    self.updateLabel.text = [NSString stringWithFormat:@"%@ 更新", [uf stringFromDate:[NSDate date]]];
}

/// 1–30 转中文数字（一~三十）
static NSString *wc_cnNum(NSInteger n) {
    NSArray<NSString *> *d = @[@"一",@"二",@"三",@"四",@"五",@"六",@"七",@"八",@"九"];
    if (n < 1) return @"";
    if (n <= 9) return d[n - 1];
    if (n == 10) return @"十";
    if (n < 20) return [NSString stringWithFormat:@"十%@", d[n - 11]];
    if (n == 20) return @"二十";
    if (n < 30) return [NSString stringWithFormat:@"二十%@", d[n - 21]];
    return @"三十";
}

/// 农历年月日：去掉「农历」前缀，月日改中文数字（如「癸卯年 十月二十二」）
- (NSString *)lunarTextForDate:(NSDate *)date {
    NSCalendar *lunar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierChinese];
    NSDateComponents *c = [lunar components:NSCalendarUnitMonth | NSCalendarUnitDay fromDate:date];
    NSString *mo = [NSString stringWithFormat:@"%@月", wc_cnNum(c.month)];
    NSString *da = wc_cnNum(c.day);

    NSInteger gYear = [[NSCalendar currentCalendar] components:NSCalendarUnitYear fromDate:date].year;
    NSArray<NSString *> *tg = @[@"甲", @"乙", @"丙", @"丁", @"戊", @"己", @"庚", @"辛", @"壬", @"癸"];
    NSArray<NSString *> *dz = @[@"子", @"丑", @"寅", @"卯", @"辰", @"巳", @"午", @"未", @"申", @"酉", @"戌", @"亥"];
    NSString *gz = [NSString stringWithFormat:@"%@%@", tg[(gYear - 4) % 10], dz[(gYear - 4) % 12]];
    return [NSString stringWithFormat:@"%@年 %@%@", gz, mo, da];
}

- (void)startTicker {
    [self stopTicker];
    __weak typeof(self) weakSelf = self;
    self.ticker = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES
                                                block:^(NSTimer * _Nonnull t) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s refreshClockWithSeconds:[WCPPrefs boolForKey:kWCShowSeconds default:YES]];
        s.uptimeLabel.text = [s uptimeText];
        if (!s.powerLabel.hidden) s.powerLabel.text = [s powerText];
        if (!s.batteryLabel.hidden) s.batteryLabel.text = [s batteryText];
        if (!s.cycleCountLabel.hidden) s.cycleCountLabel.text = [s cycleCountText];
        if (!s.amperageLabel.hidden) s.amperageLabel.text = [s amperageText];
    }];
    [self refreshClockWithSeconds:[WCPPrefs boolForKey:kWCShowSeconds default:YES]];
    [self startSpeedMonitor];
    [self fetchWeather];
}

- (void)fetchWeather {
    BOOL showWeather = [WCPPrefs boolForKey:kWCShowWeather default:NO];
    NSString *wCity = [[WCPPrefs stringForKey:kWCWeatherCity default:@""]
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!showWeather || wCity.length == 0) {
        self.condition = nil;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[WeatherManager shared] requestLocationAndWeather:^(WCCurrentCondition *c, NSError *e) {
        weakSelf.condition = c;
        [weakSelf refreshPreferences];
    }];
}

- (void)stopTicker {
    [self.ticker invalidate];
    self.ticker = nil;
    [self stopSpeedMonitor];
}

#pragma mark - 网速监控

- (void)startSpeedMonitor {
    if (![WCPPrefs boolForKey:kWCShowSpeed default:YES]) return;
    if (!self.speedMonitor) {
        self.speedMonitor = [[SpeedMonitor alloc] init];
        __weak typeof(self) weakSelf = self;
        self.speedMonitor.onUpdate = ^(NSString *up, NSString *down) {
            weakSelf.speedLabel.text = [NSString stringWithFormat:@"↑%@ ↓%@", up, down];
        };
    }
    [self.speedMonitor start];
}

- (void)stopSpeedMonitor {
    [self.speedMonitor stop];
}

#pragma mark - 节假日倒计时

/// 本地内置法定节日（公历日期；农历节日按当年公历日期写入），返回未来最近 3 个节日及剩余天数
- (NSString *)holidayCountdownText {
    NSArray<NSDictionary *> *holidays = @[
        @{@"name": @"元旦",     @"y": @2027, @"m": @1,  @"d": @1},
        @{@"name": @"春节",     @"y": @2027, @"m": @2,  @"d": @6},
        @{@"name": @"清明",     @"y": @2027, @"m": @4,  @"d": @5},
        @{@"name": @"劳动节",   @"y": @2027, @"m": @5,  @"d": @1},
        @{@"name": @"端午",     @"y": @2027, @"m": @6,  @"d": @9},
        @{@"name": @"中秋",     @"y": @2027, @"m": @9,  @"d": @15},
        @{@"name": @"国庆",     @"y": @2027, @"m": @10, @"d": @1},
    ];

    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *todayComp = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate date]];
    NSDate *today = [cal dateFromComponents:todayComp];

    NSInteger maxCount = [[WCPPrefs stringForKey:kWCHolidayCount default:@"3"] integerValue];
    maxCount = MAX(1, MIN(3, maxCount));

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSDictionary *h in holidays) {
        NSDateComponents *comp = [[NSDateComponents alloc] init];
        comp.year = [h[@"y"] integerValue];
        comp.month = [h[@"m"] integerValue];
        comp.day = [h[@"d"] integerValue];
        NSDate *hd = [cal dateFromComponents:comp];
        if (!hd) continue;
        NSInteger days = [cal components:NSCalendarUnitDay fromDate:today toDate:hd options:0].day;
        if (days < 0) continue;
        if (days == 0) {
            [parts addObject:[NSString stringWithFormat:@"%@ 今天", h[@"name"]]];
        } else {
            [parts addObject:[NSString stringWithFormat:@"%@ %ld 天", h[@"name"], (long)days]];
        }
        if (parts.count >= maxCount) break;
    }
    return [parts componentsJoinedByString:@" · "];
}

/// 自定义节日/纪念日倒计时：名称 + 日期；日期已过或格式不正确则返回空串（隐藏该行）
- (NSString *)customHolidayText {
    NSString *name = [[WCPPrefs stringForKey:kWCCustomHolidayName default:@""]
                      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *dateStr = [[WCPPrefs stringForKey:kWCCustomHolidayDate default:@""]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length == 0 || dateStr.length == 0) return @"";

    NSDate *target = [self parseHolidayDate:dateStr];
    if (!target) return @"";

    NSCalendar *cal = [NSCalendar currentCalendar];
    target = [cal startOfDayForDate:target];
    NSDate *today = [cal startOfDayForDate:[NSDate date]];
    NSInteger days = [cal components:NSCalendarUnitDay fromDate:today toDate:target options:0].day;
    if (days < 0) return @"";

    if (days == 0) return [NSString stringWithFormat:@"%@ · 今天", name];
    return [NSString stringWithFormat:@"%@ · 还剩 %ld 天", name, (long)days];
}

/// 解析 YYYY-MM-DD / YYYY/M/d / YYYY.M.d 等常见写法
- (NSDate *)parseHolidayDate:(NSString *)text {
    NSArray<NSString *> *formats = @[@"yyyy-MM-dd", @"yyyy-M-d", @"yyyy/M/d", @"yyyy/M", @"yyyy.M.d"];
    NSLocale *posix = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    for (NSString *fmt in formats) {
        NSDateFormatter *f = [[NSDateFormatter alloc] init];
        f.locale = posix;
        f.timeZone = [NSTimeZone localTimeZone];
        f.dateFormat = fmt;
        NSDate *d = [f dateFromString:text];
        if (d) return d;
    }
    return nil;
}

#pragma mark - 开机时长

- (NSString *)uptimeText {
    struct timeval boottime;
    size_t len = sizeof(boottime);
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    if (sysctl(mib, 2, &boottime, &len, NULL, 0) != 0) {
        return @"开机 --";
    }
    NSTimeInterval up = [[NSDate date] timeIntervalSince1970] - boottime.tv_sec;
    if (up < 0) up = 0;
    long days  = (long)(up / 86400);
    long hours = (long)(up / 3600) % 24;
    long mins  = (long)(up / 60) % 60;
    if (days > 0) {
        return [NSString stringWithFormat:@"开机 %ld天%ld时", days, hours];
    }
    return [NSString stringWithFormat:@"开机 %ld时%ld分", hours, mins];
}

#pragma mark - 充电功率 / 电池温度（IOKit）

- (NSString *)powerText {
    double w = [BatteryInfo shared].chargingPowerW;
    if (isnan(w)) return @"充电功率：-- W";
    return [NSString stringWithFormat:@"充电功率：%.1f W", w];
}

- (NSString *)batteryText {
    double t = [BatteryInfo shared].temperatureCelsius;
    if (isnan(t)) return @"手机温度：--°";
    return [NSString stringWithFormat:@"手机温度：%.1f°", t];
}

- (NSString *)cycleCountText {
    NSInteger c = [BatteryInfo shared].cycleCount;
    if (c < 0) return @"循环次数：--";
    return [NSString stringWithFormat:@"循环次数：%ld 次", (long)c];
}

- (NSString *)amperageText {
    double ma = [BatteryInfo shared].amperageMA;
    if (isnan(ma)) return @"充电电流：--";
    return [NSString stringWithFormat:@"充电电流：%.0f mA", ma];
}

- (void)dealloc {
    [self stopTicker];
}

@end

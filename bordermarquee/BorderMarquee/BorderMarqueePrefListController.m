#import "BorderMarqueePrefListController.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

static NSUserDefaults *BMPrefsSuite(void) {
    return [[NSUserDefaults alloc] initWithSuiteName:@"com.jiboteng.bordermarquee"];
}

static UIColor *BMPreviewColor(NSInteger index) {
    CGFloat r = 0.15, g = 0.75, b = 1.00;
    switch (index) {
        case 1: r = 0.95; g = 0.20; b = 0.25; break;
        case 2: r = 1.00; g = 0.55; b = 0.10; break;
        case 3: r = 1.00; g = 0.85; b = 0.15; break;
        case 4: r = 0.20; g = 0.85; b = 0.35; break;
        case 5: r = 0.20; g = 0.55; b = 1.00; break;
        case 6: r = 0.65; g = 0.30; b = 0.95; break;
        case 7: r = 0.98; g = 0.45; b = 0.75; break;
        case 8: r = 0.10; g = 0.90; b = 0.80; break;
        case 9: r = 0.95; g = 0.95; b = 0.95; break;
        case 10: r = 0.90; g = 0.15; b = 0.55; break;
        default: break;
    }
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0];
}

/// 预览用的刘海凹口轮廓（几何与 SpringBoard 侧一致，但这里是独立实现，不引用 dylib 符号）
static UIBezierPath *BMPreviewNotchPath(CGRect R, CGFloat r, CGFloat nw, CGFloat d) {
    if (nw < 2.0 || d <= 0.0) {
        return [UIBezierPath bezierPathWithRoundedRect:R cornerRadius:r];
    }
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat x0 = CGRectGetMinX(R), x1 = CGRectGetMaxX(R);
    CGFloat y0 = CGRectGetMinY(R), y1 = CGRectGetMaxY(R);
    CGFloat mx = CGRectGetMidX(R);
    CGFloat a = (CGFloat)M_PI;
    [p moveToPoint:CGPointMake(mx - nw, y0 + d)];
    [p addLineToPoint:CGPointMake(mx + nw, y0 + d)];
    [p addLineToPoint:CGPointMake(mx + nw, y0)];
    [p addLineToPoint:CGPointMake(x1 - r, y0)];
    [p addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r
            startAngle:-a / 2.0 endAngle:0.0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x1, y1 - r)];
    [p addArcWithCenter:CGPointMake(x1 - r, y1 - r) radius:r
            startAngle:0.0 endAngle:a / 2.0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x0 + r, y1)];
    [p addArcWithCenter:CGPointMake(x0 + r, y1 - r) radius:r
            startAngle:a / 2.0 endAngle:a clockwise:YES];
    [p addLineToPoint:CGPointMake(x0, y0 + r)];
    [p addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r
            startAngle:a endAngle:3.0 * a / 2.0 clockwise:YES];
    [p addLineToPoint:CGPointMake(mx - nw, y0)];
    [p closePath];
    return p;
}

@interface BorderMarqueePrefListController () {
    UITableView *_bmTable;
    UIView *_bmHeader;
}
- (void)rebuildPreview;
- (void)openRepo;
- (void)bm_openURLList:(NSArray<NSString *> *)urls index:(NSUInteger)index;
@end

static NSString *const kBMLastSeenVersionKey = @"BMLastSeenVersion";
static NSString *const kBMCURRENTVersion = @"0.4.35";
static BOOL bmChangelogPresented = NO;

@implementation BorderMarqueePrefListController

- (id)specifiers {
    if (_specifiers == nil) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
        [self bm_applyVisibility];
    }
    return _specifiers;
}

/// 根据当前偏好决定每行是否显示；键缺失（分组行 / 按钮）一律保留。
/// 0.4.32 起设置页大幅精简，只剩「和当前灯效 / 开关有关」的行需要条件显隐。
- (BOOL)bm_shouldShowKey:(NSString *)key defs:(NSUserDefaults *)defs {
    if (key == nil) return YES;

    NSInteger mode = [defs integerForKey:@"BMMode"];
    // 单色类模式：呼吸 / 流星 / 霓虹 / 氛围 / 爆闪 / 静止
    BOOL singleColor = (mode == 1 || mode == 2 || mode == 3 || mode == 4 ||
                        mode == 5 || mode == 8 ||
                        mode == 13 || mode == 14 || mode == 15);

    if ([key isEqual:@"BMColor"]) return singleColor;
    if ([key isEqual:@"BMGradRainbow"]) return (mode == 0);
    if ([key isEqual:@"BMFlowScheme"]) return (mode == 6 || mode == 7);

    // 通知亮起时长：跟随「来通知亮一圈」
    if ([key isEqual:@"BMNotifySeconds"]) {
        id nf = [defs objectForKey:@"BMNotifyFlash"];
        return nf ? [nf boolValue] : YES;
    }
    // 夜间时段：只在开启夜间熄灭后出现
    if ([key isEqual:@"BMNightStart"] || [key isEqual:@"BMNightEnd"]) {
        return [defs boolForKey:@"BMNightEnabled"];
    }
    // 刘海宽度：只在开了「刘海屏灯带绕行」后出现
    if ([key isEqual:@"BMNotchWidth"]) {
        return [defs boolForKey:@"BMNotchWrap"];
    }
    // 灵动岛的大小 / 位置微调：开关打开后才出现
    if ([key isEqual:@"BMIslandScale"] || [key isEqual:@"BMIslandOffsetX"] ||
        [key isEqual:@"BMIslandOffsetY"]) {
        id ie = [defs objectForKey:@"BMIslandEnabled"];
        return ie ? [ie boolValue] : NO;
    }
    return YES;
}

- (void)bm_applyVisibility {
    @try {
        if (_specifiers == nil) return;
        NSUserDefaults *defs = BMPrefsSuite();
        NSMutableIndexSet *hidden = [NSMutableIndexSet indexSet];
        NSUInteger index = 0;
        for (PSSpecifier *spec in _specifiers) {
            NSString *key = [spec propertyForKey:@"key"];
            if (![self bm_shouldShowKey:key defs:defs]) {
                [hidden addIndex:index];
            }
            index++;
        }
        [_specifiers removeObjectsAtIndexes:hidden];

        // 去掉条目被全部隐藏后留下的空分组标题（连续分组 / 末尾分组）
        NSMutableArray *survive = [NSMutableArray array];
        PSSpecifier *pendingGroup = nil;
        BOOL groupHasRow = NO;
        for (PSSpecifier *spec in _specifiers) {
            NSString *cell = [spec propertyForKey:@"cell"];
            BOOL isGroup = [cell isEqual:@"PSGroupCell"];
            if (isGroup) {
                if (pendingGroup && groupHasRow) [survive addObject:pendingGroup];
                pendingGroup = spec;
                groupHasRow = NO;
            } else {
                if (pendingGroup) { [survive addObject:pendingGroup]; pendingGroup = nil; }
                groupHasRow = YES;
                [survive addObject:spec];
            }
        }
        if (pendingGroup && groupHasRow) [survive addObject:pendingGroup];
        [_specifiers setArray:survive];
    } @catch (id e) {
    }
}

/// 运行时安全取列表视图：PSListController 的 view 即其 UITableView；
/// 不同版本若结构不同，退回 KVC，整段包在 @try 内，避免未识别选择器把 Preferences 带崩。
- (UITableView *)bm_tableView {
    @try {
        if ([self.view isKindOfClass:[UITableView class]]) {
            return (UITableView *)self.view;
        }
        id v = [self valueForKey:@"tableView"];
        if ([v isKindOfClass:[UITableView class]]) {
            return (UITableView *)v;
        }
    } @catch (id e) {
    }
    return nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    @try {
        _bmTable = [self bm_tableView];
        [self rebuildPreview];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onPrefsChanged:)
                                                     name:NSUserDefaultsDidChangeNotification
                                                   object:nil];
    } @catch (id e) {
    }
}

/// 首次进入设置页（或版本变化后）自动弹一次更新内容
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (bmChangelogPresented) return;
    bmChangelogPresented = YES;
    @try {
        NSUserDefaults *defs = BMPrefsSuite();
        NSString *seen = [defs stringForKey:kBMLastSeenVersionKey];
        if ([seen isEqualToString:kBMCURRENTVersion]) return;
        [defs setObject:kBMCURRENTVersion forKey:kBMLastSeenVersionKey];
        [defs synchronize];
    } @catch (id e) {
    }
    [self performSelector:@selector(showChangelog) withObject:nil afterDelay:0.4];
}

- (void)onPrefsChanged:(NSNotification *)note {
    [self performSelectorOnMainThread:@selector(refreshAndPreview) withObject:nil waitUntilDone:NO];
}

- (void)refreshAndPreview {
    @try {
        [self reloadSpecifiers];
        [self bm_applyVisibility];
        _bmTable = [self bm_tableView];
        [self rebuildPreview];
    } @catch (id e) {
    }
}

- (void)resetDefaults:(id)sender {
    @try {
        NSUserDefaults *defs = BMPrefsSuite();
        NSDictionary<NSString *, id> *current = [defs dictionaryRepresentation];
        for (NSString *key in current.allKeys) {
            [defs removeObjectForKey:key];
        }
        [defs synchronize];
        [self reloadSpecifiers];
        [self bm_applyVisibility];
        _bmTable = [self bm_tableView];
        [self rebuildPreview];
    } @catch (id e) {
    }
}

/// 分组标题统一样式：紫色小字，和卡片里的强调色呼应
- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    @try {
        if ([view isKindOfClass:[UITableViewHeaderFooterView class]]) {
            UITableViewHeaderFooterView *hv = (UITableViewHeaderFooterView *)view;
            hv.textLabel.textColor = [UIColor colorWithRed:0.45 green:0.33 blue:0.95 alpha:1.0];
            hv.textLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        }
    } @catch (id e) {
    }
}

- (void)rebuildPreview {
    if (!_bmTable) return;
    @try {
        NSUserDefaults *defs = BMPrefsSuite();
        NSInteger mode = [defs integerForKey:@"BMMode"];
        id rb = [defs objectForKey:@"BMGradRainbow"];
        BOOL rainbow = rb ? [rb boolValue] : YES;
        NSInteger start = [defs integerForKey:@"BMGradStart"];
        NSInteger end = [defs integerForKey:@"BMGradEnd"];
        CGFloat width = [defs doubleForKey:@"BMWidth"];
        if (width < 1.0) width = 4.0;
        id br = [defs objectForKey:@"BMBrightness"];
        CGFloat brightness = br ? [br doubleValue] : 1.0;
        if (brightness < 0.2) brightness = 1.0;

        CGFloat tableWidth = _bmTable.bounds.size.width > 0 ? _bmTable.bounds.size.width : 320.0;
        UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableWidth, 206.0)];
        header.backgroundColor = [UIColor clearColor];

        // 卡片容器：让预览像一张独立卡片，而不是裸线条浮在页面上
        UIView *card = [[UIView alloc] initWithFrame:CGRectInset(header.bounds, 12.0, 6.0)];
        card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        card.layer.cornerRadius = 16.0;
        card.layer.cornerCurve = kCACornerCurveContinuous;
        card.layer.masksToBounds = YES;
        [header addSubview:card];

        // 灯带示意（亮度只作用在这一层，避免把下面的文字一起变暗）
        UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, card.bounds.size.width, 112.0)];
        strip.backgroundColor = [UIColor clearColor];
        strip.layer.opacity = brightness;
        strip.userInteractionEnabled = NO;
        [card addSubview:strip];

        CGRect rect = CGRectInset(strip.bounds, 24.0, 18.0);
        CAShapeLayer *mask = [CAShapeLayer layer];
        mask.fillColor = [UIColor clearColor].CGColor;
        mask.strokeColor = [UIColor whiteColor].CGColor;
        mask.lineWidth = width;
        mask.lineCap = kCALineCapRound;
        id nwv = [defs objectForKey:@"BMNotchWrap"];
        BOOL notchWrap = nwv ? [nwv boolValue] : NO;
        if (notchWrap) {
            CGFloat ratio = [defs objectForKey:@"BMNotchWidth"] ? [defs doubleForKey:@"BMNotchWidth"] : 38.0;
            if (!isfinite(ratio) || ratio < 25.0) ratio = 25.0;
            if (ratio > 60.0) ratio = 60.0;
            CGFloat half = MIN(rect.size.width * ratio / 200.0, rect.size.width / 2.0 - 22.0 - 2.0);
            CGFloat depth = MIN(26.0, rect.size.height * 0.34);
            mask.path = BMPreviewNotchPath(rect, 22.0, half, depth).CGPath;
        } else {
            mask.path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:22.0].CGPath;
        }

        CAGradientLayer *gradient = [CAGradientLayer layer];
        gradient.frame = strip.bounds;
        gradient.mask = mask;
        if (mode == 6 || mode == 7 || mode == 9 || mode == 10 || mode == 11 || mode == 12) {
            // 流水灯：多色离散示意
            NSArray<UIColor *> *palette = @[
                BMPreviewColor(1), BMPreviewColor(2), BMPreviewColor(3),
                BMPreviewColor(4), BMPreviewColor(5), BMPreviewColor(6),
                BMPreviewColor(1)
            ];
            NSMutableArray<id> *cg = [NSMutableArray array];
            for (UIColor *c in palette) [cg addObject:(id)c.CGColor];
            gradient.colors = cg;
        } else if (rainbow) {
            gradient.colors = @[
                (id)[UIColor colorWithRed:0.95 green:0.20 blue:0.25 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.55 blue:0.10 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:1.00 green:0.85 blue:0.15 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.20 green:0.85 blue:0.35 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.20 green:0.75 blue:1.00 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.65 green:0.30 blue:0.95 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.95 green:0.20 blue:0.25 alpha:1.0].CGColor
            ];
        } else {
            gradient.colors = @[
                (id)BMPreviewColor(start).CGColor,
                (id)BMPreviewColor(end).CGColor
            ];
        }
        gradient.startPoint = CGPointMake(0.0, 0.15);
        gradient.endPoint = CGPointMake(1.0, 0.85);
        [strip.layer addSublayer:gradient];

        // 品牌行：色条 + 名称 + 当前参数摘要
        UIView *accent = [[UIView alloc] initWithFrame:CGRectMake(18.0, 124.0, 4.0, 30.0)];
        accent.backgroundColor = [UIColor colorWithRed:0.49 green:0.36 blue:1.00 alpha:1.0];
        accent.layer.cornerRadius = 2.0;
        [card addSubview:accent];

        UILabel *brand = [[UILabel alloc] initWithFrame:CGRectMake(30.0, 118.0,
                                                                  card.bounds.size.width - 48.0, 22.0)];
        brand.text = @"季伯灯";
        brand.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
        brand.textColor = [UIColor labelColor];
        [card addSubview:brand];

        NSInteger secondsV = (NSInteger)[defs doubleForKey:@"BMNotifySeconds"];
        BOOL notifyOn = [defs objectForKey:@"BMNotifyFlash"] ? [defs boolForKey:@"BMNotifyFlash"] : YES;
        NSString *summary = [NSString stringWithFormat:@"灯带宽 %.0f pt · 亮度 %.0f%% · 来通知%@",
                             width, brightness * 100.0, notifyOn ? @"亮一圈" : @"不亮"];
        if (notifyOn && secondsV > 0) {
            summary = [summary stringByAppendingFormat:@"（%ld 秒）", (long)secondsV];
        }
        UILabel *detail = [[UILabel alloc] initWithFrame:CGRectMake(30.0, 140.0,
                                                                   card.bounds.size.width - 48.0, 18.0)];
        detail.text = summary;
        detail.font = [UIFont systemFontOfSize:11.5];
        detail.textColor = [UIColor secondaryLabelColor];
        detail.adjustsFontSizeToFitWidth = YES;
        detail.minimumScaleFactor = 0.8;
        [card addSubview:detail];

        _bmTable.tableHeaderView = header;
        _bmHeader = header;
    } @catch (id e) {
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}


#pragma mark - 更新内容

- (void)showChangelog {
    NSString *text =
        @"0.4.35\n"
        @"· 新增 3 种沿屏绕行的灯效：环绕跑马灯、双向对流、乒乓往返\n"
        @"· 关于组新增「添加作者源」，点一下直接跳 Sileo 添加源\n\n"
        @"0.4.34\n"
        @"· 新增「刘海屏灯带绕行」：灯带在刘海处下凹，绕着刘海走\n"
        @"· 新增「刘海宽度 25–60%」，按机型调整凹口宽窄\n"
        @"· 绕行开启时不再叠加整条下移，避免灯带被压太低\n\n"
        @"0.4.33\n"
        @"· 设置页新增「本版更新内容」入口，进入设置会自动提示一次\n"
        @"· 刘海调试：「避开刘海」开关，按屏幕实测安全区自动下移灯带\n"
        @"· 刘海调试：「顶部下移 0–80pt」滑条，可手动精调\n"
        @"· 插件详情简介按现有功能重写\n\n"
        @"0.4.32\n"
        @"· 修复来通知不亮：改为扫描全部窗口检测横幅，轮询降到 1 秒\n"
        @"· 新增「试一下通知灯效」，点一下即可验证链路\n"
        @"· 灵动岛环改为独立开关，全屏隐藏与常态条件都不再影响它\n"
        @"· 灵动岛支持大小 70–150%、左右 ±40pt 微调\n"
        @"· 设置页精简为 7 组，滑条标签统一标注范围与作用\n\n"
        @"0.4.30\n"
        @"· 新增灵动岛跑马灯\n"
        @"· 全新图标，设置页改为卡片式预览";

    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    [backdrop addTarget:self action:@selector(closeChangelogPanel)
       forControlEvents:UIControlEventTouchUpInside];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"更新内容";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UILabel *ver = [[UILabel alloc] init];
    ver.text = kBMCURRENTVersion;
    ver.font = [UIFont systemFontOfSize:12];
    ver.textColor = [UIColor secondaryLabelColor];
    ver.textAlignment = NSTextAlignmentCenter;
    ver.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:ver];

    UITextView *body = [[UITextView alloc] init];
    body.text = text;
    body.font = [UIFont systemFontOfSize:13];
    body.textColor = [UIColor labelColor];
    body.backgroundColor = [UIColor clearColor];
    body.editable = NO;
    body.scrollEnabled = YES;
    body.alwaysBounceVertical = YES;
    body.textContainerInset = UIEdgeInsetsMake(4.0, 2.0, 4.0, 2.0);
    body.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:body];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"知道了" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(closeChangelogPanel)
    forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [ver.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:2.0],
        [ver.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [ver.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [body.topAnchor constraintEqualToAnchor:ver.bottomAnchor constant:8.0],
        [body.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12.0],
        [body.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12.0],
        [body.heightAnchor constraintEqualToConstant:320.0],

        [close.topAnchor constraintEqualToAnchor:body.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [body setContentOffset:CGPointZero animated:NO];
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)closeChangelogPanel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - 赞助 / QQ 群

/// 弹出赞助面板：半透明蒙层 + 圆角卡片 + 收款码
- (void)showSponsor {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    [backdrop addTarget:self action:@selector(closeSponsorPanel)
       forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"赞助一下（喝杯饮料）";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIImage *qrImage = [UIImage imageNamed:@"SponsorQR.png"
                                  inBundle:[NSBundle bundleForClass:[self class]]
             compatibleWithTraitCollection:nil];
    UIImageView *qr = [[UIImageView alloc] initWithImage:qrImage];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 8.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] init];
    hint.text = qrImage ? @"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款"
                        : @"收款码图片缺失，请重新安装插件后再试";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(closeSponsorPanel)
    forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:200.0],
        [qr.heightAnchor constraintEqualToConstant:272.0],

        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [self presentViewController:vc animated:YES completion:nil];
}

- (void)closeSponsorPanel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

/// 添加作者源：优先 Sileo，其次 Zebra，最后退回网页
- (void)openRepo {
    NSString *repo = @"https://xiaohuoche1.github.io/jibo-repo/";
    NSArray<NSString *> *candidates = @[
        [NSString stringWithFormat:@"sileo://source/%@", repo],
        [NSString stringWithFormat:@"zbra://sources/add/%@", repo],
        repo
    ];
    [self bm_openURLList:candidates index:0];
}

/// 依次尝试候选 URL，前一个打不开就试下一个
- (void)bm_openURLList:(NSArray<NSString *> *)urls index:(NSUInteger)index {
    if (index >= urls.count) return;
    NSURL *u = [NSURL URLWithString:urls[index]];
    if (!u) {
        [self bm_openURLList:urls index:index + 1];
        return;
    }
    [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:^(BOOL ok) {
        if (!ok) [self bm_openURLList:urls index:index + 1];
    }];
}

/// 加入 QQ 群：优先群名片深链，失败退回网页
- (void)joinQQGroup {
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal"
                                     @"&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (qq) {
        [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
            if (!ok) {
                NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
                if (web) [[UIApplication sharedApplication] openURL:web
                                                            options:@{}
                                                  completionHandler:nil];
            }
        }];
    }
}

/// 发一条测试通知给 SpringBoard 侧，用它验证通知灯效（不依赖真实的微信 / 短信通知）
static BOOL BMPostTestNotify(void) {
    const char *paths[] = {"/usr/lib/libnotify.dylib", "/usr/lib/libnotify.so", "/usr/lib/libSystem.B.dylib"};
    for (int i = 0; i < 3; i++) {
        void *h = dlopen(paths[i], RTLD_LAZY);
        if (!h) continue;
        int (*post)(const char *) = (int (*)(const char *))dlsym(h, "notify_post");
        if (post) {
            post("com.jiboteng.bordermarquee.test");
            return YES;
        }
    }
    return NO;
}

- (void)testNotify {
    BOOL ok = BMPostTestNotify();
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"通知灯效测试"
                                                              message:(ok ? @"已发出测试信号，回到桌面等 1–2 秒，边框应整圈亮起后自动收起。\n\n如果没反应：把「来通知亮一圈」关掉再打开一次，再点这个按钮。"
                                                                           : @"测试通道不可用，请直接发一条微信消息验证。")
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

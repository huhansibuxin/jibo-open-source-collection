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
@end

static BOOL BMPostPrefsChanged(void);

@implementation BorderMarqueePrefListController

- (id)specifiers {
    if (_specifiers == nil) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
        [self bm_applyVisibility];
    }
    return _specifiers;
}

/// 根据当前偏好决定每行是否显示；键缺失（分组行 / 按钮）一律保留。
/// 0.4.36 起旧触发/范围/模式/配色设置已移除，只保留和开关有关的条件显隐。
- (BOOL)bm_shouldShowKey:(NSString *)key defs:(NSUserDefaults *)defs {
    if (key == nil) return YES;

    // 通知停留时长：跟随「来消息显示七彩渐变」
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

- (void)onPrefsChanged:(NSNotification *)note {
    BMPostPrefsChanged();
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
        // 固定七色彩虹示意（七彩追光流星 / 七彩渐变共用同一套七色调色板）
        gradient.colors = @[
            (id)BMPreviewColor(1).CGColor,
            (id)BMPreviewColor(2).CGColor,
            (id)BMPreviewColor(3).CGColor,
            (id)BMPreviewColor(4).CGColor,
            (id)BMPreviewColor(5).CGColor,
            (id)BMPreviewColor(6).CGColor,
            (id)BMPreviewColor(1).CGColor
        ];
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
        if (secondsV <= 0) secondsV = 8;
        BOOL notifyOn = [defs objectForKey:@"BMNotifyFlash"] ? [defs boolForKey:@"BMNotifyFlash"] : YES;
        NSString *summary = notifyOn
            ? [NSString stringWithFormat:@"七彩追光流星 · 灯带宽 %.0f pt · 来消息切 Siri 跑马灯 %ld 秒", width, (long)secondsV]
            : [NSString stringWithFormat:@"七彩追光流星 · 灯带宽 %.0f pt · 来消息不变效", width];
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


/// 发一条测试通知给 SpringBoard 侧，用它验证通知灯效（不依赖真实的微信 / 短信通知）
/// 发 Darwin 通知给 SpringBoard 侧（跨进程事件，非轮询）
static BOOL BMPostDarwin(const char *name) {
    const char *paths[] = {"/usr/lib/libnotify.dylib", "/usr/lib/libnotify.so", "/usr/lib/libSystem.B.dylib"};
    for (int i = 0; i < 3; i++) {
        void *h = dlopen(paths[i], RTLD_LAZY);
        if (!h) continue;
        int (*post)(const char *) = (int (*)(const char *))dlsym(h, "notify_post");
        if (post) {
            post(name);
            return YES;
        }
    }
    return NO;
}

static BOOL BMPostPrefsChanged(void) {
    return BMPostDarwin("com.jiboteng.bordermarquee.prefs");
}

static BOOL BMPostTestNotify(void) {
    return BMPostDarwin("com.jiboteng.bordermarquee.test");
}

- (void)testNotify {
    BOOL ok = BMPostTestNotify();
    NSString *msg = ok ? @"已发出测试信号，回到桌面 / 锁屏或留在任意 App，边框应立刻从「七彩追光流星」切为「Siri 跑马灯」，停留设定秒数后自动恢复。"
                       : @"测试通道不可用，请直接发一条微信消息验证。";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"通知灯效测试"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

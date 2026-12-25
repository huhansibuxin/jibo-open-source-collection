#import "JMScreens.h"
#import "JMCollector.h"
#import "JMInventory.h"
#import "JMAudit.h"
#import "JMAppCell.h"

#pragma mark - 插件 Cell
@interface JMTweakCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *subLabel;
@property (nonatomic, strong) UILabel *sizeLabel;
@property (nonatomic, strong) UILabel *sizeUnit;
@property (nonatomic, strong) UILabel *filterLabel;
- (void)configure:(JMTweakInfo *)t;
@end

@implementation JMTweakCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)ri {
    if ((self = [super initWithStyle:style reuseIdentifier:ri])) {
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
        [self.contentView addSubview:_iconView];

        _nameLabel = [UILabel new];
        _nameLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
        _nameLabel.textColor = [JMTheme text];
        [self.contentView addSubview:_nameLabel];

        _subLabel = [UILabel new];
        _subLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightRegular];
        _subLabel.textColor = [JMTheme sub];
        [self.contentView addSubview:_subLabel];

        _filterLabel = [UILabel new];
        _filterLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium];
        _filterLabel.textColor = [JMTheme net];
        _filterLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self.contentView addSubview:_filterLabel];

        _sizeLabel = [UILabel new];
        _sizeLabel.font = [JMTheme font:16 weight:UIFontWeightBold];
        _sizeLabel.textColor = [JMTheme disk];
        _sizeLabel.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_sizeLabel];

        _sizeUnit = [UILabel new];
        _sizeUnit.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium];
        _sizeUnit.textColor = [JMTheme sub];
        _sizeUnit.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:_sizeUnit];
    }
    return self;
}
- (void)configure:(JMTweakInfo *)t {
    if (t.icon) _iconView.image = JMAppIconImage(t.icon, 44, 11);
    else _iconView.image = [JMFormat glyphIconForText:t.name color:[JMFormat colorForKey:t.packageId] size:44];
    _nameLabel.text = t.name;
    _subLabel.text = [NSString stringWithFormat:@"%@ · v%@ · %@",
                      t.packageId, t.version.length ? t.version : @"?",
                      t.author.length ? t.author : @"未知作者"];
    _filterLabel.text = t.filterDesc.length
        ? [NSString stringWithFormat:@"注入 %lu 个应用", (unsigned long)[t.filterDesc componentsSeparatedByString:@", "].count]
        : (t.section.length ? t.section : @"");
    _sizeLabel.text = [JMFormat bytesShort:t.dylibSize];
    _sizeUnit.text = @"dylib";
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat pad = 12;
    _iconView.frame = CGRectMake(pad, (b.size.height - 44) / 2, 44, 44);
    CGFloat tx = pad + 44 + 10;
    CGFloat rx = b.size.width - pad - 68;
    _nameLabel.frame = CGRectMake(tx, 12, rx - tx - 4, 18);
    _subLabel.frame = CGRectMake(tx, 31, rx - tx - 4, 13);
    _filterLabel.frame = CGRectMake(tx, 46, rx - tx - 4, 12);
    _sizeLabel.frame = CGRectMake(b.size.width - pad - 68, 16, 68, 20);
    _sizeUnit.frame = CGRectMake(b.size.width - pad - 68, 36, 68, 12);
}
@end

/* ================= 插件列表 ================= */
@interface JMTweaksVC () <UITableViewDataSource, UITableViewDelegate> {
    UITableView *_tv;
    NSArray<JMTweakInfo *> *_data;
    UIView *_summary;
    UILabel *_sumTitle, *_sumSub;
    JMBarView *_sumBar;
    UISegmentedControl *_seg;
}
@end

@implementation JMTweaksVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"插件";
    self.view.backgroundColor = [JMTheme bg];

    _summary = [UIView new];
    _summary.backgroundColor = [JMTheme card];
    _summary.layer.cornerRadius = 18;
    [self.view addSubview:_summary];

    _sumTitle = [UILabel new];
    _sumTitle.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    _sumTitle.textColor = [JMTheme text];
    [_summary addSubview:_sumTitle];

    _sumSub = [UILabel new];
    _sumSub.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    _sumSub.textColor = [JMTheme sub];
    _sumSub.numberOfLines = 2;
    [_summary addSubview:_sumSub];

    _sumBar = [JMBarView new];
    _sumBar.barHeight = 8;
    [_summary addSubview:_sumBar];

    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tv.backgroundColor = [UIColor clearColor];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tv.rowHeight = 74;
    _tv.dataSource = self;
    _tv.delegate = self;
    [_tv registerClass:[JMTweakCell class] forCellReuseIdentifier:@"tweak"];
    [self.view addSubview:_tv];

    [[JMCollector shared] refreshAll];
    [self reload];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat y = self.view.safeAreaInsets.top + 8;
    _summary.frame = CGRectMake(14, y, w - 28, 96);
    _sumTitle.frame = CGRectMake(16, 14, w - 60, 20);
    _sumSub.frame = CGRectMake(16, 36, w - 60, 30);
    _sumBar.frame = CGRectMake(16, 74, w - 60, 8);
    _tv.frame = CGRectMake(0, CGRectGetMaxY(_summary.frame) + 8, w,
                           self.view.bounds.size.height - CGRectGetMaxY(_summary.frame) - 8);
}

- (void)reload {
    _data = [JMCollector shared].tweaks;
    uint64_t total = 0;
    for (JMTweakInfo *t in _data) total += t.dylibSize;
    _sumTitle.text = [NSString stringWithFormat:total ? @"%lu 个插件 · 共 %@" : @"%lu 个插件",
                      (unsigned long)_data.count, [JMFormat bytesShort:total]];
    _sumSub.text = @"体积为 dylib 实测大小；点开可见注入目标与安装体积";
    _sumBar.progress = MIN(1.0, _data.count / 60.0);
    _sumBar.barColor = [JMTheme net];
    [_tv reloadData];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _data.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    JMTweakCell *c = [t dequeueReusableCellWithIdentifier:@"tweak" forIndexPath:ip];
    [c configure:_data[ip.row]];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    JMTweakInfo *tw = _data[ip.row];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:tw.name
        message:[NSString stringWithFormat:
            @"包名：%@\n版本：%@\n作者：%@\n分区：%@\n安装体积：%@\ndylib：%@\n路径：%@\n注入目标：%@\n\n%@",
            tw.packageId, tw.version, tw.author, tw.section,
            [JMFormat bytes:tw.installedSize], [JMFormat bytes:tw.dylibSize],
            tw.dylibPath ?: @"—",
            tw.filterDesc.length ? tw.filterDesc : @"全局",
            tw.desc.length ? tw.desc : @"（无描述）"]
        preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:al animated:YES completion:nil];
}
@end

/* ================= 一键扫描 / 异常 ================= */
@interface JMScanVC () <UITableViewDataSource, UITableViewDelegate> {
    UIScrollView *_scroll;
    UIView *_hero;
    JMRingView *_ring;
    UILabel *_heroTitle, *_heroSub, *_heroHint;
    UIButton *_scanBtn;
    UISegmentedControl *_seg;
    UITableView *_tv;
    NSArray<JMAnomaly *> *_filtered;
    JMScanReport *_report;
    BOOL _scanning;
    UIProgressView *_prog;
    UILabel *_progLabel;
}
@end

@implementation JMScanVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"体检";
    self.view.backgroundColor = [JMTheme bg];

    _scroll = [UIScrollView new];
    _scroll.alwaysBounceVertical = YES;
    [self.view addSubview:_scroll];

    _hero = [UIView new];
    _hero.backgroundColor = [JMTheme card];
    _hero.layer.cornerRadius = 20;
    [_scroll addSubview:_hero];

    _ring = [JMRingView new];
    _ring.lineWidth = 11;
    _ring.ringColor = [JMTheme ok];
    _ring.centerTitle = @"—";
    _ring.centerSub = @"健康分";
    [_hero addSubview:_ring];

    _heroTitle = [UILabel new];
    _heroTitle.text = @"未扫描";
    _heroTitle.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    _heroTitle.textColor = [JMTheme text];
    [_hero addSubview:_heroTitle];

    _heroSub = [UILabel new];
    _heroSub.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
    _heroSub.textColor = [JMTheme sub];
    _heroSub.numberOfLines = 3;
    _heroSub.text = @"点下面的一键扫描，遍历全部进程、应用与插件，\n找出高 CPU、内存泄漏、异常耗电、\n残留 dylib 等问题。";
    [_hero addSubview:_heroSub];

    _scanBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_scanBtn setTitle:@"⚡ 一键扫描" forState:UIControlStateNormal];
    [_scanBtn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    _scanBtn.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightHeavy];
    _scanBtn.backgroundColor = [JMTheme accent];
    _scanBtn.layer.cornerRadius = 14;
    [_scanBtn addTarget:self action:@selector(doScan) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_scanBtn];

    _prog = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _prog.progressTintColor = [JMTheme accent];
    _prog.trackTintColor = [JMTheme cardAlt];
    _prog.hidden = YES;
    [_scroll addSubview:_prog];

    _progLabel = [UILabel new];
    _progLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
    _progLabel.textColor = [JMTheme sub];
    _progLabel.hidden = YES;
    [_scroll addSubview:_progLabel];

    _seg = [[UISegmentedControl alloc] initWithItems:@[@"全部", @"严重", @"警告", @"提示", @"可清理"]];
    _seg.selectedSegmentIndex = 0;
    if (@available(iOS 13.0, *)) _seg.selectedSegmentTintColor = [JMTheme accent];
    [_seg addTarget:self action:@selector(filterChanged) forControlEvents:UIControlEventValueChanged];
    [_scroll addSubview:_seg];

    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tv.backgroundColor = [UIColor clearColor];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tv.rowHeight = 78;
    _tv.dataSource = self;
    _tv.delegate = self;
    _tv.scrollEnabled = NO;
    [_tv registerClass:[JMAppCell class] forCellReuseIdentifier:@"ano"];
    [_scroll addSubview:_tv];

    _heroHint = [UILabel new];
    _heroHint.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightRegular];
    _heroHint.textColor = [JMTheme sub];
    _heroHint.numberOfLines = 3;
    _heroHint.text = @"左滑某条异常可直接结束对应进程；受保护的应用会跳过。";
    [_scroll addSubview:_heroHint];

    [self reload];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    _scroll.frame = self.view.bounds;
    CGFloat y = self.view.safeAreaInsets.top + 8;

    _hero.frame = CGRectMake(14, y, w - 28, 172);
    _ring.frame = CGRectMake(16, 22, 108, 108);
    [_ring layoutSubviews];
    _heroTitle.frame = CGRectMake(140, 26, w - 28 - 160, 22);
    _heroSub.frame = CGRectMake(140, 50, w - 28 - 160, 56);
    y += 172 + 10;

    _scanBtn.frame = CGRectMake(14, y, w - 28, 52);
    y += 52 + 8;
    _prog.frame = CGRectMake(20, y, w - 40, 3);
    _progLabel.frame = CGRectMake(20, y + 5, w - 40, 14);
    y += 24;
    _seg.frame = CGRectMake(14, y, w - 28, 32);
    y += 32 + 8;

    _tv.frame = CGRectMake(0, y, w, MAX(1, _filtered.count) * 78);
    y += _tv.frame.size.height + 8;
    _heroHint.frame = CGRectMake(18, y, w - 36, 34);
    y += 40;
    _scroll.contentSize = CGSizeMake(w, y);
}
- (void)viewDidAppear:(BOOL)animated { [super viewDidAppear:animated]; [self viewDidLayoutSubviews]; }

- (void)doScan {
    if (_scanning) return;
    _scanning = YES;
    [_scanBtn setTitle:@"扫描中…" forState:UIControlStateNormal];
    _scanBtn.enabled = NO;
    _prog.hidden = NO; _progLabel.hidden = NO;
    _prog.progress = 0;

    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        typeof(self) s = weakSelf;
        NSArray *steps = @[@"采集进程列表", @"读取能耗与内存", @"扫描已安装应用", @"读取插件数据库", @"交叉比对异常"];
        for (NSUInteger i = 0; i < steps.count; i++) {
            dispatch_async(dispatch_get_main_queue(), ^{
                s->_progLabel.text = steps[i];
                [s->_prog setProgress:(i + 1) / (float)steps.count animated:YES];
            });
            if (i == 0) {
                [[JMCollector shared] refreshFast];
            } else if (i == 1) {
                usleep(300000);
                [[JMCollector shared] refreshFast];
            } else if (i == 2) {
                usleep(200000);
            } else if (i == 3) {
                [[JMCollector shared] refreshAll];
            } else {
                usleep(100000);
            }
        }
        JMCollector *c = [JMCollector shared];
        [[JMAnomalyDetector shared] feed:c.procs apps:c.apps tweaks:c.tweaks];
        JMScanReport *r = [[JMAnomalyDetector shared] analyzeWithSystem:c.system
                                                                  procs:c.procs
                                                                   apps:c.apps
                                                                 tweaks:c.tweaks];
        dispatch_async(dispatch_get_main_queue(), ^{
            s->_scanning = NO;
            s->_scanBtn.enabled = YES;
            [s->_scanBtn setTitle:@"⚡ 一键扫描" forState:UIControlStateNormal];
            s->_prog.hidden = YES; s->_progLabel.hidden = YES;
            s->_report = r;
            [s reload];
            if (s.onFinished) s.onFinished(r);
        });
    });
}

- (void)filterChanged {
    NSInteger idx = _seg.selectedSegmentIndex;
    NSArray *all = _report.anomalies ?: @[];
    switch (idx) {
        case 1: _filtered = [all filteredArrayUsingPredicate:
                    [NSPredicate predicateWithBlock:^BOOL(JMAnomaly *a, NSDictionary *b) { return a.severity == JMSeverityCritical; }]];
                break;
        case 2: _filtered = [all filteredArrayUsingPredicate:
                    [NSPredicate predicateWithBlock:^BOOL(JMAnomaly *a, NSDictionary *b) { return a.severity == JMSeverityWarn; }]];
                break;
        case 3: _filtered = [all filteredArrayUsingPredicate:
                    [NSPredicate predicateWithBlock:^BOOL(JMAnomaly *a, NSDictionary *b) { return a.severity == JMSeverityInfo; }]];
                break;
        case 4: _filtered = [all filteredArrayUsingPredicate:
                    [NSPredicate predicateWithBlock:^BOOL(JMAnomaly *a, NSDictionary *b) { return a.isProcess && a.killable; }]];
                break;
        default: _filtered = all; break;
    }
    [_tv reloadData];
    [self viewDidLayoutSubviews];
}

- (void)reload {
    if (_report) {
        _heroTitle.text = _report.criticalCount ? @"发现异常" : @"系统健康";
        _heroSub.text = [NSString stringWithFormat:
            @"检查 %lu 进程 / %lu 应用 / %lu 插件\n严重 %lu · 警告 %lu · 提示 %lu\n扫描于 %@",
            (unsigned long)_report.checkedProcs, (unsigned long)_report.checkedApps,
            (unsigned long)_report.checkedTweaks,
            (unsigned long)_report.criticalCount, (unsigned long)_report.warnCount,
            (unsigned long)(_report.anomalies.count - _report.criticalCount - _report.warnCount),
            [JMFormat timeAgo:_report.scannedAt]];
        _ring.progress = _report.healthScore / 100.0;
        _ring.centerTitle = [NSString stringWithFormat:@"%.0f", _report.healthScore];
        _ring.ringColor = [JMTheme colorForPercent:100 - _report.healthScore];
    }
    [self filterChanged];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _filtered.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    JMAppCell *c = [t dequeueReusableCellWithIdentifier:@"ano" forIndexPath:ip];
    [c configureWithAnomaly:_filtered[ip.row]];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    JMAnomaly *a = _filtered[ip.row];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:a.title
        message:[NSString stringWithFormat:@"%@\n\n建议：%@", a.detail, a.suggestion]
        preferredStyle:UIAlertControllerStyleAlert];
    if (a.isProcess && a.killable && a.pid > 0) {
        [al addAction:[UIAlertAction actionWithTitle:@"结束该进程" style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *x) {
            if (a.bundleId && [[JMProtector shared] isProtected:a.bundleId]) {
                UIAlertController *w = [UIAlertController alertControllerWithTitle:@"已跳过"
                    message:@"该应用在保护名单中，不会结束。" preferredStyle:UIAlertControllerStyleAlert];
                [w addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:w animated:YES completion:nil];
                return;
            }
            [[JMRootBridge class] killPid:a.pid];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ [self doScan]; });
        }]];
        if (a.bundleId) {
            BOOL prot = [[JMProtector shared] isProtected:a.bundleId];
            if (!prot) {
                [al addAction:[UIAlertAction actionWithTitle:@"加入保护名单" style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction *x) {
                    [[JMProtector shared] addProtection:a.bundleId name:a.title];
                    [[JMProtector shared] setDaemonEnabled:YES];
                }]];
            }
        }
    }
    [al addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:al animated:YES completion:nil];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    JMAnomaly *a = _filtered[ip.row];
    if (!a.isProcess || !a.killable || a.pid <= 0) return nil;
    BOOL prot = a.bundleId && [[JMProtector shared] isProtected:a.bundleId];
    UIContextualAction *act = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:(prot ? @"已保护" : @"结束")
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) {
        if (!prot) [[JMRootBridge class] killPid:a.pid];
        done(YES);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self doScan]; });
    }];
    act.image = [UIImage systemImageNamed:(prot ? @"lock.shield" : @"xmark.circle")];
    return [UISwipeActionsConfiguration configurationWithActions:@[act]];
}
@end
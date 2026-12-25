#import "JMScreens.h"
#import "JMCollector.h"
#import "JMAudit.h"

#import "JMAppCell.h"

/* ================= 应用列表 ================= */
@interface JMAppsVC () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating> {
    UITableView *_tv;
    UISegmentedControl *_seg;
    UISearchController *_sc;
    NSArray<JMAppInfo *> *_data;
    JMSortKey _sort;
    BOOL _asc;
    NSTimer *_timer;
}
@end

@implementation JMAppsVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"应用";
    self.view.backgroundColor = [JMTheme bg];
    _sort = [self sortKeyForString:self.initialSort];

    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tv.backgroundColor = [UIColor clearColor];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tv.dataSource = self;
    _tv.delegate = self;
    _tv.rowHeight = 74;
    _tv.contentInset = UIEdgeInsetsMake(6, 0, 24, 0);
    [_tv registerClass:[JMAppCell class] forCellReuseIdentifier:@"app"];
    [self.view addSubview:_tv];

    NSArray *titles = @[@"CPU", @"内存", @"流量", @"存储", @"发热", @"耗电"];
    _seg = [[UISegmentedControl alloc] initWithItems:titles];
    _seg.selectedSegmentIndex = MAX(0, (NSInteger)_sort);
    if (@available(iOS 13.0, *)) {
        _seg.selectedSegmentTintColor = [JMTheme accent];
    }
    _seg.backgroundColor = [JMTheme cardAlt];
    [_seg addTarget:self action:@selector(segChanged) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_seg];

    _sc = [[UISearchController alloc] initWithSearchResultsController:nil];
    _sc.searchResultsUpdater = self;
    _sc.obscuresBackgroundDuringPresentation = NO;
    if (@available(iOS 13.0, *)) {
        _sc.searchBar.searchTextField.backgroundColor = [JMTheme cardAlt];
        _sc.searchBar.searchTextField.textColor = [JMTheme text];
    }
    self.navigationItem.searchController = _sc;
    self.navigationItem.hidesSearchBarWhenScrolling = YES;

    UIBarButtonItem *sortBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                                                              style:UIBarButtonItemStylePlain
                                                             target:self action:@selector(toggleOrder)];
    self.navigationItem.rightBarButtonItem = sortBtn;

    [[JMCollector shared] refreshAll];
    [self reload];
    _timer = [NSTimer scheduledTimerWithTimeInterval:3.0 target:self selector:@selector(tick) userInfo:nil repeats:YES];
}
- (void)dealloc { [_timer invalidate]; }
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat top = self.view.safeAreaInsets.top;
    _seg.frame = CGRectMake(14, top + 6, self.view.bounds.size.width - 28, 32);
    _tv.frame = CGRectMake(0, CGRectGetMaxY(_seg.frame) + 6, self.view.bounds.size.width,
                           self.view.bounds.size.height - CGRectGetMaxY(_seg.frame) - 6);
}
- (JMSortKey)sortKeyForString:(NSString *)s {
    if ([s isEqualToString:@"mem"]) return JMSortMem;
    if ([s isEqualToString:@"net"]) return JMSortNet;
    if ([s isEqualToString:@"disk"]) return JMSortDisk;
    if ([s isEqualToString:@"heat"]) return JMSortHeat;
    if ([s isEqualToString:@"power"]) return JMSortPower;
    if ([s isEqualToString:@"name"]) return JMSortName;
    return JMSortCPU;
}
- (void)segChanged {
    _sort = (JMSortKey)_seg.selectedSegmentIndex;
    [self reload];
}
- (void)toggleOrder {
    _asc = !_asc;
    self.navigationItem.rightBarButtonItem.image =
        [UIImage systemImageNamed:(_asc ? @"arrow.up" : @"arrow.down")];
    [self reload];
}
- (void)tick { [[JMCollector shared] refreshFast]; [self reload]; }
- (void)updateSearchResultsForSearchController:(UISearchController *)c { [self reload]; }
- (void)reload {
    JMCollector *col = [JMCollector shared];
    NSString *kw = _sc.searchBar.text;
    NSArray *base = kw.length ? [col searchApps:kw] : col.apps;
    _data = [base sortedArrayUsingComparator:^NSComparisonResult(JMAppInfo *a, JMAppInfo *b) {
        double va = 0, vb = 0;
        switch (_sort) {
            case JMSortCPU: va = a.proc.cpuPercent; vb = b.proc.cpuPercent; break;
            case JMSortMem: va = (double)a.proc.memPhys; vb = (double)b.proc.memPhys; break;
            case JMSortNet: va = (double)a.netTotal; vb = (double)b.netTotal; break;
            case JMSortDisk: va = (double)a.totalSize; vb = (double)b.totalSize; break;
            case JMSortHeat: va = a.proc.heatScore; vb = b.proc.heatScore; break;
            case JMSortPower: va = a.proc.powerScore; vb = b.proc.powerScore; break;
            default: return _asc ? [a.displayName localizedCompare:b.displayName]
                                 : [b.displayName localizedCompare:a.displayName];
        }
        if (va == vb) return [a.displayName localizedCompare:b.displayName];
        if (_asc) return va < vb ? NSOrderedAscending : NSOrderedDescending;
        return va > vb ? NSOrderedAscending : NSOrderedDescending;
    }];
    [_tv reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _data.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    JMAppCell *cell = [t dequeueReusableCellWithIdentifier:@"app" forIndexPath:ip];
    [cell configureWithApp:_data[ip.row] sort:_sort rank:ip.row + 1];
    return cell;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    JMAppInfo *a = _data[ip.row];
    JMAppDetailVC *d = [[JMAppDetailVC alloc] initWithApp:a collector:[JMCollector shared]];
    [self.navigationController pushViewController:d animated:YES];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    JMAppInfo *a = _data[ip.row];
    if (!a.isRunning) return nil;
    BOOL prot = [[JMProtector shared] isProtected:a.bundleId];

    UIContextualAction *protAct = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                          title:(prot ? @"取消保护" : @"保护")
                                                                        handler:^(UIContextualAction *act, UIView *v, void (^done)(BOOL)) {
        if (prot) [[JMProtector shared] removeProtection:a.bundleId];
        else [[JMProtector shared] addProtection:a.bundleId name:a.displayName];
        [t reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationFade];
        done(YES);
    }];
    protAct.backgroundColor = prot ? [JMTheme sub] : [JMTheme ok];
    protAct.image = [UIImage systemImageNamed:prot ? @"lock.open" : @"lock.shield"];

    if (prot) return [UISwipeActionsConfiguration configurationWithActions:@[protAct]];

    UIContextualAction *killAct = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                         title:@"结束"
                                                                       handler:^(UIContextualAction *act, UIView *v, void (^done)(BOOL)) {
        [[JMRootBridge class] killPid:a.pid];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[JMCollector shared] refreshFast];
            [t reloadData];
        });
        done(YES);
    }];
    killAct.image = [UIImage systemImageNamed:@"xmark.circle"];
    return [UISwipeActionsConfiguration configurationWithActions:@[killAct, protAct]];
}
@end

/* ================= 应用详情 ================= */
@interface JMAppDetailVC () {
    JMAppInfo *_app;
    JMCollector *_col;
    UIScrollView *_scroll;
    NSMutableArray<JMRingView *> *_rings;
    NSMutableArray<JMStatTile *> *_tiles;
    UILabel *_protectLabel;
    UIButton *_protectBtn, *_killBtn;
}
@end

@implementation JMAppDetailVC
- (instancetype)initWithApp:(JMAppInfo *)app collector:(JMCollector *)c {
    if ((self = [super init])) { _app = app; _col = c; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _app.displayName;
    self.view.backgroundColor = [JMTheme bg];
    [self build];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self layout]; }

- (void)build {
    _scroll = [UIScrollView new];
    _scroll.alwaysBounceVertical = YES;
    _scroll.showsVerticalScrollIndicator = NO;
    [self.view addSubview:_scroll];

    UIImageView *iv = [[UIImageView alloc] initWithImage:
        _app.icon ? JMAppIconImage(_app.icon, 76, 18)
                  : [JMFormat glyphIconForText:_app.displayName color:[JMFormat colorForKey:_app.bundleId] size:76]];
    iv.tag = 9001;
    [_scroll addSubview:iv];

    UILabel *name = [UILabel new]; name.tag = 9002;
    name.text = _app.displayName;
    name.font = [UIFont systemFontOfSize:21 weight:UIFontWeightBold];
    name.textColor = [JMTheme text];
    [_scroll addSubview:name];

    UILabel *sub = [UILabel new]; sub.tag = 9003;
    sub.numberOfLines = 2;
    sub.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    sub.textColor = [JMTheme sub];
    sub.text = [NSString stringWithFormat:@"%@\n%@ · %@",
                _app.bundleId, _app.version.length ? [@"v" stringByAppendingString:_app.version] : @"v?",
                _app.isSystem ? @"系统应用" : @"用户应用"];
    [_scroll addSubview:sub];

    _rings = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        JMRingView *r = [JMRingView new];
        r.lineWidth = 8;
        [_scroll addSubview:r];
        [_rings addObject:r];
    }
    _rings[0].ringColor = [JMTheme accent];
    _rings[1].ringColor = [JMTheme mem];
    _rings[2].ringColor = [JMTheme heat];

    _tiles = [NSMutableArray array];
    NSArray *spec = @[
        @[@"发热指数", @"🔥", [JMTheme heat]],
        @[@"耗电指数", @"⚡", [JMTheme battery]],
        @[@"真实能耗", @"◉", [JMTheme danger]],
        @[@"网络累计", @"⇅", [JMTheme net]],
        @[@"存储占用", @"▤", [JMTheme disk]],
        @[@"运行时长", @"◷", [JMTheme ok]],
    ];
    for (NSArray *s in spec) {
        JMStatTile *t = [JMStatTile new];
        [t configureTitle:s[0] icon:s[1] color:s[2]];
        [_scroll addSubview:t];
        [_tiles addObject:t];
    }

    _protectLabel = [UILabel new];
    _protectLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _protectLabel.textColor = [JMTheme sub];
    _protectLabel.numberOfLines = 2;
    [_scroll addSubview:_protectLabel];

    _killBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_killBtn setTitle:@"结束进程" forState:UIControlStateNormal];
    [_killBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _killBtn.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _killBtn.backgroundColor = [JMTheme danger];
    _killBtn.layer.cornerRadius = 12;
    [_killBtn addTarget:self action:@selector(doKill) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_killBtn];

    _protectBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [_protectBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _protectBtn.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _protectBtn.backgroundColor = [JMTheme ok];
    _protectBtn.layer.cornerRadius = 12;
    [_protectBtn addTarget:self action:@selector(doProtect) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_protectBtn];

    [self refresh];
}

- (void)refresh {
    JMProcInfo *p = _app.proc;
    JMSystemInfo *sys = _col.system;

    _rings[0].progress = p ? MIN(1.0, p.cpuPercent / 100.0) : 0;
    _rings[0].centerTitle = p ? [NSString stringWithFormat:@"%.1f", p.cpuPercent] : @"—";
    _rings[0].centerSub = @"CPU%";
    _rings[0].ringColor = [JMTheme colorForPercent:p.cpuPercent];

    double memMB = p ? p.memPhys / 1048576.0 : 0;
    double memFrac = sys.mem.total ? (double)(p ? p.memPhys : 0) / (double)sys.mem.total : 0;
    _rings[1].progress = memFrac;
    _rings[1].centerTitle = [NSString stringWithFormat:@"%.0f", memMB];
    _rings[1].centerSub = @"MB";
    _rings[1].ringColor = [JMTheme colorForPercent:memFrac * 100];

    _rings[2].progress = p ? p.heatScore / 100.0 : 0;
    _rings[2].centerTitle = p ? [NSString stringWithFormat:@"%.0f", p.heatScore] : @"—";
    _rings[2].centerSub = @"热度";
    _rings[2].ringColor = [JMTheme colorForPercent:p ? p.heatScore : 0];

    [_tiles[0] setValue:p ? [NSString stringWithFormat:@"%.0f", p.heatScore] : @"—" unit:@"/100"
                   note:p ? [NSString stringWithFormat:@"CPU %.0f%% 主导", p.cpuPercent] : @"未运行"
               progress:p ? p.heatScore / 100.0 : 0];
    [_tiles[1] setValue:p ? [NSString stringWithFormat:@"%.0f", p.powerScore] : @"—" unit:@"/100"
                   note:p.hasEnergy ? @"含内核计费能耗" : @"无能耗数据"
               progress:p ? p.powerScore / 100.0 : 0];
    [_tiles[2] setValue:p && p.hasEnergy ? [NSString stringWithFormat:@"%.3f", p.energyJoules] : @"—"
                    unit:@"J" note:p && p.hasEnergy ? @"累计计费" : @"需 root"
               progress:p && p.hasEnergy ? MIN(1.0, p.energyJoules / 5.0) : 0];
    [_tiles[3] setValue:[JMFormat bytesShort:_app.netTotal] unit:@""
                   note:[NSString stringWithFormat:@"W %@ / C %@",
                         [JMFormat bytesShort:_app.netWifiIn + _app.netWifiOut],
                         [JMFormat bytesShort:_app.netWwanIn + _app.netWwanOut]]
               progress:MIN(1.0, _app.netTotal / (2.0 * 1073741824.0))];
    [_tiles[4] setValue:[JMFormat bytesShort:_app.totalSize] unit:@""
                   note:[NSString stringWithFormat:@"包 %@ · 数据 %@",
                         [JMFormat bytesShort:_app.bundleSize], [JMFormat bytesShort:_app.dataSize]]
               progress:MIN(1.0, _app.totalSize / (8.0 * 1073741824.0))];
    [_tiles[5] setValue:p ? [JMFormat duration:p.uptime] : @"—" unit:@""
                   note:_app.isRunning ? @"当前运行" : @"已退出"
               progress:_app.isRunning ? MIN(1.0, (p.uptime / 86400.0)) : 0];

    BOOL prot = [[JMProtector shared] isProtected:_app.bundleId];
    _protectLabel.text = prot
        ? @"已加入保护名单：扫描/清理时会自动跳过，不会被误杀。守护进程会监测其存活。"
        : @"未保护。结束进程后可能被系统或用户重新拉起。";
    [_protectBtn setTitle:(prot ? @"取消保护" : @"加入保护名单") forState:UIControlStateNormal];
    _protectBtn.backgroundColor = prot ? [JMTheme sub] : [JMTheme ok];
    [_killBtn setTitle:(_app.isRunning ? @"结束进程" : @"未运行") forState:UIControlStateNormal];
    _killBtn.backgroundColor = _app.isRunning
        ? (prot ? [[JMTheme danger] colorWithAlphaComponent:0.45] : [JMTheme danger])
        : [[JMTheme sub] colorWithAlphaComponent:0.4];
    _killBtn.enabled = _app.isRunning;

    [self layout];
}

- (void)layout {
    CGFloat w = self.view.bounds.size.width;
    CGFloat y = self.view.safeAreaInsets.top + 12;
    _scroll.frame = self.view.bounds;
    [_scroll viewWithTag:9001].frame = CGRectMake(18, y, 76, 76);
    [_scroll viewWithTag:9002].frame = CGRectMake(106, y + 4, w - 130, 26);
    [_scroll viewWithTag:9003].frame = CGRectMake(106, y + 32, w - 130, 34);
    y += 96;

    CGFloat rs = (w - 36 - 24) / 3.0;
    for (NSUInteger i = 0; i < _rings.count; i++) {
        JMRingView *r = _rings[i];
        r.frame = CGRectMake(18 + i * (rs + 12), y, rs, rs);
        [r layoutSubviews];
    }
    y += rs + 14;

    CGFloat tw = (w - 36 - 12) / 2.0, th = 96;
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        JMStatTile *t = _tiles[i];
        t.frame = CGRectMake(18 + (i % 2) * (tw + 12), y + (i / 2) * (th + 12), tw, th);
    }
    y += ((_tiles.count + 1) / 2) * (th + 12) + 8;

    _protectLabel.frame = CGRectMake(18, y, w - 36, 36);
    y += 44;
    _killBtn.frame = CGRectMake(18, y, (w - 48) / 2, 46);
    _protectBtn.frame = CGRectMake(18 + (w - 48) / 2 + 12, y, (w - 48) / 2, 46);
    y += 46 + 30;
    _scroll.contentSize = CGSizeMake(w, y);
}

- (void)doKill {
    if ([[JMProtector shared] isProtected:_app.bundleId]) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"该应用受保护"
            message:@"先取消保护才能结束进程。" preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:al animated:YES completion:nil];
        return;
    }
    [[JMRootBridge class] killPid:_app.pid];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[JMCollector shared] refreshFast];
        [self refresh];
    });
}
- (void)doProtect {
    BOOL prot = [[JMProtector shared] isProtected:_app.bundleId];
    if (prot) [[JMProtector shared] removeProtection:_app.bundleId];
    else {
        [[JMProtector shared] addProtection:_app.bundleId name:_app.displayName];
        [[JMProtector shared] setDaemonEnabled:YES];
    }
    [self refresh];
}
@end

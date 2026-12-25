#import "JMScreens.h"
#import "JMCollector.h"
#import "JMAudit.h"
#import "JMAppCell.h"
#import <objc/runtime.h>

/* ================= 保护名单 ================= */
@interface JMProtectVC () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating> {
    UITableView *_tv;
    UISearchController *_sc;
    NSArray<JMAppInfo *> *_pool;
    NSArray<JMAppInfo *> *_data;
    UIView *_statusCard;
    UILabel *_statusTitle, *_statusSub;
    UISwitch *_switch;
}
@end

@implementation JMProtectVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"保护";
    self.view.backgroundColor = [JMTheme bg];

    _statusCard = [UIView new];
    _statusCard.backgroundColor = [JMTheme card];
    _statusCard.layer.cornerRadius = 18;
    [self.view addSubview:_statusCard];

    _statusTitle = [UILabel new];
    _statusTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _statusTitle.textColor = [JMTheme text];
    [_statusCard addSubview:_statusTitle];

    _statusSub = [UILabel new];
    _statusSub.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightRegular];
    _statusSub.textColor = [JMTheme sub];
    _statusSub.numberOfLines = 3;
    [_statusCard addSubview:_statusSub];

    _switch = [UISwitch new];
    _switch.onTintColor = [JMTheme ok];
    [_switch addTarget:self action:@selector(toggleDaemon) forControlEvents:UIControlEventValueChanged];
    [_statusCard addSubview:_switch];

    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tv.backgroundColor = [UIColor clearColor];
    _tv.separatorStyle = UITableViewCellSeparatorStyleNone;
    _tv.rowHeight = 74;
    _tv.dataSource = self;
    _tv.delegate = self;
    [_tv registerClass:[JMAppCell class] forCellReuseIdentifier:@"p"];
    [self.view addSubview:_tv];

    _sc = [[UISearchController alloc] initWithSearchResultsController:nil];
    _sc.searchResultsUpdater = self;
    _sc.obscuresBackgroundDuringPresentation = NO;
    if (@available(iOS 13.0, *)) {
        _sc.searchBar.searchTextField.backgroundColor = [JMTheme cardAlt];
        _sc.searchBar.searchTextField.textColor = [JMTheme text];
    }
    self.navigationItem.searchController = _sc;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    [[JMCollector shared] refreshAll];
    [self reload];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat y = self.view.safeAreaInsets.top + 8;
    _statusCard.frame = CGRectMake(14, y, w - 28, 96);
    _statusTitle.frame = CGRectMake(16, 14, w - 100, 20);
    _statusSub.frame = CGRectMake(16, 36, w - 100, 50);
    _switch.frame = CGRectMake(w - 28 - 16 - 51, 22, 51, 31);
    _tv.frame = CGRectMake(0, CGRectGetMaxY(_statusCard.frame) + 6, w,
                           self.view.bounds.size.height - CGRectGetMaxY(_statusCard.frame) - 6);
}
- (void)updateSearchResultsForSearchController:(UISearchController *)c { [self reload]; }

- (void)reload {
    JMCollector *col = [JMCollector shared];
    NSString *kw = _sc.searchBar.text;
    NSMutableArray *pool = [NSMutableArray arrayWithArray:col.apps];
    NSString *kwl = [kw lowercaseString];
    if (kwl.length) {
        NSMutableArray *f = [NSMutableArray array];
        for (JMAppInfo *a in pool) {
            if ([[a.displayName lowercaseString] containsString:kwl] ||
                [[a.bundleId lowercaseString] containsString:kwl]) [f addObject:a];
        }
        pool = f;
    }
    /* 先列受保护的，再列其余运行中的应用 */
    NSArray *entries = [JMProtector shared].entries;
    NSMutableArray *ordered = [NSMutableArray array];
    NSMutableSet *ids = [NSMutableSet set];
    for (JMProtectEntry *e in entries) {
        JMAppInfo *found = nil;
        for (JMAppInfo *a in pool) if ([a.bundleId isEqualToString:e.bundleId]) { found = a; break; }
        JMAppInfo *a = found ?: [JMAppInfo new];
        if (!found) {
            a.bundleId = e.bundleId;
            a.displayName = e.displayName;
            a.isRunning = NO;
        }
        [ordered addObject:a];
        [ids addObject:e.bundleId];
    }
    for (JMAppInfo *a in pool) {
        if ([ids containsObject:a.bundleId]) continue;
        [ordered addObject:a];
    }
    _data = ordered;

    BOOL running = [JMProtector shared].daemonRunning;
    _switch.on = running;
    _statusTitle.text = [NSString stringWithFormat:@"守护进程 %@", running ? @"运行中" : @"已停止"];
    _statusSub.text = running
        ? @"监测受保护进程，发现被结束会自动重新拉起；扫描与清理永远跳过受保护应用。"
        : @"开启后，被结束的受保护应用会被自动拉起。需要 root 助手（jmctl）。";
    [_tv reloadData];
}
- (void)toggleDaemon {
    [[JMProtector shared] setDaemonEnabled:_switch.on];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self reload]; });
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _data.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    JMAppCell *c = [t dequeueReusableCellWithIdentifier:@"p" forIndexPath:ip];
    JMAppInfo *a = _data[ip.row];
    [c configureWithApp:a sort:JMSortName rank:0];
    c.badgeView.image = [[JMProtector shared] isProtected:a.bundleId]
        ? [UIImage systemImageNamed:@"lock.shield.fill"] : nil;
    c.badgeView.tintColor = [JMTheme ok];
    if (!c.badgeView.image) c.badgeView.frame = CGRectZero;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    JMAppInfo *a = _data[ip.row];
    BOOL prot = [[JMProtector shared] isProtected:a.bundleId];
    if (prot) {
        [[JMProtector shared] removeProtection:a.bundleId];
    } else {
        [[JMProtector shared] addProtection:a.bundleId name:a.displayName];
        [[JMProtector shared] setDaemonEnabled:YES];
    }
    [self reload];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    JMAppInfo *a = _data[ip.row];
    BOOL prot = [[JMProtector shared] isProtected:a.bundleId];
    UIContextualAction *act = [UIContextualAction contextualActionWithStyle:
        (prot ? UIContextualActionStyleDestructive : UIContextualActionStyleNormal)
        title:(prot ? @"取消保护" : @"保护")
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) {
        if (prot) [[JMProtector shared] removeProtection:a.bundleId];
        else { [[JMProtector shared] addProtection:a.bundleId name:a.displayName];
               [[JMProtector shared] setDaemonEnabled:YES]; }
        done(YES);
        [self reload];
    }];
    act.backgroundColor = prot ? [JMTheme danger] : [JMTheme ok];
    act.image = [UIImage systemImageNamed:(prot ? @"lock.open" : @"lock.shield")];
    return [UISwipeActionsConfiguration configurationWithActions:@[act]];
}
@end

/* ================= 系统页 ================= */
@interface JMSystemVC () <UITableViewDataSource> {
    UITableView *_tv;
    NSMutableArray *_rows;
}
@end

@implementation JMSystemVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"系统";
    self.view.backgroundColor = [JMTheme bg];
    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleGrouped];
    _tv.backgroundColor = [UIColor clearColor];
    _tv.dataSource = self;
    _tv.rowHeight = 54;
    [self.view addSubview:_tv];
    [self reload];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reload]; }
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _tv.frame = self.view.bounds;
}
- (void)reload {
    JMCollector *c = [JMCollector shared];
    JMSystemInfo *s = c.system;
    _rows = [NSMutableArray array];
    [_rows addObject:@{@"t":@"设备", @"v":[NSString stringWithFormat:@"%@ · %@", s.socName, s.productType],
                       @"i":@"iphone.gen3", @"c":[JMTheme accent]}];
    [_rows addObject:@{@"t":@"系统", @"v":[NSString stringWithFormat:@"iOS %@ / 内核 %@", s.systemVersion, s.kernelVersion],
                       @"i":@"gear", @"c":[JMTheme mem]}];
    [_rows addObject:@{@"t":@"越狱环境", @"v":[s.jailbreakType isEqualToString:@"rootless"] ? @"rootless（/var/jb）" : s.jailbreakType,
                       @"i":@"wrench.and.screwdriver", @"c":[JMTheme net]}];
    [_rows addObject:@{@"t":@"运行时长", @"v":[JMFormat duration:s.uptime],
                       @"i":@"clock", @"c":[JMTheme ok]}];
    [_rows addObject:@{@"t":@"内存", @"v":[NSString stringWithFormat:@"%@ / %@ · 压力 %.0f%%",
                        [JMFormat bytesShort:s.mem.used], [JMFormat bytesShort:s.mem.total], s.mem.pressure*100],
                       @"i":@"memorychip", @"c":[JMTheme mem]}];
    [_rows addObject:@{@"t":@"交换空间", @"v":[NSString stringWithFormat:@"%@ / %@",
                        [JMFormat bytesShort:s.mem.swapUsed], [JMFormat bytesShort:s.mem.swapTotal]],
                       @"i":@"arrow.left.arrow.right", @"c":[JMTheme sub]}];
    [_rows addObject:@{@"t":@"存储", @"v":[NSString stringWithFormat:@"%@ / %@",
                        [JMFormat bytesShort:s.disk.used], [JMFormat bytesShort:s.disk.total]],
                       @"i":@"internaldrive", @"c":[JMTheme disk]}];
    [_rows addObject:@{@"t":@"电池", @"v":[NSString stringWithFormat:@"%.0f%% · 健康 %.0f%% · %d 循环",
                        s.battery.percent, s.battery.healthPercent, s.battery.cycleCount],
                       @"i":@"battery.75", @"c":[JMTheme battery]}];
    [_rows addObject:@{@"t":@"电池温度", @"v":[NSString stringWithFormat:@"%.1f°C · %.2fV · %.2fW",
                        s.battery.temperatureC, s.battery.voltageV, s.battery.powerW],
                       @"i":@"thermometer.medium", @"c":[JMTheme heat]}];
    [_rows addObject:@{@"t":@"热压力", @"v":[NSString stringWithFormat:@"等级 %d · 热度 %.0f/100",
                        s.thermalState, s.thermalLevel],
                       @"i":@"flame", @"c":[JMTheme heat]}];
    uint64_t rx = s.net.wifiRxBps + s.net.wwanRxBps;
    uint64_t tx = s.net.wifiTxBps + s.net.wwanTxBps;
    [_rows addObject:@{@"t":@"实时网络", @"v":[NSString stringWithFormat:@"↓%@  ↑%@ · %d 连接",
                        [JMFormat bytesShort:rx], [JMFormat bytesShort:tx], s.net.tcpConnections],
                       @"i":@"wifi", @"c":[JMTheme net]}];
    [_rows addObject:@{@"t":@"累计流量", @"v":[NSString stringWithFormat:@"WiFi %@ · 蜂窝 %@",
                        [JMFormat bytesShort:s.net.wifiIn + s.net.wifiOut],
                        [JMFormat bytesShort:s.net.wwanIn + s.net.wwanOut]],
                       @"i":@"antenna.radiowaves.left.and.right", @"c":[JMTheme net]}];
    [_rows addObject:@{@"t":@"崩溃日志", @"v":[NSString stringWithFormat:@"%lu 份", (unsigned long)s.crashCount],
                       @"i":@"exclamationmark.triangle", @"c":[JMTheme danger]}];
    [_rows addObject:@{@"t":@"统计", @"v":[NSString stringWithFormat:@"%lu 进程 · %lu 应用 · %lu 插件",
                        (unsigned long)s.procCount, (unsigned long)s.appCount, (unsigned long)s.tweakCount],
                       @"i":@"chart.bar", @"c":[JMTheme accent]}];
    [_tv reloadData];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _rows.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"sys";
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:cid];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    NSDictionary *r = _rows[ip.row];
    c.backgroundColor = [JMTheme card];
    c.textLabel.text = r[@"t"];
    c.textLabel.textColor = [JMTheme text];
    c.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    c.detailTextLabel.text = r[@"v"];
    c.detailTextLabel.textColor = [JMTheme sub];
    c.detailTextLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
    c.imageView.image = [UIImage systemImageNamed:r[@"i"]];
    c.imageView.tintColor = r[@"c"];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}
@end

/* ================= 根 TabBar ================= */
@implementation JMRootTBC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tabBar.barStyle = UIBarStyleBlack;
    if (@available(iOS 13.0, *)) {
        UITabBarAppearance *ap = [UITabBarAppearance new];
        [ap configureWithDefaultBackground];
        ap.backgroundColor = [JMTheme card];
        ap.shadowColor = [UIColor clearColor];
        self.tabBar.standardAppearance = ap;
        if (@available(iOS 15.0, *)) self.tabBar.scrollEdgeAppearance = ap;
    }
    self.tabBar.tintColor = [JMTheme accent];
    self.tabBar.unselectedItemTintColor = [JMTheme sub];

    JMOverviewVC *ov = [JMOverviewVC new];
    UINavigationController *n1 = [[UINavigationController alloc] initWithRootViewController:ov];
    n1.navigationBar.prefersLargeTitles = NO;
    ov.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"概览"
        image:[UIImage systemImageNamed:@"gauge"] tag:0];

    JMAppsVC *apps = [JMAppsVC new];
    apps.initialSort = @"cpu";
    UINavigationController *n2 = [[UINavigationController alloc] initWithRootViewController:apps];
    apps.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"应用"
        image:[UIImage systemImageNamed:@"square.grid.2x2"] tag:1];

    JMTweaksVC *tw = [JMTweaksVC new];
    UINavigationController *n3 = [[UINavigationController alloc] initWithRootViewController:tw];
    tw.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"插件"
        image:[UIImage systemImageNamed:@"puzzlepiece.extension"] tag:2];

    JMScanVC *scan = [JMScanVC new];
    UINavigationController *n4 = [[UINavigationController alloc] initWithRootViewController:scan];
    scan.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"体检"
        image:[UIImage systemImageNamed:@"stethoscope"] tag:3];

    JMProtectVC *prot = [JMProtectVC new];
    UINavigationController *n5 = [[UINavigationController alloc] initWithRootViewController:prot];
    prot.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"保护"
        image:[UIImage systemImageNamed:@"lock.shield"] tag:4];

    JMSystemVC *sys = [JMSystemVC new];
    UINavigationController *n6 = [[UINavigationController alloc] initWithRootViewController:sys];
    sys.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"系统"
        image:[UIImage systemImageNamed:@"gearshape"] tag:5];

    self.viewControllers = @[n1, n2, n3, n4, n5, n6];
    self.selectedIndex = 0;

    for (UINavigationController *n in self.viewControllers) {
        n.navigationBar.barStyle = UIBarStyleBlack;
        if (@available(iOS 13.0, *)) {
            UINavigationBarAppearance *ap = [UINavigationBarAppearance new];
            [ap configureWithDefaultBackground];
            ap.backgroundColor = [JMTheme bg];
            ap.shadowColor = [UIColor clearColor];
            ap.titleTextAttributes = @{ NSForegroundColorAttributeName: [JMTheme text] };
            n.navigationBar.standardAppearance = ap;
            n.navigationBar.scrollEdgeAppearance = ap;
        }
        n.navigationBar.tintColor = [JMTheme accent];
    }
}
@end
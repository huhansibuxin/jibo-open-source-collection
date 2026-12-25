#import "JMScreens.h"
#import "JMCollector.h"
#import "JMInventory.h"
#import "JMAudit.h"
#import "JMAppCell.h"

/* ================= 概览 ================= */
@interface JMOverviewVC () {
    UIScrollView *_scroll;
    UIView *_header;
    UILabel *_heroTitle, *_heroSub;
    JMRingView *_ringHeat, *_ringMem, *_ringDisk;
    NSMutableArray<JMStatTile *> *_tiles;
    UIView *_pileCard;
    UILabel *_pileTitle, *_pileDetail;
    JMBarView *_pileBar;
    NSTimer *_timer;
    JMScanReport *_lastReport;
}
@end

@implementation JMOverviewVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"概览";
    self.view.backgroundColor = [JMTheme bg];
    [self buildUI];
    [self refresh];
    _timer = [NSTimer scheduledTimerWithTimeInterval:3.0 target:self selector:@selector(tickFast) userInfo:nil repeats:YES];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
}
- (void)dealloc { [_timer invalidate]; }

- (void)buildUI {
    _scroll = [UIScrollView new];
    _scroll.alwaysBounceVertical = YES;
    _scroll.showsVerticalScrollIndicator = NO;
    [self.view addSubview:_scroll];

    /* Hero */
    _header = [UIView new];
    _header.backgroundColor = [UIColor clearColor];
    [_scroll addSubview:_header];

    _heroTitle = [UILabel new];
    _heroTitle.text = @"季伯监控";
    _heroTitle.font = [UIFont systemFontOfSize:27 weight:UIFontWeightHeavy];
    _heroTitle.textColor = [JMTheme text];
    [_header addSubview:_heroTitle];

    _heroSub = [UILabel new];
    _heroSub.text = @"正在采集…";
    _heroSub.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _heroSub.textColor = [JMTheme sub];
    _heroSub.numberOfLines = 2;
    [_header addSubview:_heroSub];

    /* 三个环 */
    _ringHeat = [JMRingView new];
    _ringMem = [JMRingView new];
    _ringDisk = [JMRingView new];
    for (JMRingView *r in @[_ringHeat, _ringMem, _ringDisk]) [_header addSubview:r];
    [_ringHeat setRingColor:[JMTheme heat]];
    [_ringMem setRingColor:[JMTheme mem]];
    [_ringDisk setRingColor:[JMTheme disk]];

    /* 指标格 */
    _tiles = [NSMutableArray array];
    NSArray *spec = @[
        @[@"CPU 负载", @"◐", [JMTheme accent]],
        @[@"真实能耗", @"⚡", [JMTheme battery]],
        @[@"网络吞吐", @"⇅", [JMTheme net]],
        @[@"电池健康", @"♥", [JMTheme danger]],
        @[@"进程数", @"▦", [JMTheme ok]],
        @[@"插件数", @"✚", [JMTheme net]],
    ];
    for (NSArray *s in spec) {
        JMStatTile *t = [JMStatTile new];
        [t configureTitle:s[0] icon:s[1] color:s[2]];
        [_scroll addSubview:t];
        [_tiles addObject:t];
    }

    /* 体检卡 */
    _pileCard = [UIView new];
    _pileCard.backgroundColor = [JMTheme card];
    _pileCard.layer.cornerRadius = 18;
    [_scroll addSubview:_pileCard];

    _pileTitle = [UILabel new];
    _pileTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _pileTitle.textColor = [JMTheme text];
    [_pileCard addSubview:_pileTitle];

    _pileDetail = [UILabel new];
    _pileDetail.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
    _pileDetail.textColor = [JMTheme sub];
    _pileDetail.numberOfLines = 2;
    [_pileCard addSubview:_pileDetail];

    _pileBar = [JMBarView new];
    _pileBar.barHeight = 8;
    [_pileCard addSubview:_pileBar];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat safeTop = self.view.safeAreaInsets.top;
    _scroll.frame = self.view.bounds;
    CGFloat y = safeTop + 8;

    _header.frame = CGRectMake(0, y, w, 210);
    _heroTitle.frame = CGRectMake(18, 6, w - 36, 34);
    _heroSub.frame = CGRectMake(18, 42, w - 36, 32);

    CGFloat ringS = (w - 36 - 24) / 3.0;
    CGFloat cy = 86;
    _ringHeat.frame = CGRectMake(18, cy, ringS, ringS);
    _ringMem.frame = CGRectMake(18 + ringS + 12, cy, ringS, ringS);
    _ringDisk.frame = CGRectMake(18 + (ringS + 12) * 2, cy, ringS, ringS);
    for (JMRingView *r in @[_ringHeat, _ringMem, _ringDisk]) [r layoutSubviews];
    y += 210;

    CGFloat tileW = (w - 18 * 2 - 12) / 2.0;
    CGFloat tileH = 96;
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        NSUInteger row = i / 2, col = i % 2;
        JMStatTile *t = _tiles[i];
        t.frame = CGRectMake(18 + col * (tileW + 12), y + row * (tileH + 12), tileW, tileH);
    }
    y += ((_tiles.count + 1) / 2) * (tileH + 12) + 6;

    _pileCard.frame = CGRectMake(18, y, w - 36, 92);
    _pileTitle.frame = CGRectMake(16, 14, w - 68, 18);
    _pileDetail.frame = CGRectMake(16, 36, w - 68, 32);
    _pileBar.frame = CGRectMake(16, 72, w - 68, 8);
    y += 92 + 24;

    _scroll.contentSize = CGSizeMake(w, y);
}

- (void)tickFast {
    [[JMCollector shared] refreshFast];
    [self refresh];
}

- (void)refresh {
    JMCollector *c = [JMCollector shared];
    JMSystemInfo *s = c.system;
    _heroSub.text = [NSString stringWithFormat:@"%@ · iOS %@ · %lu 核 · %@",
                     s.socName.length ? s.socName : s.productType,
                     s.systemVersion, (unsigned long)s.cpuCores,
                     s.jailbreakType];

    double memPct = s.mem.total ? (double)s.mem.used / s.mem.total : 0;
    double diskPct = s.disk.total ? (double)s.disk.used / s.disk.total : 0;
    double heatPct = s.thermalLevel / 100.0;

    _ringHeat.progress = heatPct;
    _ringHeat.centerTitle = [NSString stringWithFormat:@"%.0f", s.thermalLevel];
    _ringHeat.centerSub = @"热度";
    _ringHeat.ringColor = [JMTheme colorForPercent:s.thermalLevel];

    _ringMem.progress = memPct;
    _ringMem.centerTitle = [NSString stringWithFormat:@"%.0f%%", memPct * 100];
    _ringMem.centerSub = @"内存";
    _ringMem.ringColor = [JMTheme colorForPercent:memPct * 100];

    _ringDisk.progress = diskPct;
    _ringDisk.centerTitle = [NSString stringWithFormat:@"%.0f%%", diskPct * 100];
    _ringDisk.centerSub = @"存储";
    _ringDisk.ringColor = [JMTheme colorForPercent:diskPct * 100];

    double cpuPct = MIN(100.0, s.load1 / MAX(1, s.cpuCores) * 100.0);
    [_tiles[0] setValue:[NSString stringWithFormat:@"%.0f", cpuPct] unit:@"%"
                   note:[NSString stringWithFormat:@"负载 %.2f / %.2f", s.load1, s.load5]
               progress:cpuPct / 100.0];

    /* 全机真实能耗：所有进程计费能耗之和 */
    double totalE = 0;
    for (JMProcInfo *p in c.procs) totalE += p.energyJoules;
    [_tiles[1] setValue:[NSString stringWithFormat:@"%.2f", totalE] unit:@"J"
                   note:totalE > 0 ? @"内核计费累计" : @"需 root 权限读取"
               progress:MIN(1.0, totalE / 5.0)];

    uint64_t rx = s.net.wifiRxBps + s.net.wwanRxBps;
    uint64_t tx = s.net.wifiTxBps + s.net.wwanTxBps;
    [_tiles[2] setValue:[JMFormat bytesShort:rx + tx] unit:@"/s"
                   note:[NSString stringWithFormat:@"↑%@  ↓%@",
                         [JMFormat bytesShort:tx], [JMFormat bytesShort:rx]]
               progress:MIN(1.0, (rx + tx) / (2.0 * 1048576))];

    [_tiles[3] setValue:[NSString stringWithFormat:@"%.0f", s.battery.healthPercent] unit:@"%"
                   note:[NSString stringWithFormat:@"%.0f%% · %d 循环",
                         s.battery.percent, s.battery.cycleCount]
               progress:s.battery.healthPercent / 100.0];

    [_tiles[4] setValue:[NSString stringWithFormat:@"%lu", (unsigned long)s.procCount] unit:@"个"
                   note:[NSString stringWithFormat:@"运行中应用 %lu",
                         (unsigned long)[[c.apps filteredArrayUsingPredicate:
                            [NSPredicate predicateWithFormat:@"isRunning == YES"]] count]]
               progress:MIN(1.0, s.procCount / 800.0)];

    uint64_t tweakBytes = 0;
    for (JMTweakInfo *t in c.tweaks) tweakBytes += t.dylibSize;
    [_tiles[5] setValue:[NSString stringWithFormat:@"%lu", (unsigned long)s.tweakCount] unit:@"个"
                   note:[JMFormat bytesShort:tweakBytes] progress:MIN(1.0, s.tweakCount / 60.0)];

    _pileTitle.text = @"整机健康分";
    if (_lastReport) {
        _pileDetail.text = [NSString stringWithFormat:@"严重 %lu · 警告 %lu · 扫描于 %@",
                            (unsigned long)_lastReport.criticalCount,
                            (unsigned long)_lastReport.warnCount,
                            [JMFormat timeAgo:_lastReport.scannedAt]];
        _pileBar.progress = _lastReport.healthScore / 100.0;
        _pileBar.barColor = [JMTheme colorForPercent:100 - _lastReport.healthScore];
    } else {
        _pileDetail.text = @"尚未扫描。到「体检」页点一键扫描，找出异常进程与插件。";
        _pileBar.progress = 0;
        _pileBar.barColor = [JMTheme accent];
    }
}
@end
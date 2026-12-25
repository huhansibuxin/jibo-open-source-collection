#import "JBSPanel.h"
#import "JBSControls.h"
#import "JBSSession.h"

static UIColor *JC(NSUInteger hex, CGFloat a) {
    return [UIColor colorWithRed:((hex >> 16) & 0xFF) / 255.0
                           green:((hex >> 8) & 0xFF) / 255.0
                            blue:(hex & 0xFF) / 255.0 alpha:a];
}

@interface JBSPanelController () <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate, UISearchBarDelegate>
- (void)buildUI;
- (UIButton *)pillButton:(NSString *)title symbol:(NSString *)sym
                    tint:(UIColor *)tint bg:(UIColor *)bg border:(UIColor *)border;
- (void)layoutPillsForWidth:(CGFloat)W;
- (void)layoutSheetForSize:(CGSize)size;
- (void)reloadData;
- (void)backgroundTapped:(UITapGestureRecognizer *)g;
- (void)cardTapped:(JBSModeCard *)card;
- (void)setMode:(JBSMode)mode animated:(BOOL)animated;
- (void)toggleSearch;
- (void)endSession;
- (void)dismissSelf;
- (void)handlePan:(UIPanGestureRecognizer *)g;
- (void)setSheetPresented:(BOOL)presented completion:(void (^)(void))completion;
@end

@implementation JBSPanelController {
    UIView      *_sheet;
    UIView      *_grabber;
    UILabel     *_titleLabel;
    UIButton    *_searchBtn;
    UIButton    *_endBtn;
    UIButton    *_closeBtn;
    UILabel     *_hintLabel;
    JBSModeCard *_cardSplit;
    JBSModeCard *_cardFloat;
    JBSModeCard *_cardFull;
    JBSSegmentBar *_segment;
    UITableView *_table;
    UILabel     *_footer;
    UIView      *_searchBarWrap;
    UISearchBar *_searchBar;

    JBSAppCategory _category;
    NSArray<JBSAppItem *> *_items;
    NSArray<NSString *> *_favorites;
    BOOL _showingSearch;
    CGFloat _sheetY;
    CGFloat _sheetH;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    [self buildUI];
    [self reloadData];
    [self setMode:JBSPrefInt(kJBSLastMode, JBSModeSplit) animated:NO];
}

#pragma mark - UI

- (void)buildUI {
    UITapGestureRecognizer *bg = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                        action:@selector(backgroundTapped:)];
    bg.delegate = self;
    [self.view addGestureRecognizer:bg];

    _sheet = [UIView new];
    _sheet.backgroundColor = JC(0xFBFBFC, 1);
    _sheet.layer.cornerRadius = 34;
    _sheet.layer.cornerCurve = kCACornerCurveContinuous;
    _sheet.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    _sheet.clipsToBounds = YES;
    [self.view addSubview:_sheet];

    /* 顶部把手 */
    _grabber = [UIView new];
    [_sheet addSubview:_grabber];

    UIView *knob = [UIView new];
    knob.backgroundColor = JC(0xD5D7DC, 1);
    knob.layer.cornerRadius = 2.5;
    knob.frame = CGRectMake(10, 8, 40, 5);
    [_grabber addSubview:knob];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                         action:@selector(handlePan:)];
    pan.delegate = self;
    [_grabber addGestureRecognizer:pan];

    /* 标题 */
    _titleLabel = [UILabel new];
    _titleLabel.text = @"季伯分屏";
    _titleLabel.font = [UIFont systemFontOfSize:29 weight:UIFontWeightHeavy];
    _titleLabel.textColor = UIColor.blackColor;
    [_sheet addSubview:_titleLabel];

    _searchBtn = [self pillButton:@"搜索" symbol:@"magnifyingglass" tint:JC(0x2F80ED, 1)
                               bg:JC(0xFFFFFF, 1) border:JC(0xE6E8EC, 1)];
    _endBtn    = [self pillButton:@"结束" symbol:@"power" tint:JC(0xE8483F, 1)
                               bg:JC(0xFFFFFF, 1) border:JC(0xF0D6D3, 1)];
    _closeBtn  = [self pillButton:@"关闭" symbol:@"xmark" tint:JC(0x6B7280, 1)
                               bg:JC(0xFFFFFF, 1) border:JC(0xE6E8EC, 1)];
    [_searchBtn addTarget:self action:@selector(toggleSearch) forControlEvents:UIControlEventTouchUpInside];
    [_endBtn addTarget:self action:@selector(endSession) forControlEvents:UIControlEventTouchUpInside];
    [_closeBtn addTarget:self action:@selector(dismissSelf) forControlEvents:UIControlEventTouchUpInside];
    [_sheet addSubview:_searchBtn];
    [_sheet addSubview:_endBtn];
    [_sheet addSubview:_closeBtn];

    /* 副标题 */
    _hintLabel = [UILabel new];
    _hintLabel.text = @"选一个应用，以小窗浮在桌面上";
    _hintLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];
    _hintLabel.textColor = JC(0x8A8F98, 1);
    [_sheet addSubview:_hintLabel];

    /* 三张模式卡 */
    _cardSplit = [[JBSModeCard alloc] initWithMode:JBSModeSplit glyph:@"rectangle.split.2x1"
                                             title:@"上下分屏" sub:@"两边对照"];
    _cardFloat = [[JBSModeCard alloc] initWithMode:JBSModeFloat glyph:@"rectangle.on.rectangle.angled"
                                             title:@"悬浮小窗" sub:@"随手打开"];
    _cardFull  = [[JBSModeCard alloc] initWithMode:JBSModeFull glyph:@"arrow.up.left.and.arrow.down.right"
                                             title:@"全屏打开" sub:@"整个屏幕"];
    for (JBSModeCard *c in @[_cardSplit, _cardFloat, _cardFull]) {
        [c addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_sheet addSubview:c];
    }

    /* 分段控件 */
    _segment = [JBSSegmentBar new];
    [_segment setTitles:@[@"常用", @"工作", @"生活", @"全部"]];
    __weak typeof(self) weakSelf = self;
    _segment.onChange = ^(NSInteger idx) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_category = (JBSAppCategory)idx;
        [strongSelf reloadData];
    };
    [_sheet addSubview:_segment];

    /* 列表 */
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = UIColor.clearColor;
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = 72;
    _table.contentInset = UIEdgeInsetsMake(0, 0, 10, 0);
    _table.showsVerticalScrollIndicator = YES;
    _table.indicatorStyle = UIScrollViewIndicatorStyleBlack;
    [_sheet addSubview:_table];

    /* 底部提示 */
    _footer = [UILabel new];
    _footer.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
    _footer.textColor = JC(0xB0B4BC, 1);
    _footer.textAlignment = NSTextAlignmentCenter;
    [_sheet addSubview:_footer];

    /* 搜索条（默认隐藏） */
    _searchBarWrap = [UIView new];
    _searchBarWrap.backgroundColor = JC(0xF1F2F4, 1);
    _searchBarWrap.layer.cornerRadius = 14;
    _searchBarWrap.layer.cornerCurve = kCACornerCurveContinuous;
    _searchBarWrap.hidden = YES;
    [_sheet addSubview:_searchBarWrap];

    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectZero];
    _searchBar.searchBarStyle = UISearchBarStyleMinimal;
    _searchBar.placeholder = @"搜索应用名称";
    _searchBar.delegate = self;
    [_searchBarWrap addSubview:_searchBar];

    _category = JBSAppCategoryCommon;
    _sheetH = 0;
}

- (UIButton *)pillButton:(NSString *)title symbol:(NSString *)sym
                    tint:(UIColor *)tint bg:(UIColor *)bg border:(UIColor *)border {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    if (@available(iOS 13.0, *)) {
        [b setImage:[UIImage systemImageNamed:sym] forState:UIControlStateNormal];
    }
    [b setTitleColor:tint forState:UIControlStateNormal];
    b.tintColor = tint;
    b.titleLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold];
    b.backgroundColor = bg;
    b.layer.cornerRadius = 19;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1;
    b.layer.borderColor = border.CGColor;
    b.contentEdgeInsets = UIEdgeInsetsMake(5, 11, 5, 11);
    b.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3);
    b.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
    return b;
}

- (void)layoutPillsForWidth:(CGFloat)W {
    CGFloat h = 38, y = 30;
    CGFloat x = W - 20;
    for (UIButton *b in @[_closeBtn, _endBtn, _searchBtn]) {
        CGSize s = [b sizeThatFits:CGSizeMake(999, h)];
        s.width = MAX(s.width, 78);
        x -= s.width;
        b.frame = CGRectMake(x, y, s.width, h);
        x -= 8;
    }
}

/* 全部分区按实际 view 尺寸排版，旋转/分屏时也能算对 */
- (void)layoutSheetForSize:(CGSize)size {
    CGFloat W = size.width;
    CGFloat H = size.height;
    if (W <= 0 || H <= 0) return;

    CGFloat sheetH = round(H * 0.72);
    if (sheetH > H - 90) sheetH = H - 90;
    _sheetH = sheetH;
    _sheetY = H - sheetH;
    _sheet.frame = CGRectMake(0, _sheetY, W, sheetH);

    _grabber.frame = CGRectMake((W - 60) / 2, 0, 60, 22);
    [_grabber.subviews.firstObject setFrame:CGRectMake(10, 8, 40, 5)];

    _titleLabel.frame = CGRectMake(22, 26, 240, 38);
    [self layoutPillsForWidth:W];

    _hintLabel.frame = CGRectMake(22, 66, W - 44, 20);

    CGFloat cardY = 96;
    CGFloat cardH = 116;
    CGFloat gap = 11;
    CGFloat side = 20;
    CGFloat cardW = (W - side * 2 - gap * 2) / 3;
    _cardSplit.frame = CGRectMake(side, cardY, cardW, cardH);
    _cardFloat.frame = CGRectMake(side + cardW + gap, cardY, cardW, cardH);
    _cardFull.frame  = CGRectMake(side + (cardW + gap) * 2, cardY, cardW, cardH);

    CGFloat segY = cardY + cardH + 16;
    _segment.frame = CGRectMake(20, segY, W - 40, 38);

    CGFloat footerH = 30;
    CGFloat tableY = segY + 38 + 8;
    CGFloat tableH = sheetH - tableY - footerH;
    if (tableH < 60) tableH = 60;
    _table.frame = CGRectMake(0, tableY, W, tableH);
    _footer.frame = CGRectMake(0, sheetH - footerH, W, footerH);

    _searchBarWrap.frame = CGRectMake(20, 62, W - 40, 40);
    _searchBar.frame = CGRectMake(4, 0, W - 48, 40);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutSheetForSize:self.view.bounds.size];
}

#pragma mark - 数据

- (void)reloadData {
    _favorites = [JBSAppList favoriteBundleIDs];
    if (_showingSearch) {
        _items = [JBSAppList search:_searchBar.text];
    } else {
        _items = [JBSAppList appsForCategory:_category];
    }
    [_table reloadData];
    _table.contentOffset = CGPointZero;
    _footer.text = _items.count ? @"点应用直接开始 · 点空白处收起" : @"没有可选应用";
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)_items.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"JBSAppCell";
    JBSAppCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[JBSAppCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
    if (ip.row >= (NSInteger)_items.count) return cell;
    JBSAppItem *item = _items[ip.row];
    BOOL fav = [_favorites containsObject:item.bundleID];
    [cell configure:item favorite:fav];
    __weak typeof(self) weakSelf = self;
    cell.onStar = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        BOOL nowFav = [strongSelf->_favorites containsObject:item.bundleID];
        [JBSAppList setFavorite:item.bundleID on:!nowFav];
        [strongSelf reloadData];
    };
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.row >= (NSInteger)_items.count) return;
    JBSAppItem *item = _items[ip.row];
    JBSLOG(@"面板选择 %@ (%@) mode=%d", item.name, item.bundleID, (int)_mode);
    [JBSAppList noteRecent:item.bundleID];
    if (_launchHandler) _launchHandler(item, _mode);
    [self dismissSelf];
}

#pragma mark - 交互

- (void)backgroundTapped:(UITapGestureRecognizer *)g {
    [self dismissSelf];
}

- (void)cardTapped:(JBSModeCard *)card {
    [self setMode:card.cardMode animated:YES];
}

- (void)setMode:(JBSMode)mode animated:(BOOL)animated {
    _mode = mode;
    [_cardSplit setSelectedStyle:(mode == JBSModeSplit)];
    [_cardFloat setSelectedStyle:(mode == JBSModeFloat)];
    [_cardFull  setSelectedStyle:(mode == JBSModeFull)];
    int m = (int)mode;
    CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &m);
    JBSPrefSet(kJBSLastMode, n);
    CFRelease(n);

    if (animated) {
        for (JBSModeCard *c in @[_cardSplit, _cardFloat, _cardFull]) {
            [UIView animateWithDuration:0.16 animations:^{
                c.transform = CGAffineTransformMakeScale(0.97, 0.97);
            } completion:^(BOOL f) {
                [UIView animateWithDuration:0.2 animations:^{ c.transform = CGAffineTransformIdentity; }];
            }];
        }
    }
}

- (void)toggleSearch {
    _showingSearch = !_showingSearch;
    _searchBarWrap.hidden = !_showingSearch;
    _titleLabel.hidden = _showingSearch;
    _hintLabel.hidden = _showingSearch;
    if (_showingSearch) {
        [_searchBar becomeFirstResponder];
    } else {
        _searchBar.text = @"";
        [_searchBar resignFirstResponder];
    }
    [self reloadData];
}

- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
    [self reloadData];
}

- (void)endSession {
    JBSLOG(@"用户点结束");
    [[JBSSession shared] teardownWithReason:@"用户结束"];
    [self dismissSelf];
}

- (void)dismissSelf {
    [self setSheetPresented:NO completion:nil];
}

- (void)handlePan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.view];
    if (g.state == UIGestureRecognizerStateChanged) {
        CGFloat y = MAX(_sheetY, _sheetY + t.y);
        _sheet.frame = CGRectMake(0, y, _sheet.frame.size.width, _sheet.frame.size.height);
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (t.y > 90 || [g velocityInView:self.view].y > 900) {
            [self dismissSelf];
        } else {
            [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0.3
                                options:0 animations:^{
                self->_sheet.frame = CGRectMake(0, self->_sheetY, self->_sheet.frame.size.width,
                                                self->_sheetH);
            } completion:nil];
        }
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o {
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    /* 背景手势只接空白处，避免吞掉列表点击 */
    if (g.view != self.view) return YES;
    return (touch.view == self.view);
}

#pragma mark - 呈现

- (void)presentFromWindow:(UIWindow *)window {
    if (!window) return;
    UIViewController *host = window.rootViewController;
    if (!host) { JBSLOG(@"宿主无 rootVC，无法呈现"); return; }
    self.view.frame = host.view.bounds;
    [host addChildViewController:self];
    [host.view addSubview:self.view];
    [self didMoveToParentViewController:host];
    [self layoutSheetForSize:self.view.bounds.size];
    [self setSheetPresented:YES completion:nil];
}

- (void)setSheetPresented:(BOOL)presented completion:(void (^)(void))completion {
    CGFloat H = self.view.bounds.size.height;
    if (_sheetH <= 0) [self layoutSheetForSize:self.view.bounds.size];
    CGFloat h = _sheetH;
    if (presented) {
        _sheet.frame = CGRectMake(0, H, self.view.bounds.size.width, h);
    }
    [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_sheet.frame = CGRectMake(0, presented ? H - h : H,
                                        self.view.bounds.size.width, h);
    } completion:^(BOOL finished) {
        if (!presented) {
            [self.view removeFromSuperview];
            [self removeFromParentViewController];
        }
        if (completion) completion();
    }];
}

- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }

@end
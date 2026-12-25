#import "JBSQuick.h"
#import "JBSClipStore.h"
#import "../Core/JBSClipModel.h"
#import <objc/message.h>

void JBSToastShow(NSString *text);

/* 前台 App 的 bundle id（和主控制器里那份同一套取法）。
 * SpringBoard 的 UIApplication 上有 _accessibilityFrontMostApplication，
 * 返回当前真正在前面的 SBApplication，不需要 entitlement。 */
/* App 侧（JiboPaste）处理完会回 post paste.done / paste.none。
 * 用它判断"这次自动粘贴到底成没成"：没回音就提示用户长按粘贴，
 * 而不是让人对着屏幕等一个永远不来的效果。 */
static volatile int gJBSPasteAck = 0;   /* 0 等待 / 1 成功 / 2 没找到输入框 */
static void JBSClipPasteAck(CFNotificationCenterRef c, void *o, CFStringRef n,
                            const void *obj, CFDictionaryRef info) {
    NSString *name = (__bridge NSString *)n;
    gJBSPasteAck = [name hasSuffix:@"paste.done"] ? 1 : 2;
}

/* 前台 App 的 bundle id 现在在 JBSCommon 里（JBSFrontBundleId），
 * 剪贴板记录来源和粘贴回前台都用同一份实现。 */

/* 剪贴板历史面板。
 *
 * 设计取舍：
 *  - 不做成独立 App（那要多装一个 bundle，且要处理容器）。
 *  - 也不做键盘 extension（越狱环境没必要，且限制多）。
 *  - 直接在我们自己的私有 UIWindow 里弹一个半屏卡片，数据来自 SQLite。
 * 点一条 = 写回 pasteboard 并收起；左滑 = 固定/删除。
 */

@interface JBSClipPanel : UIView <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) NSArray<JBSClipEntry *> *entries;
@property(nonatomic, strong) UILabel *emptyLabel;
@property(nonatomic, assign) BOOL pinOnly;
@property(nonatomic, strong) UIButton *allButton;
@property(nonatomic, strong) UIButton *pinButton;
@property(nonatomic, copy) void (^onClose)(void);
@end

@implementation JBSClipPanel

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        /* 背景透明度不能是 0：0 的时候 hitTest 会穿透，点空白就点不回面板了 */
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
        UITapGestureRecognizer *bg = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(backgroundTapped:)];
        [self addGestureRecognizer:bg];

        CGFloat cardW = MIN(340.0, frame.size.width - 28.0);
        CGFloat cardH = MIN(460.0, frame.size.height - 120.0);
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake((frame.size.width - cardW) / 2,
                                                               (frame.size.height - cardH) / 2,
                                                               cardW, cardH)];
        card.backgroundColor = UIColor.secondarySystemBackgroundColor;
        card.layer.cornerRadius = 18;
        card.layer.cornerCurve = kCACornerCurveContinuous;
        card.clipsToBounds = YES;
        card.tag = 7001;
        [self addSubview:card];

        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(18, 14, cardW - 60, 22)];
        title.text = @"剪贴板";
        title.font = [UIFont boldSystemFontOfSize:17];
        [card addSubview:title];

        UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
        close.frame = CGRectMake(cardW - 44, 8, 36, 34);
        [close setTitle:@"✕" forState:UIControlStateNormal];
        close.titleLabel.font = [UIFont systemFontOfSize:19];
        [close addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:close];

        /* 全部 / 收藏 两个自绘小胶囊。不用 UISegmentedControl：
         * 这个宿主里系统控件偶发不渲染，胶囊自己画最省事。 */
        UIButton *all = [self filterButton:@"全部" index:0];
        all.frame = CGRectMake(18, 42, 66, 28);
        [card addSubview:all];
        self.allButton = all;
        UIButton *pin = [self filterButton:@"收藏" index:1];
        pin.frame = CGRectMake(90, 42, 66, 28);
        [card addSubview:pin];
        self.pinButton = pin;

        UITableView *table = [[UITableView alloc] initWithFrame:CGRectMake(0, 80, cardW, cardH - 80)
                                                          style:UITableViewStylePlain];
        table.dataSource = self;
        table.delegate = self;
        table.backgroundColor = UIColor.clearColor;
        table.separatorInset = UIEdgeInsetsMake(0, 18, 0, 18);
        table.rowHeight = UITableViewAutomaticDimension;
        table.estimatedRowHeight = 56;
        table.tag = 7002;
        [card addSubview:table];
        self.table = table;

        /* 长按 = 复制。轻点 = 直接粘贴到前台 App 的输入框（见 didSelectRow）。
         * cancelsTouchesInView 必须为 YES：否则长按结束后表格还会补一次
         * didSelect，用户刚复制完就被顺手"粘贴"一遍。 */
        UILongPressGestureRecognizer *lp =
            [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(cellLongPressed:)];
        lp.minimumPressDuration = 0.45;
        lp.cancelsTouchesInView = YES;
        [table addGestureRecognizer:lp];

        self.emptyLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, cardH / 2 - 30, cardW - 40, 40)];
        self.emptyLabel.text = @"还没有记录\n复制一段文字就会出现在这里";
        self.emptyLabel.numberOfLines = 0;
        self.emptyLabel.textAlignment = NSTextAlignmentCenter;
        self.emptyLabel.textColor = UIColor.secondaryLabelColor;
        self.emptyLabel.font = [UIFont systemFontOfSize:14];
        self.emptyLabel.hidden = YES;
        [card addSubview:self.emptyLabel];

        [self reload];
    }
    return self;
}

- (UIButton *)filterButton:(NSString *)title index:(NSInteger)index {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    b.layer.cornerRadius = 9;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.tag = index;
    [b addTarget:self action:@selector(filterTapped:)
forControlEvents:UIControlEventTouchUpInside];
    [self styleFilter:b selected:(index == 0)];
    return b;
}

- (void)styleFilter:(UIButton *)b selected:(BOOL)sel {
    b.backgroundColor = sel ? [UIColor.systemBlueColor colorWithAlphaComponent:0.16]
                            : UIColor.clearColor;
    [b setTitleColor:(sel ? UIColor.systemBlueColor : UIColor.secondaryLabelColor)
            forState:UIControlStateNormal];
}

- (void)filterTapped:(UIButton *)sender {
    self.pinOnly = (sender.tag == 1);
    [self styleFilter:self.allButton selected:!self.pinOnly];
    [self styleFilter:self.pinButton selected:self.pinOnly];
    [self reload];
}

- (void)backgroundTapped:(UITapGestureRecognizer *)g {
    CGPoint p = [g locationInView:self];
    UIView *card = [self viewWithTag:7001];
    if (card && CGRectContainsPoint(card.frame, p)) return;   /* 卡片内不当关闭 */
    [self closeTapped];
}

- (void)closeTapped {
    if (self.onClose) self.onClose();
}

- (void)reload {
    JBSClipStore *store = JBSClipStore.shared;
    /* 两份列表各查各的：收藏不看 hidden，全部不看被移出的收藏。 */
    self.entries = self.pinOnly ? [store pinnedEntries:200] : [store recentEntries:60];
    self.emptyLabel.hidden = self.entries.count > 0;
    if (self.pinOnly) {
        self.emptyLabel.text = @"还没有收藏\n左滑任意一条，点「固定」就会留在这里，不会被条数上限淘汰";
    } else if (store.lastCaptureFailed && store.count == 0) {
        /* 拿得到 changeCount、取不到文本：不是用户没复制，是读不到内容 */
        self.emptyLabel.text = @"取不到剪贴板内容\n到「设置 › 季伯快捷」打开「公开读取兜底」后重试";
    } else {
        self.emptyLabel.text = @"还没有记录\n复制一段文字就会出现在这里";
    }
    [self.table reloadData];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.entries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *const ident = @"jbs.clip.cell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ident];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:ident];
        cell.backgroundColor = UIColor.clearColor;
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.5];
        cell.detailTextLabel.textColor = UIColor.tertiaryLabelColor;
        cell.textLabel.numberOfLines = 2;
    }
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.entries.count) return cell;
    JBSClipEntry *e = self.entries[(NSUInteger)indexPath.row];

    /* preview 已经在 C 层压平+安全截断过了，这里直接显示，
     * 不要再调 NSString 的 substring —— 那会按 UTF-16 切，emoji 会断。 */
    cell.textLabel.text = e.preview.length ? e.preview : e.text;

    char label[32];
    JBSClipTimeLabel((int64_t)NSDate.date.timeIntervalSince1970, e.createdAt,
                     label, sizeof(label));
    NSString *when = [NSString stringWithUTF8String:label] ?: @"";
    NSString *prefix = e.pinned ? @"📌 " : @"";
    NSString *kindTag = e.kind == 1 ? @"链接 · " : @"";
    /* 来源标注：历史攒多了只看到时间根本分不出哪条是从哪抄的。
     * 早期记录没有 source，就只显示时间。 */
    NSString *from = @"";
    if (e.sourceBundle.length) {
        NSString *nm = JBSAppDisplayName(e.sourceBundle);
        if (!nm.length) {
            /* 查不到名字就退回 bundle id 最后一段，如 com.tencent.xin -> xin */
            NSArray *parts = [e.sourceBundle componentsSeparatedByString:@"."];
            nm = parts.lastObject;
        }
        if (nm.length) from = [nm stringByAppendingString:@" · "];
    }
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@%@%@",
                                 prefix, kindTag, from, when];
    return cell;
}

/* 长按一条：只复制到剪贴板，面板不关 —— 用户可能想连续复制几条。 */
- (void)cellLongPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint pt = [g locationInView:self.table];
    NSIndexPath *ip = [self.table indexPathForRowAtPoint:pt];
    if (!ip || ip.row < 0 || ip.row >= (NSInteger)self.entries.count) return;
    JBSClipEntry *e = self.entries[(NSUInteger)ip.row];
    [JBSClipStore.shared touchEntry:e];
    UINotificationFeedbackGenerator *fb = [UINotificationFeedbackGenerator new];
    [fb notificationOccurred:UINotificationFeedbackTypeSuccess];
    JBSToastShow(@"已复制");
    JBSQuickLog(@"剪贴板：长按复制 id=%lld", e.entryId);
}

/* 轻点一条：写剪贴板 + 让前台 App 自己把内容插进输入框。
 * 跨进程没法直接调对方的输入框，所以走 JiboPaste 那条 Darwin 通知，
 * App 侧（Sources/JBSAppPaste.m）收到后对第一响应者执行 paste:。 */
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.entries.count) return;
    JBSClipEntry *e = self.entries[(NSUInteger)indexPath.row];
    if (!e.text.length) return;

    [JBSClipStore.shared touchEntry:e];      /* 内部会写 UIPasteboard */
    UINotificationFeedbackGenerator *fb = [UINotificationFeedbackGenerator new];
    [fb notificationOccurred:UINotificationFeedbackTypeSuccess];

    NSString *front = JBSFrontBundleId();
    BOOL hasApp = (front.length
                   && ![front isEqualToString:@"com.apple.springboard"]
                   && ![front hasPrefix:@"com.apple.Preferences"]);
    [self closeTapped];

    if (hasApp) {
        JBSQuickLog(@"剪贴板：粘贴到 %@ id=%lld", front, e.entryId);
        static dispatch_once_t onceAck;
        dispatch_once(&onceAck, ^{
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                JBSClipPasteAck, CFSTR("com.jiboteng.quick/paste.done"), NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately);
            CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                JBSClipPasteAck, CFSTR("com.jiboteng.quick/paste.none"), NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately);
        });
        gJBSPasteAck = 0;

        /* 关键时序：面板刚收起的这一帧，App 还在往前台切，
         * 它的 key window / 第一响应者都还没恢复。以前是紧接着同步 post，
         * 到了 App 那边一律拿不到输入框 —— 表现就是"点了没反应"。
         * 这里等 0.35s 让 App 回来再发。 */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFSTR("com.jiboteng.quick/paste"),
                                                 NULL, NULL, true);
        });

        /* 2 秒还没有回音（App 侧 dylib 没注入 / App 没重启过）就明确告诉用户。 */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (gJBSPasteAck == 1) return;
            if (gJBSPasteAck == 2) {
                JBSToastShow(@"没找到输入框，已复制到剪贴板");
                return;
            }
            JBSToastShow(@"已复制到剪贴板，请长按粘贴");
            JBSQuickLog(@"剪贴板：粘贴无回音（App 侧未加载？）");
        });
    } else {
        /* 桌面/设置页没有输入框，粘贴无处可去，明确告诉用户已在剪贴板里 */
        JBSToastShow(@"已复制到剪贴板");
        JBSQuickLog(@"剪贴板：前台无 App，只复制");
    }
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
 trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)self.entries.count) return nil;
    JBSClipEntry *e = self.entries[(NSUInteger)indexPath.row];
    __weak typeof(self) weak = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                      title:(!self.pinOnly && e.pinned) ? @"移出" : @"删除"
                                                                    handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        /* 「全部」里对已固定条目只移出，收藏里那条要留着；
         * 在「收藏」里删，或者本来就没固定的，才是真删。 */
        BOOL hideOnly = (!weak.pinOnly && e.pinned);
        BOOL ok = hideOnly ? [JBSClipStore.shared hideEntry:e.entryId]
                           : [JBSClipStore.shared deleteEntry:e.entryId];
        [weak reload];
        /* 删完再查一遍：还在就说明这次写库没落盘，明确告诉用户，
         * 不要让人以为"点了没反应"。 */
        if (!ok) {
            for (JBSClipEntry *x in weak.entries) {
                if (x.entryId == e.entryId) {
                    UINotificationFeedbackGenerator *fb = [UINotificationFeedbackGenerator new];
                    [fb notificationOccurred:UINotificationFeedbackTypeError];
                    JBSQuickLog(@"剪贴板：删除后仍在列表里 id=%lld", e.entryId);
                    break;
                }
            }
        }
        done(YES);
    }];
    UIContextualAction *pin = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                      title:e.pinned ? @"取消固定" : @"固定"
                                                                    handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        /* 只改 pinned 一个字段，不把整条文本读出来写回去 —— 大文本没必要动 */
        [JBSClipStore.shared setPinned:!e.pinned entryId:e.entryId];
        [weak reload];
        done(YES);
    }];
    pin.backgroundColor = UIColor.systemBlueColor;
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[del, pin]];
    cfg.performsFirstActionWithFullSwipe = YES;   /* 一滑到底直接删，少一次点击 */
    return cfg;
}

@end

#pragma mark - 弹出

/* 面板跑在自己的窗口里：level 比普通窗口高，但低于系统 alert，
 * 这样它不会盖住"允许粘贴"的系统提示。 */
static UIWindow *gClipWindow = nil;

BOOL JBSQuickOpenClipboardHistory(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ JBSQuickOpenClipboardHistory(); });
        return YES;
    }
    if (gClipWindow) {
        /* 已经开着就当作关闭（再次点击是切换语义） */
        UIWindow *w = gClipWindow;
        gClipWindow = nil;
        w.hidden = YES;
        return YES;
    }
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    if (!scene) {
        /* 兜底 1：任一 windowScene（SpringBoard 里前台态偶尔一瞬间拿不到） */
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
        }
    }
    if (!scene) {
        /* 兜底 2：从现有窗口反查 scene */
        for (UIWindow *win in UIApplication.sharedApplication.windows) {
            if (win.windowScene) { scene = win.windowScene; break; }
        }
    }
    if (!scene) {
        /* 拿不到 scene 就别硬建窗口 —— 建了也不会显示（0.9.0 的坑） */
        JBSQuickLog(@"剪贴板：没有前台 scene（connectedScenes=%lu），放弃弹出",
                    (unsigned long)UIApplication.sharedApplication.connectedScenes.count);
        return NO;
    }
    UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
    w.windowLevel = UIWindowLevelAlert - 1.0;
    w.backgroundColor = UIColor.clearColor;
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    w.rootViewController = vc;
    w.hidden = NO;

    JBSClipPanel *panel = [[JBSClipPanel alloc] initWithFrame:w.bounds];
    panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    panel.onClose = ^{
        UIWindow *cur = gClipWindow;
        gClipWindow = nil;
        [UIView animateWithDuration:0.18 animations:^{
            cur.alpha = 0;
        } completion:^(BOOL finished) {
            cur.hidden = YES;
        }];
    };
    [vc.view addSubview:panel];
    gClipWindow = w;
    JBSQuickLog(@"剪贴板：面板已弹出，%ld 条", (long)[JBSClipStore.shared count]);

    /* 打开面板先主动同步一次粘贴板：轮询是 2 秒一拍，用户"复制完立刻点开"
     * 时那一拍可能还没到，面板会显得少一条。这里补一次，0.45 秒后再刷列表。 */
    [JBSClipStore.shared syncNow];
    __weak JBSClipPanel *weakPanel = panel;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakPanel reload];
    });
    return YES;
}
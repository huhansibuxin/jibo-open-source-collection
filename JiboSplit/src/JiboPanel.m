// 季伯分屏 0.1.0
// 界面是我自己的（侧边短柄 + 面板 + 三模式 + 分类），
// 但「怎么把 App 浮起来 / 怎么上下分屏」全部直接调 src/grace 里那套已验证的实现，
// 不自己再写一遍 sceneView 那一层。
//
// 接入点（都在 grace 里）：
//   gsOpenFloatWindow(CGPoint, bundleId, done)  → 悬浮小窗
//   gsLaunchSplitApp(bundleId, 0)               → 上下分屏
//   gsOpenApplication(bundleId)                 → 全屏打开
//   gsCloseBundle(bundleId)                     → 关掉某一个
//   gsItemsByBundle                             → 当前所有浮窗

#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdarg.h>
#include <signal.h>
#include <unistd.h>
#include <dlfcn.h>
#import "grace/GraceSplit.h"

#define JBColorBlue  [UIColor colorWithRed:0.13 green:0.42 blue:1.00 alpha:1]
#define JBColorBg    [UIColor colorWithRed:0.96 green:0.96 blue:0.98 alpha:1]
#define JBColorCard  [UIColor whiteColor]
#define JBColorText  [UIColor colorWithRed:0.10 green:0.10 blue:0.12 alpha:1]
#define JBColorSub   [UIColor colorWithRed:0.45 green:0.45 blue:0.50 alpha:1]

static NSString *const JBDomain = @"com.jiboteng.split";

static BOOL JBBool(NSString *key, BOOL def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)JBDomain);
    if (!v) return def;
    BOOL r = [(__bridge id)v boolValue];
    CFRelease(v);
    return r;
}

static NSString *JBString(NSString *key, NSString *def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)JBDomain);
    if (!v) return def;
    NSString *r = [(__bridge id)v copy];
    CFRelease(v);
    return r;
}

static void JBSetObject(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)JBDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)JBDomain);
}


static double JBStringFloat(NSString *key);
static void JBHandlePrefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo);
static double clampd(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }
static double JBStringFloat(NSString *key) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)JBDomain);
    if (!v) return 0;
    double r = [(__bridge id)v doubleValue];
    CFRelease(v);
    return r;
}

static NSInteger JBInt(NSString *key, NSInteger def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)JBDomain);
    if (!v) return def;
    NSInteger r = [(__bridge id)v integerValue];
    CFRelease(v);
    return r;
}

static void JBLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *dir = @"/var/mobile/Library/JiboSplit";
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *path = [dir stringByAppendingPathComponent:@"trace.log"];
    NSString *line = [NSString stringWithFormat:@"UI %@\n", body];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) {
        [line writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        return;
    }
    @try {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    } @finally {
        [fh closeFile];
    }
}

#pragma mark - 应用清单

@interface JBApp : NSObject
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) UIImage *icon;
@end

@implementation JBApp
@end

static NSArray *JBLoadApps(void) {
    NSMutableArray *out = [NSMutableArray array];
    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    id ws = [wsClass respondsToSelector:@selector(defaultWorkspace)]
        ? [wsClass performSelector:@selector(defaultWorkspace)] : nil;
    NSArray *all = [ws respondsToSelector:@selector(allInstalledApplications)]
        ? [ws performSelector:@selector(allInstalledApplications)] : nil;
    for (id proxy in all) {
        NSString *bid = [proxy respondsToSelector:@selector(applicationIdentifier)]
            ? [proxy performSelector:@selector(applicationIdentifier)] : nil;
        if (!bid.length) continue;
        BOOL system = NO;
        if ([proxy respondsToSelector:@selector(applicationType)]) {
            id type = [proxy performSelector:@selector(applicationType)];
            NSString *desc = [type respondsToSelector:@selector(description)] ? [type description] : @"";
            if ([desc rangeOfString:@"System"].location != NSNotFound) system = YES;
        }
        if (system) continue;
        JBApp *a = [JBApp new];
        a.bundleId = bid;
        NSString *name = [proxy respondsToSelector:@selector(localizedName)]
            ? [proxy performSelector:@selector(localizedName)] : nil;
        a.name = name.length ? name : bid;
        a.icon = gsAppIcon(bid);
        [out addObject:a];
    }
    [out sortUsingComparator:^NSComparisonResult(JBApp *a, JBApp *b) {
        return [a.name localizedStandardCompare:b.name];
    }];
    return out;
}

#pragma mark - 短柄

@interface JBHandle : UIView
@end

@implementation JBHandle
@end

#pragma mark - 面板

@interface JBPanel : UIView <UITextFieldDelegate>
@property (nonatomic, strong) UIView *dim;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIScrollView *list;
@property (nonatomic, strong) UITextField *search;
@property (nonatomic, strong) UIButton *searchButton;

@property (nonatomic, strong) NSArray *apps;
@property (nonatomic, strong) NSMutableSet *starred;
@property (nonatomic, strong) NSMutableDictionary *categories;   // bid -> @"work"/@"life"
@property (nonatomic, copy) NSString *mode;                       // float / split / full
@property (nonatomic, copy) NSString *tab;                        // star / work / life / all
@property (nonatomic, copy) NSString *filter;

@property (nonatomic) BOOL searchShown;
@property (nonatomic, strong) UIView *tabBg;
@property (nonatomic, strong) UILabel *subLabel;
@property (nonatomic, strong) NSMutableArray *modeCards;
@property (nonatomic, strong) NSMutableArray *tabButtons;
@property (nonatomic, strong) UILabel *hint;
@property (nonatomic, weak) UIWindow *keyRestore;
- (void)warmVisibleApps;
- (UIControl *)jbPillWithSymbol:(NSString *)symbol
                          title:(NSString *)titleText
                          color:(UIColor *)color
                           font:(UIFont *)font
                         height:(CGFloat)height;
- (void)buildSplitWith:(NSString *)first and:(NSString *)second;
- (void)finishSplitWith:(NSString *)first and:(NSString *)second startedAt:(CFTimeInterval)t0;
@property (nonatomic, copy) void (^onDismiss)(void);
@property (nonatomic, copy) NSString *splitFirst;   // 上下分屏：已选中的第一个 App（等第二个）
@property (nonatomic) CGRect cardFrame0;                 // 0.8.10：卡片原始框，键盘收起时还原
@property (nonatomic) BOOL cardLifted;                   // 0.8.10：卡片是否已被键盘顶起来
@property (nonatomic) BOOL keyboardSeen;                     // 0.8.15：键盘是否真的出现过
// 面板收完立刻让短柄回来，别等看门狗
@end

@implementation JBPanel

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    NSString *dm = JBString(@"DefaultMode", @"float");
    self.mode = (dm.length ? dm : @"float");
    NSString *dt = JBString(@"PanelDefaultTab", @"all");
    self.tab = (dt.length ? dt : @"all");
    self.filter = nil;
    NSArray *s = JBString(@"Starred", nil) ? [[JBString(@"Starred", nil) componentsSeparatedByString:@","] mutableCopy] : [NSMutableArray array];
    self.starred = [NSMutableSet setWithArray:s];
    NSDictionary *cat = nil;
    id raw = (__bridge_transfer id)CFPreferencesCopyAppValue(CFSTR("Categories"), (__bridge CFStringRef)JBDomain);
    if ([raw isKindOfClass:[NSDictionary class]]) cat = raw;
    self.categories = cat ? [cat mutableCopy] : [NSMutableDictionary dictionary];
    return self;
}

- (void)build {
    self.backgroundColor = UIColor.clearColor;

    // 压暗底
    UIView *dim = [[UIView alloc] initWithFrame:self.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.28];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismiss)]];
    [self addSubview:dim];
    self.dim = dim;

    // 0.7.29：左右留 10pt，面板基本贴满屏宽，高度按屏幕 0.62 更协调
    CGFloat screenW = self.bounds.size.width;
    CGFloat screenH = self.bounds.size.height;
    // 0.8.35：iPhone 全宽；iPad / 大屏（含横屏）限制最大宽度居中，比例才不会拉变形
    CGFloat maxCardW = screenW > 700 ? 560.0 : screenW - 20.0;
    CGFloat w = maxCardW;
    CGFloat h = screenH * (screenW > 700 ? 0.66 : 0.76);
    CGFloat cardX = round((screenW - w) * 0.5);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(cardX, screenH - h, w, h)];
    card.backgroundColor = JBColorBg;
    card.layer.cornerRadius = 30;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [self addSubview:card];
    self.card = card;
    self.cardFrame0 = card.frame;
    // 0.8.10：面板里搜出键盘一直不显示，是因为这个窗口挂在 StatusBar+3（1003），
    // SpringBoard 自己的键盘窗口级别更低，被这张不透明卡片整块盖住了（QA1813 里说的
    // “keyboard covered by a higher-level window”）。这里听键盘通知：
    // ① 把卡片抬到键盘上方，② 日志打出键盘窗口的类名/级别/坐标，便于确认。
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(jbKeyboardChanged:)
               name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(jbKeyboardChanged:)
               name:UIKeyboardWillShowNotification object:nil];
    [nc addObserver:self selector:@selector(jbKeyboardHide:)
               name:UIKeyboardWillHideNotification object:nil];

    // ===== 0.8.25：面板改成 0.9.3 那套版式（标题/副标题/三个胶囊/三张大卡/底部四项） =====
    // 所有尺寸都按卡片宽度比例算，不同机型上比例一致
    CGFloat pad = round(w * 0.058);          // 左右内边距
    CGFloat titleSize = round(w * 0.058);
    CGFloat subSize = round(w * 0.034);
    CGFloat btnH = round(w * 0.076);
    CGFloat btnSize = round(w * 0.034);
    CGFloat cardsTop = round(w * 0.205);
    // 0.8.36：模式卡高度 = 原高度 − 半个 App 图标高度（用户按截图逐像素要求）
    CGFloat gridEdge = 16, gridGap = 10;
    CGFloat tileW = floor((w - gridEdge * 2 - gridGap * 4) / 5.0);
    CGFloat appIconSide = floor(tileW * 0.56);
    CGFloat cardH = round(w * 0.275) - round(appIconSide * 0.5);
    CGFloat gap = round(w * 0.021);
    CGFloat cw = floor((w - pad * 2 - gap * 2) / 3.0);
    CGFloat cardRadius = round(w * 0.036);
    CGFloat tabH = round(w * 0.100);

    JBLog(@"面板：阶段1 头部");
    // 顶部小横条
    UIView *grab = [[UIView alloc] initWithFrame:CGRectMake((w - round(w * 0.085)) / 2,
                                                            round(w * 0.017),
                                                            round(w * 0.085), round(w * 0.011))];
    grab.backgroundColor = [UIColor colorWithWhite:0.78 alpha:1];
    grab.layer.cornerRadius = grab.bounds.size.height * 0.5;
    [card addSubview:grab];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, round(w * 0.042),
                                                               w * 0.42, titleSize * 1.25)];
    title.text = @"季伯分屏";
    title.font = [UIFont systemFontOfSize:titleSize weight:UIFontWeightBold];
    title.textColor = JBColorText;
    title.adjustsFontSizeToFitWidth = YES;
    title.minimumScaleFactor = 0.8;
    [card addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(pad + 1,
                                                             CGRectGetMaxY(title.frame) + round(w * 0.017),
                                                             w - pad * 2, subSize * 1.4)];
    sub.text = @"选一个应用，以小窗浮在桌面上";
    sub.font = [UIFont systemFontOfSize:subSize weight:UIFontWeightRegular];
    sub.textColor = [UIColor colorWithWhite:0.52 alpha:1];
    [card addSubview:sub];
    self.subLabel = sub;

    // 右上三个带图标的胶囊：搜索 / 结束 / 关闭
    NSArray *btnSymbols = @[@"magnifyingglass", @"power", @"xmark"];
    NSArray *btnTitles  = @[@"搜索", @"结束", @"关闭"];
    NSArray *btnSels    = @[@"toggleSearch", @"endAll", @"closeTapped"];
    NSArray *btnColors  = @[JBColorBlue,
                            [UIColor colorWithRed:0.93 green:0.31 blue:0.29 alpha:1],
                            [UIColor colorWithWhite:0.55 alpha:1]];
    JBLog(@"面板：阶段2 胶囊");
    CGFloat bx = w - pad;
    NSMutableArray *pills = [NSMutableArray array];
    UIFont *pillFont = [UIFont systemFontOfSize:btnSize weight:UIFontWeightMedium];
    for (NSInteger i = 2; i >= 0; i--) {
        UIControl *pill = nil;
        @try {
            pill = [self jbPillWithSymbol:btnSymbols[i]
                                    title:btnTitles[i]
                                    color:btnColors[i]
                                     font:pillFont
                                   height:btnH];
        } @catch (NSException *e) {
            // 图标做不出来就退化成纯文字胶囊，绝不连累整个面板
            JBLog(@"面板：胶囊图标失败 %@ - %@", e.name, e.reason);
            pill = [[UIControl alloc] initWithFrame:CGRectZero];
        }
        if (!pill) pill = [[UIControl alloc] initWithFrame:CGRectZero];
        if (pill.subviews.count == 0) {
            pill.backgroundColor = [UIColor whiteColor];
            pill.layer.cornerRadius = btnH * 0.5;
            pill.layer.borderWidth = 0.5;
            pill.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.06].CGColor;
            UILabel *pl = [UILabel new];
            pl.text = btnTitles[i];
            pl.font = pillFont;
            pl.textColor = btnColors[i];
            pl.userInteractionEnabled = NO;
            CGSize ts = [btnTitles[i] sizeWithAttributes:@{NSFontAttributeName: pillFont}];
            pill.frame = CGRectMake(0, 0, ceil(ts.width) + btnH * 0.9, btnH);
            pl.frame = CGRectMake(0, 0, pill.bounds.size.width, btnH);
            pl.textAlignment = NSTextAlignmentCenter;
            [pill addSubview:pl];
        }
        CGRect pf = pill.frame;
        pf.origin = CGPointMake(bx - pf.size.width, round(w * 0.040));
        pill.frame = pf;
        [pill addTarget:self action:NSSelectorFromString(btnSels[i])
     forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:pill];
        bx = CGRectGetMinX(pf) - round(w * 0.020);
        if (i == 0) self.searchButton = (UIButton *)pill;
    }
    (void)pills;

    // 搜索框（默认隐藏，位置在卡片区）
    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(pad, cardsTop,
                                                                    w - pad * 2, round(w * 0.095))];
    tf.backgroundColor = [UIColor whiteColor];
    tf.layer.cornerRadius = round(w * 0.026);
    tf.placeholder = @"搜索应用";
    tf.font = [UIFont systemFontOfSize:round(w * 0.037)];
    tf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 36)];
    tf.leftViewMode = UITextFieldViewModeAlways;
    tf.delegate = self;
    tf.hidden = YES;
    tf.returnKeyType = UIReturnKeySearch;
    [tf addTarget:self action:@selector(searchChanged:) forControlEvents:UIControlEventEditingChanged];
    [card addSubview:tf];
    self.search = tf;

    JBLog(@"面板：阶段3 模式卡");
    // 三模式大卡
    NSArray *titles = @[@"上下分屏", @"悬浮小窗", @"全屏打开"];
    NSArray *descs = @[@"两边对照", @"随手打开", @"整个屏幕"];
    NSArray *icons = @[@"square.split.1x2", @"square.on.square", @"arrow.up.right.square"];
    NSArray *modes = @[@"split", @"float", @"full"];
    self.modeCards = [NSMutableArray array];
    CGFloat iconSide = round(w * 0.072);
    for (NSInteger i = 0; i < 3; i++) {
        UIView *c = [[UIView alloc] initWithFrame:CGRectMake(pad + i * (cw + gap),
                                                             cardsTop, cw, cardH)];
        c.backgroundColor = [UIColor whiteColor];
        c.layer.cornerRadius = cardRadius;
        c.layer.cornerCurve = kCACornerCurveContinuous;
        c.layer.borderWidth = 1;
        c.layer.borderColor = [UIColor colorWithWhite:0.93 alpha:1].CGColor;
        c.layer.shadowColor = [UIColor blackColor].CGColor;
        c.layer.shadowOpacity = 0.05;
        c.layer.shadowRadius = 10.0;
        c.layer.shadowOffset = CGSizeMake(0, 3.0);
        c.tag = 700 + i;   // 只给卡片自己用；内容控件用 6xx，绝不和卡片号撞
        [c addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                       action:@selector(modeTapped:)]];
        [card addSubview:c];

        CGFloat descH = round(w * 0.036);
        CGFloat titleH = round(w * 0.045);
        CGFloat descY = cardH - descH - round(w * 0.032);
        CGFloat titleY = descY - titleH - round(w * 0.006);
        CGFloat iconY = round((titleY - iconSide) / 2.0);
        if (iconY < round(w * 0.026)) iconY = round(w * 0.026);
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake((cw - iconSide) / 2,
                                                                       iconY,
                                                                       iconSide, iconSide)];
        @try {
            UIImageSymbolConfiguration *cfg =
                [UIImageSymbolConfiguration configurationWithPointSize:iconSide
                                                                weight:UIImageSymbolWeightRegular];
            iv.image = [UIImage systemImageNamed:icons[i]];
            iv.preferredSymbolConfiguration = cfg;
        } @catch (NSException *e) {
            JBLog(@"面板：模式卡图标失败 %@ - %@", e.name, e.reason);
        }
        iv.tintColor = JBColorText;
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.tag = 601;
        iv.userInteractionEnabled = NO;
        [c addSubview:iv];

        UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(0, titleY, cw, titleH)];
        t.text = titles[i];
        t.font = [UIFont systemFontOfSize:round(w * 0.040) weight:UIFontWeightSemibold];
        t.textAlignment = NSTextAlignmentCenter;
        t.textColor = JBColorText;
        t.tag = 602;
        [c addSubview:t];

        UILabel *d = [[UILabel alloc] initWithFrame:CGRectMake(0, descY, cw, descH)];
        d.text = descs[i];
        d.font = [UIFont systemFontOfSize:round(w * 0.029) weight:UIFontWeightRegular];
        d.textAlignment = NSTextAlignmentCenter;
        d.textColor = [UIColor colorWithWhite:0.55 alpha:1];
        d.tag = 603;
        [c addSubview:d];

        objc_setAssociatedObject(c, "mode", modes[i], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self.modeCards addObject:c];
    }

    JBLog(@"面板：阶段4 分类");
    // 底部分类四项
    CGFloat tabY = cardsTop + cardH + round(w * 0.045);
    UIView *tabBg = [[UIView alloc] initWithFrame:CGRectMake(pad, tabY, w - pad * 2, tabH)];
    tabBg.backgroundColor = [UIColor colorWithWhite:0.945 alpha:1];
    tabBg.layer.borderWidth = 0.5;
    tabBg.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.03].CGColor;
    tabBg.layer.cornerRadius = tabH * 0.5;
    tabBg.layer.cornerCurve = kCACornerCurveContinuous;
    [card addSubview:tabBg];
    self.tabBg = tabBg;

    NSArray *tabNames = @[@"常用", @"工作", @"生活", @"全部"];
    NSArray *tabKeys = @[@"star", @"work", @"life", @"all"];
    CGFloat inset = round(w * 0.010);
    CGFloat tw = floor((tabBg.bounds.size.width - inset * 2) / 4.0);
    self.tabButtons = [NSMutableArray array];
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(inset + i * tw, inset, tw,
                             tabBg.bounds.size.height - inset * 2);
        b.layer.cornerRadius = b.bounds.size.height * 0.5;
        [b setTitle:tabNames[i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:round(w * 0.035) weight:UIFontWeightMedium];
        [b addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(b, "tab", tabKeys[i], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [tabBg addSubview:b];
        [self.tabButtons addObject:b];
    }

    JBLog(@"面板：阶段5 列表");
    // 列表
    CGFloat listY = tabY + tabH + round(w * 0.024);
    UIScrollView *list = [[UIScrollView alloc] initWithFrame:CGRectMake(0, listY, w, h - listY - round(w * 0.03))];
    list.alwaysBounceVertical = YES;
    list.showsVerticalScrollIndicator = NO;
    [card addSubview:list];
    self.list = list;

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(0, h - round(w * 0.052), w, round(w * 0.036))];
    hint.text = @"点应用直接开始 · 点空白处收起";
    hint.font = [UIFont systemFontOfSize:10.5];
    hint.textColor = [UIColor colorWithWhite:0.62 alpha:1];
    hint.textAlignment = NSTextAlignmentCenter;
    [card addSubview:hint];
    self.hint = hint;

    [self reload];
    [self refreshModeCards];
    [self refreshTabs];
}

#pragma mark 数据

- (void)reload {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSArray *apps = JBLoadApps();
        dispatch_async(dispatch_get_main_queue(), ^{
            self.apps = apps;
            JBLog(@"应用 %lu 个", (unsigned long)apps.count);
            [self buildRows];
        });
    });
}

- (NSArray *)visibleApps {
    NSMutableArray *out = [NSMutableArray array];
    for (JBApp *a in self.apps) {
        if (self.filter.length) {
            if ([a.name rangeOfString:self.filter options:NSCaseInsensitiveSearch].location == NSNotFound &&
                [a.bundleId rangeOfString:self.filter options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        }
        if ([self.tab isEqualToString:@"star"] && ![self.starred containsObject:a.bundleId]) continue;
        if ([self.tab isEqualToString:@"work"] && ![self.categories[a.bundleId] isEqualToString:@"work"]) continue;
        if ([self.tab isEqualToString:@"life"] && ![self.categories[a.bundleId] isEqualToString:@"life"]) continue;
        [out addObject:a];
    }
    return out;
}

- (NSInteger)columns {
    NSInteger c = JBInt(@"Columns", 0);
    if (c <= 0) {
        CGFloat lw = self.list.bounds.size.width;
        c = lw > 520 ? 6 : (lw > 470 ? 5 : 4);   // 0.8.35：按面板实际宽度挑 4/5/6 列
    }
    if (c < 1) c = 1;
    if (c > 5) c = 5;
    return c;
}

- (void)buildRows {
    for (UIView *v in self.list.subviews) [v removeFromSuperview];
    NSArray *apps = [self visibleApps];
    CGFloat w = self.list.bounds.size.width;
    NSInteger cols = [self columns];
    if (cols <= 1) {
        [self buildListRows:apps width:w];
    } else {
        [self buildGridRows:apps width:w cols:cols];
    }
    if (!apps.count) {
        UILabel *empty = [[UILabel alloc] initWithFrame:CGRectMake(20, 30, w - 40, 60)];
        empty.text = ([self.tab isEqualToString:@"all"] ? @"没有可列出的应用" : @"这个分类还没有应用\n点应用右上角的小星可以归类");
        empty.numberOfLines = 2;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.font = [UIFont systemFontOfSize:13];
        empty.textColor = JBColorSub;
        [self.list addSubview:empty];
    }
}

- (void)buildListRows:(NSArray *)apps width:(CGFloat)w {
    CGFloat rowH = 62;
    CGFloat gap = 8;
    CGFloat y = 2;
    NSInteger idx = 0;
    for (JBApp *a in apps) {
        UIView *row = [[UIView alloc] initWithFrame:CGRectMake(20, y, w - 40, rowH)];
        row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.92];
        row.layer.cornerRadius = 18;
        row.layer.cornerCurve = kCACornerCurveContinuous;
        row.tag = 900 + idx;
        if ([self.mode isEqualToString:@"split"] && [self.splitFirst isEqualToString:a.bundleId]) {
            row.backgroundColor = [UIColor colorWithRed:0.87 green:0.93 blue:1 alpha:1];
            row.layer.borderWidth = 2;
            row.layer.borderColor = JBColorBlue.CGColor;
        }
        [row addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rowTapped:)]];
        objc_setAssociatedObject(row, "bid", a.bundleId, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        UIImageView *icon = [[UIImageView alloc] initWithImage:a.icon];
        icon.frame = CGRectMake(14, (rowH - 38) / 2, 38, 38);
        icon.layer.cornerRadius = 9;
        icon.clipsToBounds = YES;
        icon.userInteractionEnabled = NO;
        [row addSubview:icon];

        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(64, 0, w - 40 - 64 - 56, rowH)];
        name.text = a.name;
        name.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        name.textColor = JBColorText;
        name.userInteractionEnabled = NO;
        [row addSubview:name];

        UIButton *star = [UIButton buttonWithType:UIButtonTypeCustom];
        star.frame = CGRectMake(w - 40 - 52, (rowH - 36) / 2, 36, 36);
        BOOL on = [self.starred containsObject:a.bundleId];
        [star setImage:[UIImage systemImageNamed:on ? @"star.fill" : @"star"]
              forState:UIControlStateNormal];
        star.tintColor = on ? JBColorBlue : [UIColor colorWithWhite:0.80 alpha:1];
        [star addTarget:self action:@selector(starTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(star, "bid", a.bundleId, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [row addSubview:star];

        [self.list addSubview:row];
        y += rowH + gap;
        idx++;
    }
    self.list.contentSize = CGSizeMake(w, MAX(y, self.list.bounds.size.height));
}

- (void)buildGridRows:(NSArray *)apps width:(CGFloat)w cols:(NSInteger)cols {
    // 0.8.33：按参考图改成「白底圆角方砖 + 右上角星 + 砖下方名字」的五列网格
    CGFloat side = 16;
    CGFloat gap = 10;
    CGFloat cw = floor((w - side * 2 - gap * (cols - 1)) / cols);
    CGFloat tile = cw;
    CGFloat rowGap = 16;
    CGFloat cellH = tile + 26;
    CGFloat iconSide = floor(tile * 0.56);
    NSInteger idx = 0;
    for (JBApp *a in apps) {
        NSInteger col = idx % cols;
        NSInteger row = idx / cols;
        CGRect f = CGRectMake(side + col * (cw + gap), 2 + row * (cellH + rowGap), cw, cellH);
        UIView *cell = [[UIView alloc] initWithFrame:f];
        cell.backgroundColor = UIColor.clearColor;
        [cell addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                       action:@selector(rowTapped:)]];
        // 0.8.47：这里原来挂了一个 0 秒长按做「按下即预启动」，但它会让同一格子上的
        // 点击手势永远输掉竞争（长按一按下就 Began，tap 被判失败），结果就是
        // 全屏模式下点卡片**完全没有反应**，连 rowTapped 都不进。删掉，预启动改由
        // 面板打开时的 warmVisibleApps 统一做，点击手感优先。
        objc_setAssociatedObject(cell, "bid", a.bundleId, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        BOOL picked = [self.mode isEqualToString:@"split"] &&
                      [self.splitFirst isEqualToString:a.bundleId];
        UIView *tileView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tile, tile)];
        tileView.userInteractionEnabled = NO;
        tileView.backgroundColor = [UIColor whiteColor];
        tileView.layer.cornerRadius = round(tile * 0.22);
        tileView.layer.cornerCurve = kCACornerCurveContinuous;
        tileView.layer.borderWidth = picked ? 2 : 0.5;
        tileView.layer.borderColor = (picked ? JBColorBlue
                                             : [UIColor colorWithWhite:0.92 alpha:1]).CGColor;
        if (picked) tileView.backgroundColor = [UIColor colorWithRed:0.906 green:0.945 blue:1 alpha:1];
        [cell addSubview:tileView];

        UIImageView *icon = [[UIImageView alloc] initWithImage:a.icon];
        icon.frame = CGRectMake(round((tile - iconSide) / 2), round((tile - iconSide) / 2),
                                iconSide, iconSide);
        icon.layer.cornerRadius = iconSide * 0.225;
        icon.layer.cornerCurve = kCACornerCurveContinuous;
        icon.clipsToBounds = YES;
        icon.userInteractionEnabled = NO;
        [tileView addSubview:icon];

        // 右上角小星（点一下归类），浮在砖的角上
        BOOL on = [self.starred containsObject:a.bundleId];
        CGFloat ss = MAX(20.0, round(tile * 0.30));
        UIButton *star = [UIButton buttonWithType:UIButtonTypeCustom];
        star.frame = CGRectMake(tile - ss + 4, -4, ss, ss);
        [star setImage:[UIImage systemImageNamed:on ? @"star.fill" : @"star"]
              forState:UIControlStateNormal];
        star.tintColor = on ? [UIColor colorWithRed:1.0 green:0.72 blue:0.10 alpha:1]
                            : [UIColor colorWithWhite:0.80 alpha:1];
        star.imageEdgeInsets = UIEdgeInsetsMake(2, 2, 2, 2);
        [star addTarget:self action:@selector(starTapped:) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(star, "bid", a.bundleId, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell addSubview:star];

        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(-3, tile + 4, cw + 6, 18)];
        name.text = a.name;
        name.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
        name.textColor = JBColorText;
        name.textAlignment = NSTextAlignmentCenter;
        name.numberOfLines = 1;
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        name.userInteractionEnabled = NO;
        [cell addSubview:name];

        [self.list addSubview:cell];
        idx++;
    }
    NSInteger rows = (apps.count + cols - 1) / cols;
    CGFloat total = 2 + rows * (cellH + rowGap) + 6;
    self.list.contentSize = CGSizeMake(w, MAX(total, self.list.bounds.size.height));
}


#pragma mark 交互

// 0.8.23：面板停在「全屏打开」时，悄悄把当前列表最靠前的几个 App 先在后台拉起来
// （__ActivateSuspended，不抢前台）。等用户真点的时候，进程已经在内存里，
// 只剩一次前台切换——冷启动那 1~2 秒就被提前吃掉了。
static CFTimeInterval JBLastWarmAt = 0;

// 0.8.25：右上胶囊按钮＝左图标＋右文字，浅灰底、全圆角（跟 0.9.3 面板一致）
- (UIControl *)jbPillWithSymbol:(NSString *)symbol
                          title:(NSString *)titleText
                          color:(UIColor *)color
                           font:(UIFont *)font
                         height:(CGFloat)height {
    UIControl *pill = [[UIControl alloc] initWithFrame:CGRectZero];
    pill.backgroundColor = [UIColor whiteColor];
    pill.layer.cornerRadius = height * 0.5;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.borderWidth = 0.5;
    pill.layer.borderColor = [UIColor colorWithWhite:0 alpha:0.06].CGColor;

    CGFloat iconSide = round(height * 0.44);
    CGFloat gapX = round(height * 0.10);
    CGFloat lead = round(height * 0.42);
    CGSize ts = [titleText sizeWithAttributes:@{NSFontAttributeName: font}];
    CGFloat total = lead + iconSide + gapX + ceil(ts.width) + lead;

    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:iconSide
                                                        weight:UIImageSymbolWeightSemibold];
    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    iv.preferredSymbolConfiguration = cfg;
    iv.tintColor = color;
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.userInteractionEnabled = NO;
    iv.frame = CGRectMake(lead, (height - iconSide) / 2.0, iconSide, iconSide);

    UILabel *label = [UILabel new];
    label.text = titleText;
    label.font = font;
    label.textColor = color;
    label.userInteractionEnabled = NO;
    label.frame = CGRectMake(CGRectGetMaxX(iv.frame) + gapX, 0,
                             ceil(ts.width) + 2, height);

    pill.frame = CGRectMake(0, 0, total, height);
    [pill addSubview:iv];
    [pill addSubview:label];
    return pill;
}

- (void)warmVisibleApps {
    if (![self.mode isEqualToString:@"full"]) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - JBLastWarmAt < 8.0) return;       // 8 秒内不重复预热（0.8.39：从 20 秒收紧，换 tab 也能预热）
    JBLastWarmAt = now;
    NSInteger warmed = 0;
    // 0.8.39：只预热当前这个分页里真的看得见的 App（以前是按 bundleId 全表随机抓三个，白预热）
    NSArray *list = [self visibleApps];
    for (JBApp *a in list) {
        if (warmed >= 6) break;                  // 0.8.39：3 → 6，多备几块，「点了立刻开」几率更高
        NSString *bid = a.bundleId;
        if (!bid.length) continue;
        if (gsItemsByBundle[bid] != nil) continue;      // 我们手上已有窗口，不用预热
        if (JBPidForBundleFast(bid) > 1) continue;      // 已经在跑
        gsPrewarmApp(bid);
        warmed++;
    }
    if (warmed > 0) JBLog(@"全屏模式：后台预启动 %ld 个 App", (long)warmed);
}

- (void)modeTapped:(UITapGestureRecognizer *)g {
    NSString *m = objc_getAssociatedObject(g.view, "mode");
    if (!m.length) return;
    self.mode = m;
    if (![m isEqualToString:@"split"]) self.splitFirst = nil;
    [self refreshModeCards];
    [self buildRows];
    if ([m isEqualToString:@"full"]) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [weakSelf warmVisibleApps]; });
    }
}

- (void)refreshModeCards {
    NSArray *modes = @[@"split", @"float", @"full"];
    for (NSInteger i = 0; i < self.modeCards.count; i++) {
        UIView *c = self.modeCards[i];
        BOOL on = [modes[i] isEqualToString:self.mode];
        c.backgroundColor = on ? [UIColor colorWithRed:0.906 green:0.945 blue:1.0 alpha:1]
                               : [UIColor whiteColor];
        c.layer.borderWidth = on ? 2 : 1;
        c.layer.borderColor = (on ? JBColorBlue
                                  : [UIColor colorWithWhite:0.92 alpha:1]).CGColor;
        UIView *iv0 = [c viewWithTag:601];
        if ([iv0 isKindOfClass:[UIImageView class]])
            ((UIImageView *)iv0).tintColor = on ? JBColorBlue : JBColorText;
        UIView *t0 = [c viewWithTag:602];
        if ([t0 isKindOfClass:[UILabel class]])
            ((UILabel *)t0).textColor = on ? JBColorBlue : JBColorText;
        UIView *d0 = [c viewWithTag:603];
        if ([d0 isKindOfClass:[UILabel class]])
            ((UILabel *)d0).textColor = on ? [UIColor colorWithRed:0.42 green:0.53 blue:0.75 alpha:1]
                                           : [UIColor colorWithWhite:0.55 alpha:1];
    }
    [self updateHint];
}

- (void)tabTapped:(UIButton *)b {
    NSString *t = objc_getAssociatedObject(b, "tab");
    if (!t.length) return;
    self.tab = t;
    [self refreshTabs];
    [self buildRows];
}

- (void)refreshTabs {
    NSArray *keys = @[@"star", @"work", @"life", @"all"];
    for (NSInteger i = 0; i < self.tabButtons.count; i++) {
        UIButton *b = self.tabButtons[i];
        BOOL on = [keys[i] isEqualToString:self.tab];
        b.backgroundColor = on ? JBColorBlue : UIColor.clearColor;
        [b setTitleColor:(on ? UIColor.whiteColor : [UIColor colorWithWhite:0.42 alpha:1])
               forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:b.titleLabel.font.pointSize
                                               weight:(on ? UIFontWeightSemibold : UIFontWeightMedium)];
    }
}

// 全屏打开：走 SpringBoard 自己的激活接口，比 LSApplicationWorkspace 快一个量级；
// 0.6 秒后进程还没起来，再退到 LS 兜底一次，避免个别 App 激活不认。
// 清理以前版本在桌面留下的「分屏记录」网页剪辑（只认指向本机 18094 /hxssplit 的那些）
static void JBCleanSplitRecords(void) {
    NSString *dir = @"/var/mobile/Library/WebClips";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
    NSInteger removed = 0;
    for (NSString *name in items) {
        if (![name hasSuffix:@".webclip"]) continue;
        NSString *path = [dir stringByAppendingPathComponent:name];
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:
                              [path stringByAppendingPathComponent:@"Info.plist"]];
        BOOL ours = NO;
        for (id v in dict.allValues) {
            if ([v isKindOfClass:[NSString class]] && [v rangeOfString:@"hxssplit"].location != NSNotFound) {
                ours = YES;
                break;
            }
            if ([v isKindOfClass:[NSURL class]]) {
                NSString *sv = [(NSURL *)v absoluteString];
                if ([sv rangeOfString:@"hxssplit"].location != NSNotFound) { ours = YES; break; }
            }
        }
        if (!ours) continue;
        if ([fm removeItemAtPath:path error:NULL]) removed++;
    }
    if (removed > 0) {
        gsNoteInstalledWebClipsChanged();
        JBLog(@"已清理桌面分屏记录 %ld 个", (long)removed);
    }
}

static int JBPidForBundle(NSString *bid);

// 走系统自己的启动服务（SpringBoard 进程里最可靠的一条）：SBSLaunchApplicationWithIdentifier
static void JBLaunchViaSBS(NSString *bid) {
    typedef int (*JBLaunchFn)(CFStringRef, Boolean);
    static JBLaunchFn fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        void *h = dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices",
                         RTLD_NOW);
        if (h) {
            fn = (JBLaunchFn)dlsym(h, "SBSLaunchApplicationWithIdentifier");
            if (!fn) fn = (JBLaunchFn)dlsym(h, "SBSLaunchApplicationWithIdentifierAndLaunchOptions");
        }
    }
    if (fn) {
        @try { fn((__bridge CFStringRef)bid, false); } @catch (NSException *e) {}
    }
}

// 0.8.2：全屏打开要更快。上一版虽然只发一次启动，但每 0.15 秒都用
// JBPidForBundle 去枚举「所有应用」查 pid —— allApplications 在应用多的时候单次要几十毫秒，
// 十几次连打就把主线程堵住，表现就是点了之后卡一阵才弹出。
// 现在改成按 bundleId 直接取那一个应用对象（字典查找，微秒级），且只探 5 次（0.15→0.75 秒）。
static int JBPidForBundleFast(NSString *bid) {
    if (!bid.length) return 0;
    @try {
        Class c = NSClassFromString(@"SBApplicationController");
        if (!c) return 0;
        id ctrl = ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInstance));
        if (![ctrl respondsToSelector:@selector(applicationWithBundleIdentifier:)]) return 0;
        id app = ((id (*)(id, SEL, id))objc_msgSend)(ctrl,
                    @selector(applicationWithBundleIdentifier:), bid);
        if (!app) return 0;
        if ([app respondsToSelector:@selector(processState)]) {
            id ps = ((id (*)(id, SEL))objc_msgSend)(app, @selector(processState));
            if (ps && [ps respondsToSelector:@selector(pid)])
                return ((int (*)(id, SEL))objc_msgSend)(ps, @selector(pid));
        }
        return 1;          // 对象在就当成进程在，不再多问
    } @catch (NSException *e) {
    }
    return 0;
}

// 0.8.6：全屏打开卡顿的真正来源不是“枚举应用”，是 gsActivateApp 走的
// SBUIController -activateApplication: —— App 没在跑时它要等场景就绪才返回，
// 等于把 SpringBoard 主线程按住，表现就是“点了之后僵一下才进 App”。
// 现在启动/前置一律先走 LaunchServices 的 openApplicationWithBundleID:（异步、立即返回），
// 只有 1.2 秒还拉不起来时才用老接口兜底一次。
static void JBWatchLaunch(NSString *bid, int left) {
    if (!bid.length || left <= 0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        int pid = JBPidForBundleFast(bid);
        if (pid > 0) {
            if (left == 8) gsOpenApplication(bid);   // 进程已起：再补一次前置（异步）
            return;
        }
        if (left == 1) {
            JBLog(@"全屏打开 %@ 1.2s 无进程，改用老接口兜底", bid);
            gsActivateApp(bid);
            return;
        }
        JBWatchLaunch(bid, left - 1);
    });
}

// 0.8.20：盖布一直盖到 App 真的到前台（或 4 秒超时）再淡出
static void JBWatchCover(NSString *bid, int left) {
    if (!bid.length) return;
    static NSMutableDictionary *starts = nil;
    if (!starts) starts = [NSMutableDictionary dictionary];
    if (left >= 50) starts[bid] = @(CACurrentMediaTime());
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (gsAppIsForeground(bid) || left <= 1) {
            NSNumber *st = starts[bid];
            if (st) {
                JBLog(@"全屏 %@ 到前台用时=%.0fms（撤盖布）", bid,
                      (CACurrentMediaTime() - st.doubleValue) * 1000.0);
                [starts removeObjectForKey:bid];
            }
            gsHideLaunchCover(bid);
            return;
        }
        JBWatchCover(bid, left - 1);
    });
}

// 0.8.37：换 App 前先把上一个「托管全屏」收掉。否则它那扇窗（层 999）会一直压在
// 新打开的 App 上面，看着就像整屏冻住了、切不出去。
static void JBExitFullscreenIfOther(NSString *bid) {
    NSString *fb = gsFullscreenBundle;
    if (!fb.length) return;
    if (bid.length && [fb isEqualToString:bid]) return;
    JBLog(@"切到 %@：先收掉全屏 %@", bid.length ? bid : @"(无)", fb);
    gsCloseItemForBundle(fb);
}

static void JBOpenFullscreen(NSString *bid) {
    if (!bid.length) return;
    JBRemember(bid);
    // 0.8.38：全屏改成「真的让系统把 App 开到前台」。
    // 之前那套自己开窗铺满虽然当帧就满屏，但被托管的场景在系统眼里不在前台，
    // 上滑回桌面/进多任务/压状态栏全是死的，用户被整屏困住（0.8.36、0.8.37 都没解决）。
    // 现在：收掉我们自己的托管窗 → 盖上盖布 → 请系统前台打开 App。
    // 打开后就是一普通全屏 App，手势、多任务、状态栏全原生，不会再被困住。
    JBExitFullscreenIfOther(bid);
    if (gsItemsByBundle[bid] != nil) {
        JBLog(@"全屏打开 %@：先收掉托管窗再交还系统", bid);
        gsCloseItemForBundle(bid);
    }
    if (gsIsDirectFullscreen(bid)) gsExitDirectFullscreen();
    double t0 = CFAbsoluteTimeGetCurrent();
    // 0.8.39：进程已经在后台就别盖盖布了——前台切换只要一两百毫秒，
    // 盖布反而多一次「闪一下再淡出」，看着更慢。
    BOOL warm = JBPidForBundleFast(bid) > 1;
    if (!warm) gsShowLaunchCover(bid);
    gsOpenNativeFullscreen(bid);
    if (!warm) JBWatchCover(bid, 50);        // 冷启动：到前台（或 2.5 秒）再撤盖布
    JBLog(@"全屏打开 %@ 走系统前台通道（%@，%.0fms 发出）", bid,
          warm ? @"热启动" : @"冷启动", (CFAbsoluteTimeGetCurrent() - t0) * 1000.0);
}

static NSString *JBPendingSplit = nil;   // 上下分屏：等着配对的第一个应用
// 0.8.18：分屏开过的那两个 App 单独记一份。以前「结束」只认 gsSplitTopBundleId/
// gsSplitBottomBundleId，分屏一旦收掉（或被切到后台）这两个就变 nil，点结束等于没点。
static NSMutableArray *JBSplitSet = nil;

static void JBSplitRemember(NSString *first, NSString *second) {
    if (!JBSplitSet) JBSplitSet = [NSMutableArray array];
    for (NSString *bid in @[first ?: @"", second ?: @""]) {
        if (!bid.length) continue;
        [JBSplitSet removeObject:bid];
        [JBSplitSet addObject:bid];
    }
    while (JBSplitSet.count > 6) [JBSplitSet removeObjectAtIndex:0];
}
static NSMutableSet *JBOpenSet = nil;    // 我们开过的 App（「结束」要把它们全杀掉）

static void JBRemember(NSString *bid) {
    if (!bid.length) return;
    if (!JBOpenSet) JBOpenSet = [NSMutableSet set];
    [JBOpenSet addObject:bid];
}

static int JBPidForBundle(NSString *bid) {
    int pid = 0;
    @try {
        Class c = NSClassFromString(@"SBApplicationController");
        id ctrl = nil;
        if ([c respondsToSelector:@selector(sharedInstance)])
            ctrl = ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInstance));
        NSArray *all = nil;
        if ([ctrl respondsToSelector:@selector(allApplications)])
            all = ((id (*)(id, SEL))objc_msgSend)(ctrl, @selector(allApplications));
        for (id app in all) {
            NSString *b = nil;
            if ([app respondsToSelector:@selector(bundleIdentifier)])
                b = ((id (*)(id, SEL))objc_msgSend)(app, @selector(bundleIdentifier));
            if (![b isEqualToString:bid]) continue;
            id ps = nil;
            if ([app respondsToSelector:@selector(processState)])
                ps = ((id (*)(id, SEL))objc_msgSend)(app, @selector(processState));
            if (ps) pid = ((int (*)(id, SEL))objc_msgSend)(ps, @selector(pid));
            break;
        }
    } @catch (NSException *e) {
        JBLog(@"取 pid 异常：%@", e.reason);
    }
    if (pid <= 0) pid = gsTouchPidForBundle(bid);
    return pid;
}

- (void)openFloatOrReuse:(NSString *)bid done:(void (^)(void))done {
    JBExitFullscreenIfOther(bid);
    if (gsItemsByBundle[bid] != nil) {
        JBLog(@"%@ 已经是浮窗，直接用", bid);
        JBRemember(bid);
        if (done) done();
        return;
    }
    CGPoint spot = CGPointMake(self.bounds.size.width * 0.45, self.bounds.size.height * 0.35);
    gsOpenFloatWindow(spot, bid, ^(NSString *error) {
        if (error.length) {
            JBLog(@"浮窗失败：%@ %@", bid, error);
            gsShowToast(error, 0, 2);
            return;
        }
        JBLog(@"浮窗成功：%@", bid);
        JBRemember(bid);
        if (done) done();
    });
}

- (void)updateHint {
    NSString *t;
    NSString *sub;
    if ([self.mode isEqualToString:@"split"]) {
        if (self.splitFirst.length) {
            NSString *nm = self.splitFirst;
            for (JBApp *a in self.apps) {
                if ([a.bundleId isEqualToString:self.splitFirst]) { nm = a.name; break; }
            }
            t = [NSString stringWithFormat:@"已选「%@」· 再点一个放下半屏（点它自己再取消）", nm];
        } else {
            t = @"上下分屏：先点一个当上半屏，再点一个当下半屏";
        }
        sub = @"选两个应用，上下分屏对照";
    } else if ([self.mode isEqualToString:@"full"]) {
        t = @"点应用直接开始 · 以整屏方式打开";
        sub = @"选一个应用，直接全屏打开";
    } else {
        t = @"点应用直接开始 · 点四周收起";
        sub = @"选一个应用，以小窗浮在桌面上";
    }
    if ([self.mode isEqualToString:@"split"] && self.splitFirst.length) {
        sub = @"再选一个应用，凑成上下分屏";
    }
    self.hint.text = t;
    if (sub.length) self.subLabel.text = sub;
}

// 上下分屏：点第一个只做选中，点第二个直接把两个 App 铺成上下分屏。
// 用 gsLaunchSplitPartner 静默起窗（窗口建好但先藏起来），不弹悬浮小窗、不跳一次浮窗再切分屏。
static void JBForceShowSplitWindows(NSString *a, NSString *b) {
    for (NSString *bundleId in @[a, b]) {
        id item = gsItemsByBundle[bundleId];
        UIView *w = [item valueForKey:@"window"];
        if (![w isKindOfClass:[UIView class]]) continue;
        [w.layer removeAllAnimations];
        w.alpha = 1;
        w.hidden = NO;
    }
}

// 0.8.22：分屏起窗改成两半并行。以前是先等 A 的场景就绪、再开始拉 B，
// 冷启动时就是 A 的 1~2 秒 + B 的 1~2 秒；并行之后总耗时≈慢的那一个。
// 另外失败会重试一轮（常见失败是「该 App 正在主屏前台」或场景 7.5 秒没起来）。
- (void)buildSplitWith:(NSString *)first and:(NSString *)second {
    if (!first.length || !second.length) return;
    JBExitFullscreenIfOther(first);
    CFTimeInterval t0 = CACurrentMediaTime();
    __block NSString *errA = nil;
    __block NSString *errB = nil;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    gsLaunchSplitPartner(first, ^(NSString *error) {
        errA = error;
        dispatch_group_leave(group);
    });
    dispatch_group_enter(group);
    gsLaunchSplitPartner(second, ^(NSString *error) {
        errB = error;
        dispatch_group_leave(group);
    });
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (errA.length || errB.length) {
            JBLog(@"分屏起窗失败：%@ / %@（用时 %.0fms）", errA ?: @"ok", errB ?: @"ok",
                  (CACurrentMediaTime() - t0) * 1000.0);
            NSString *msg = errA.length ? errA : errB;
            if ([msg containsString:@"主屏"]) {
                gsShowToast(@"切一下 App 再试，正在重试…", 0, 1);
                gsScheduleHomePress();
            }
            // 重试一轮（只重试失败那一半，成功的直接复用窗口）
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                __block NSString *e2A = nil;
                __block NSString *e2B = nil;
                dispatch_group_t g2 = dispatch_group_create();
                dispatch_group_enter(g2);
                gsLaunchSplitPartner(first, ^(NSString *e) { e2A = e; dispatch_group_leave(g2); });
                dispatch_group_enter(g2);
                gsLaunchSplitPartner(second, ^(NSString *e) { e2B = e; dispatch_group_leave(g2); });
                dispatch_group_notify(g2, dispatch_get_main_queue(), ^{
                    NSString *m2 = e2A.length ? e2A : e2B;
                    if (m2.length) {
                        JBLog(@"分屏重试仍失败：%@", m2);
                        gsShowToast(m2, 0, 2);
                        return;
                    }
                    [self finishSplitWith:first and:second startedAt:t0];
                });
            });
            return;
        }
        [self finishSplitWith:first and:second startedAt:t0];
    });
}

- (void)finishSplitWith:(NSString *)first and:(NSString *)second startedAt:(CFTimeInterval)t0 {
    NSString *err = gsStartSplit(first, second);
    if (err.length) {
        JBLog(@"上下分屏失败：%@", err);
        gsShowToast(err, 0, 2);
        return;
    }
    JBForceShowSplitWindows(first, second);
    gsLayoutSplitWindows();
    JBSplitRemember(first, second);
    JBLog(@"上下分屏已开 %@ / %@（总用时 %.0fms）", first, second,
          (CACurrentMediaTime() - t0) * 1000.0);
    gsShowToast(@"上下分屏已开", 0, 2);
}

- (void)splitPicked:(NSString *)bid {
    if (!bid.length) return;
    if (!self.splitFirst.length) {
        self.splitFirst = bid;
        [self buildRows];
        [self updateHint];
        return;
    }
    if ([self.splitFirst isEqualToString:bid]) {
        self.splitFirst = nil;             // 再点自己一次就取消选择
        [self buildRows];
        [self updateHint];
        return;
    }
    NSString *a = self.splitFirst;
    self.splitFirst = nil;
    JBPendingSplit = nil;
    JBLog(@"上下分屏：%@ + %@", a, bid);
    JBRemember(a);
    JBRemember(bid);
    JBSplitRemember(a, bid);
    [self dismiss];
    gsShowToast(@"正在生成上下分屏…", 0, 1);
    [self buildSplitWith:a and:bid];
}

- (void)startSplitWith:(NSString *)bid {
    NSString *pending = JBPendingSplit;
    BOOL hasFirst = pending.length && ![pending isEqualToString:bid];
    [self dismiss];
    if (!hasFirst) {
        JBPendingSplit = bid;
        gsShowToast(@"已选上半屏，再点一个应用放下半屏", 0, 2);
        return;
    }
    gsShowToast(@"正在生成上下分屏…", 0, 1);
    JBPendingSplit = nil;
    [self buildSplitWith:pending and:bid];
}

- (void)rowTapped:(UITapGestureRecognizer *)g {
    NSString *bid = objc_getAssociatedObject(g.view, "bid");
    if (!bid.length) return;
    JBLog(@"开始 %@ 模式=%@", bid, self.mode);
    if ([self.mode isEqualToString:@"split"]) {
        [self splitPicked:bid];
        return;
    }
    BOOL full = ![self.mode isEqualToString:@"float"];
    if (full) {
        // 全屏打开：先把启动发出去，再让面板淡出 —— 两件事并行，
        // 不用等 0.18 秒的收起动画放完才开始拉 App（这一步又快 0.2 秒）。
        JBRemember(bid);
        JBOpenFullscreen(bid);
        [self dismiss];
        return;
    }
    [self dismiss];
    [self openFloatOrReuse:bid done:nil];
}

// 0.8.40：按下即预启动（只对「全屏打开」模式，冷进程才拉，限流走 gsPrewarmApp 自己那套）
- (void)cellPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (![self.mode isEqualToString:@"full"]) return;
    NSString *bid = objc_getAssociatedObject(g.view, "bid");
    if (!bid.length) return;
    if (gsItemsByBundle[bid] != nil) return;
    if (JBPidForBundleFast(bid) > 1) return;
    gsPrewarmApp(bid);
    JBLog(@"全屏：按下即预启动 %@", bid);
}

- (void)rowLongPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSString *bid = objc_getAssociatedObject(g.view, "bid");
    if (!bid.length) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak JBPanel *weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"设为工作" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        weakSelf.categories[bid] = @"work";
        [weakSelf saveCategories];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"设为生活" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        weakSelf.categories[bid] = @"life";
        [weakSelf saveCategories];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"清除分类" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [weakSelf.categories removeObjectForKey:bid];
        [weakSelf saveCategories];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    UIViewController *vc = [self topViewController];
    if (vc) [vc presentViewController:sheet animated:YES completion:nil];
}

- (void)saveCategories {
    JBSetObject(@"Categories", self.categories);
    [self buildRows];
}

- (void)starTapped:(UIButton *)b {
    NSString *bid = objc_getAssociatedObject(b, "bid");
    if (!bid.length) return;
    [self showCategoryPickerFor:bid];
}

// 卡内自绘的归类选择层（不用 UIAlertController，避免被高层卡片压在下层）
- (void)showCategoryPickerFor:(NSString *)bid {
    if ([self viewWithTag:950]) return;      // 已经开着一个
    NSString *name = bid;
    for (JBApp *a in self.apps) if ([a.bundleId isEqualToString:bid]) { name = a.name; break; }

    UIControl *mask = [[UIControl alloc] initWithFrame:self.bounds];
    mask.tag = 950;
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];
    [mask addTarget:self action:@selector(hideCategoryPicker) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:mask];

    CGFloat w = MIN(self.bounds.size.width - 56, 320);
    NSArray *titles = @[@"常用（收藏）", @"工作", @"生活"];
    NSArray *keys = @[@"star", @"work", @"life"];
    CGFloat rowH = 50, pad = 16;
    CGFloat h = pad + 46 + rowH * 3 + 52 + 12;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake((self.bounds.size.width - w) / 2,
                                                          (self.bounds.size.height - h) / 2, w, h)];
    box.tag = 951;
    box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.99];
    box.layer.cornerRadius = 22;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    [self addSubview:box];

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, pad - 4, w - pad * 2, 20)];
    t.text = [NSString stringWithFormat:@"把「%@」放到", name];
    t.font = [UIFont systemFontOfSize:13];
    t.textColor = JBColorSub;
    t.textAlignment = NSTextAlignmentCenter;
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    [box addSubview:t];

    NSString *cur = [self.categories[bid] isKindOfClass:[NSString class]] ? self.categories[bid] : nil;
    for (NSInteger i = 0; i < 3; i++) {
        NSString *k = keys[i];
        BOOL on = [k isEqualToString:@"star"] ? [self.starred containsObject:bid] : [cur isEqualToString:k];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.frame = CGRectMake(pad, pad + 40 + i * rowH, w - pad * 2, rowH - 6);
        btn.backgroundColor = on ? [JBColorBlue colorWithAlphaComponent:0.12] : [UIColor colorWithWhite:0.96 alpha:1];
        btn.layer.cornerRadius = 14;
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        btn.titleEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 0);
        [btn setTitle:titles[i] forState:UIControlStateNormal];
        [btn setTitleColor:(on ? JBColorBlue : JBColorText) forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:16 weight:(on ? UIFontWeightSemibold : UIFontWeightRegular)];
        objc_setAssociatedObject(btn, "bid", bid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(btn, "cat", k, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [btn addTarget:self action:@selector(categoryPicked:) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:btn];
        if (on) {
            UILabel *check = [[UILabel alloc] initWithFrame:CGRectMake(w - pad - 40, 0, 30, btn.bounds.size.height)];
            check.text = @"\u2713";
            check.textAlignment = NSTextAlignmentRight;
            check.textColor = JBColorBlue;
            check.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
            check.userInteractionEnabled = NO;
            [btn addSubview:check];
        }
    }

    UIButton *clr = [UIButton buttonWithType:UIButtonTypeSystem];
    clr.frame = CGRectMake(pad, pad + 40 + rowH * 3 + 4, w - pad * 2, 40);
    [clr setTitle:@"清除归类" forState:UIControlStateNormal];
    [clr setTitleColor:JBColorSub forState:UIControlStateNormal];
    clr.titleLabel.font = [UIFont systemFontOfSize:14];
    objc_setAssociatedObject(clr, "bid", bid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [clr addTarget:self action:@selector(categoryCleared:) forControlEvents:UIControlEventTouchUpInside];
    [box addSubview:clr];

    box.alpha = 0;
    box.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        box.alpha = 1;
        box.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)hideCategoryPicker {
    UIView *mask = [self viewWithTag:950];
    UIView *box = [self viewWithTag:951];
    [mask removeFromSuperview];
    [UIView animateWithDuration:0.13 animations:^{
        box.alpha = 0;
    } completion:^(BOOL finished) {
        [box removeFromSuperview];
    }];
}

- (void)categoryPicked:(UIButton *)b {
    NSString *bid = objc_getAssociatedObject(b, "bid");
    NSString *k = objc_getAssociatedObject(b, "cat");
    if (!bid.length || !k.length) return;
    if ([k isEqualToString:@"star"]) {
        [self.starred addObject:bid];
        [self.categories removeObjectForKey:bid];
    } else {
        self.categories[bid] = k;
        [self.starred removeObject:bid];
    }
    JBSetObject(@"Starred", [[self.starred allObjects] componentsJoinedByString:@","]);
    [self saveCategories];
    [self hideCategoryPicker];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)categoryCleared:(UIButton *)b {
    NSString *bid = objc_getAssociatedObject(b, "bid");
    if (!bid.length) return;
    [self.starred removeObject:bid];
    [self.categories removeObjectForKey:bid];
    JBSetObject(@"Starred", [[self.starred allObjects] componentsJoinedByString:@","]);
    [self saveCategories];
    [self hideCategoryPicker];
}

- (void)layoutForSearch {
    BOOL s = self.searchShown;
    CGFloat w = self.card.bounds.size.width;
    CGFloat h = self.card.bounds.size.height;
    self.search.hidden = !s;
    self.subLabel.hidden = s;
    for (UIView *c in self.modeCards) c.hidden = s;
    self.tabBg.hidden = s;
    CGFloat listY = s ? (CGRectGetMaxY(self.search.frame) + round(w * 0.03))
                      : (CGRectGetMaxY(self.tabBg.frame) + round(w * 0.024));
    self.list.frame = CGRectMake(0, listY, w, h - listY - 30);
    self.hint.hidden = s;
    [self buildRows];
}

- (void)jbKeyboardChanged:(NSNotification *)note {
    if (!self.searchShown) return;
    CGRect end = CGRectZero;
    id v = note.userInfo[UIKeyboardFrameEndUserInfoKey];
    if ([v isKindOfClass:[NSValue class]]) end = [v CGRectValue];
    if (CGRectIsEmpty(end)) return;
    CGRect kb = [self convertRect:end fromView:nil];
    if (!CGRectIsEmpty(kb)) self.keyboardSeen = YES;
    CGFloat overlap = CGRectGetMaxY(self.bounds) - CGRectGetMinY(kb);
    NSMutableString *info = [NSMutableString string];
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        NSString *cls = NSStringFromClass([w class]);
        if ([cls rangeOfString:@"Keyboard" options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        [info appendFormat:@"%@(级别=%.0f 隐藏=%d) ", cls, (double)w.windowLevel, w.hidden];
    }
    JBLog(@"键盘：%@ 卡片底=%.0f 重叠=%.0f 键盘窗=%@",
          NSStringFromCGRect(kb), CGRectGetMaxY(self.card.frame), overlap,
          info.length ? info : @"没找到");
    [self jbLiftCardForKeyboard:(overlap > 40 ? CGRectGetMinY(kb) : 0)];
}

- (void)jbKeyboardHide:(NSNotification *)note {
    if (!self.cardLifted) return;
    JBLog(@"键盘：收起，卡片还原");
    [self jbLiftCardForKeyboard:0];
}

- (void)jbLiftCardForKeyboard:(CGFloat)keyboardTop {
    BOOL need = keyboardTop > 200;
    if (need == self.cardLifted) {
        if (!need) return;
    }
    CGRect f = self.cardFrame0;
    if (need) {
        CGFloat bottom = keyboardTop - 8;
        f.size.height = MAX(300, bottom - f.origin.y);
    }
    self.cardLifted = need;
    [UIView animateWithDuration:0.24 animations:^{
        self.card.frame = f;
    } completion:^(BOOL finished) {
        [self layoutForSearch];
    }];
}

- (void)toggleSearch {
    self.searchShown = !self.searchShown;
    if (self.searchShown) {
        [self layoutForSearch];
        // 0.8.7：这里以前只 becomeFirstResponder 一次，窗口还没真正拿到 key 时
        // 这次调用会直接失败、键盘就再也不出来。改成先确保 key、失败就短间隔重试几次。
        [self jbFocusSearch:0];
    } else {
        self.filter = nil;
        self.search.text = @"";
        self.keyboardSeen = NO;
        [self.search resignFirstResponder];
        [self layoutForSearch];
    }
}

- (void)jbFocusSearch:(NSInteger)tryCount {
    if (!self.searchShown || !self.search) return;
    UIWindow *w = self.search.window ?: self.window;
    // 0.8.15：搜索期间把窗口再压到最底层（正常窗口之上、但低于任何键盘/系统窗），
    // 并走 makeKeyAndVisible —— SpringBoard 里只 makeKeyWindow 有时不会真正拿到输入会话。
    if (w) {
        w.windowLevel = UIWindowLevelNormal + 1;
        [w makeKeyAndVisible];
    }
    BOOL ok = NO;
    @try { ok = [self.search becomeFirstResponder]; } @catch (NSException *e) {}
    @try { [self.search reloadInputViews]; } @catch (NSException *e) {}
    BOOL kbShown = self.keyboardSeen;
    JBLog(@"搜索：取键盘 第%ld次 key=%d 成功=%d 键盘已出现=%d 层级=%.0f",
          (long)tryCount + 1, w.isKeyWindow, ok, kbShown, (double)w.windowLevel);
    if ((!ok || !kbShown) && tryCount < 8) {
        [self performSelector:@selector(jbFocusSearchRetry:) withObject:@(tryCount + 1)
                   afterDelay:0.2];
    }
}

- (void)jbFocusSearchRetry:(NSNumber *)n {
    if (!self.searchShown) return;
    [self jbFocusSearch:n.integerValue];
}

- (void)searchChanged:(UITextField *)tf {
    self.filter = tf.text;
    [self buildRows];
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf {
    [tf resignFirstResponder];
    return YES;
}

- (void)closeTapped {
    // 0.8.38：万一还留着托管全屏（老状态/异常路径），点「关闭」先把人放出来
    NSString *fb = gsFullscreenBundle;
    if (fb.length) {
        JBLog(@"面板关闭：先退出全屏 %@", fb);
        gsCloseItemForBundle(fb);
        gsShowToast(@"已退出全屏", 0, 2);
    }
    NSString *side = JBBool(@"HandleRight", YES) ? @"右" : @"左";
    gsShowToast([NSString stringWithFormat:@"面板已收起 · 从%@边缘向内轻扫可再打开", side], 0, 2);
    [self dismiss];
}

// 0.8.18：杀一个 App 的进程。App 已经切到后台也要能杀 —— 所以 pid 走
// SBApplicationController 按 bundleId 直查（后台在跑的应用同样在列表里），
// 查不到再退到慢路径。杀完 0.35 秒复查一次，还活着就再来一遍，最多 4 轮。
static void JBAssassinate(NSString *bid, NSInteger attempt, void (^done)(BOOL killed)) {
    if (!bid.length) { if (done) done(NO); return; }
    int pid = JBPidForBundleFast(bid);
    if (pid <= 1) pid = 0;
    if (pid == 0) pid = JBPidForBundle(bid);
    if (pid <= 1) {
        JBLog(@"结束 %@：没找到在跑的进程（第%ld轮）", bid, (long)attempt);
        if (attempt >= 4) { if (done) done(YES); return; }   // 本来就没在跑，也算结束
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ JBAssassinate(bid, attempt + 1, done); });
        return;
    }
    kill(pid, SIGKILL);
    JBLog(@"结束 %@ pid=%d（第%ld轮）", bid, pid, (long)attempt);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        int still = JBPidForBundle(bid);
        if (still > 1) {
            JBLog(@"结束 %@ 还在跑 pid=%d，再杀", bid, still);
            if (attempt >= 4) { if (done) done(NO); return; }
            JBAssassinate(bid, attempt + 1, done);
            return;
        }
        if (done) done(YES);
    });
}

- (void)endAll {
    // 0.8.20：按作者要求，「结束」= 杀掉我们开过的所有 App 的进程
    // （浮窗、上下分屏、全屏，全都算），不再只挑分屏那两个。
    NSMutableArray *targets = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *bid) {
        if (bid.length && ![targets containsObject:bid]) [targets addObject:bid];
    };
    for (NSString *bid in gsItemsByBundle.allKeys) {
        _G573996df *item = gsItemsByBundle[bid];
        add(item.bundleId ?: bid);
    }
    for (NSString *bid in JBOpenSet) add(bid);
    for (NSString *bid in JBSplitSet) add(bid);
    add(gsSplitTopBundleId);
    add(gsSplitBottomBundleId);
    if (gsFullscreenBundle.length) add(gsFullscreenBundle);
    JBLog(@"结束：共 %lu 个目标 = %@", (unsigned long)targets.count, targets);
    if (targets.count == 0) {
        gsShowToast(@"当前没有我们开着的应用，无需结束", 0, 2);
        [self dismiss];
        return;
    }
    // 先把我们的窗口全收掉（窗口挂在已死的场景上会黑屏/卡桌面），再逐个杀进程
    for (NSString *bid in targets) {
        gsCloseBundle(bid);
    }
    [JBOpenSet removeAllObjects];
    [JBSplitSet removeAllObjects];
    NSUInteger total = targets.count;
    __block NSUInteger failed = 0;
    for (NSString *bid in targets) {
        JBAssassinate(bid, 1, ^(BOOL ok) {
            if (!ok) failed++;
        });
    }
    gsShowToast([NSString stringWithFormat:@"已结束 %lu 个应用", (unsigned long)total], 0, 2);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        JBLog(@"结束完成：共 %lu 个，失败 %lu 个", (unsigned long)total, (unsigned long)failed);
    });
    [self dismiss];
}

- (void)dismiss {
    self.splitFirst = nil;
    [self.search resignFirstResponder];
    if (self.keyRestore && !self.keyRestore.hidden) [self.keyRestore makeKeyWindow];
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 0;
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
        void (^cb)(void) = self.onDismiss;
        if (cb) cb();
    }];
}

- (UIViewController *)topViewController {
    UIWindow *key = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (w.isKeyWindow && !w.hidden) key = w;
        }
    }
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

@end

#pragma mark - 常驻层

static UIColor *JBColorFromHex(NSString *hex, CGFloat alpha) {
    if (!hex.length) return [UIColor colorWithWhite:0.07 alpha:alpha];
    NSString *h = [hex stringByReplacingOccurrencesOfString:@"#" withString:@""];
    if (h.length == 3) {
        h = [NSString stringWithFormat:@"%c%c%c%c%c%c",
             [h characterAtIndex:0], [h characterAtIndex:0],
             [h characterAtIndex:1], [h characterAtIndex:1],
             [h characterAtIndex:2], [h characterAtIndex:2]];
    }
    unsigned int v = 0;
    if (![[NSScanner scannerWithString:h] scanHexInt:&v] || h.length < 6)
        return [UIColor colorWithWhite:0.07 alpha:alpha];
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0
                           alpha:alpha];
}

@interface JBHandleView : UIView
@property (nonatomic, strong) UIColor *barColor;
@property (nonatomic) BOOL sideRight;
@property (nonatomic) CGFloat barW;
@property (nonatomic) CGFloat barH;
@end

@implementation JBHandleView

// 热区 28×96（整块可拖可点），可见胶囊 7×48 画在最靠边那一侧
- (void)drawRect:(CGRect)rect {
    [super drawRect:rect];
    UIColor *base = self.barColor ?: [UIColor colorWithWhite:0.07 alpha:0.6];
    CGFloat bw = self.barW > 1 ? self.barW : 7.0;
    CGFloat bh = MIN(self.barH > 1 ? self.barH : 48.0, CGRectGetHeight(self.bounds) - 4.0);
    CGFloat bx = self.sideRight ? (CGRectGetWidth(self.bounds) - bw - 1.5) : 1.5;
    CGRect bar = CGRectMake(bx, (CGRectGetHeight(self.bounds) - bh) / 2.0, bw, bh);
    UIBezierPath *capsule = [UIBezierPath bezierPathWithRoundedRect:bar cornerRadius:bw / 2.0];
    [base setFill];
    [capsule fill];
    // 内侧浅色细线，深浅壁纸都能认出来
    CGRect in = CGRectInset(bar, 2.0, 8.0);
    if (in.size.width > 0.5 && in.size.height > 3) {
        UIBezierPath *line = [UIBezierPath bezierPathWithRoundedRect:in cornerRadius:in.size.width / 2.0];
        [[UIColor colorWithWhite:1.0 alpha:0.66] setFill];
        [line fill];
    }
}

- (void)setBarColor:(UIColor *)c {
    _barColor = c;
    [self setNeedsDisplay];
}

- (void)setSideRight:(BOOL)r {
    _sideRight = r;
    [self setNeedsDisplay];
}
@end

// 透明触摸窗口：默认整窗透传，只有短柄热区（以及展开后的面板/环形菜单）接触摸，
// 不挡键盘、按钮和滚动。
@interface JBWindow : UIWindow
@property (nonatomic, weak) UIView *passthroughExcept;
@property (nonatomic, weak) UIView *passthroughExtra;   // 分屏分隔条也放行
@property (nonatomic) BOOL modalOpen;
@end

@implementation JBWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    // 命中的是窗口本身或它的空根视图，就说明这块地方什么都没画，必须透传；
    // 以前 modalOpen 时无条件返回 super，面板一收就留下一层整屏吞触摸的窗口（表现为屏幕锁死）。
    UIView *root = self.rootViewController.view;
    if (!v || v == self || v == root) return nil;
    if (self.modalOpen) return v;
    UIView *h = self.passthroughExcept;
    if (h && !h.hidden && h.superview) {
        CGPoint p = [h convertPoint:point fromView:self];
        if (CGRectContainsPoint(h.bounds, p)) return v;
    }
    UIView *x = self.passthroughExtra;
    if (x && !x.hidden && x.superview) {
        CGPoint p = [x convertPoint:point fromView:self];
        if (CGRectContainsPoint(x.bounds, p)) return v;
    }
    return nil;                      // 其它地方一律透传
}

@end

// 短柄专用热区窗口：窗口本身就是热区，自带 scene；窗口内除热区外的区域一律穿透回桌面，
// 否则拖动时扩成整条边缘会吞掉桌面滚动和系统边缘手势。
@interface JBHotWindow : UIWindow
@property (nonatomic, weak) UIView *hot;
@end

@implementation JBHotWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (!v) return nil;
    if (v == self || v == self.rootViewController.view) return nil;   // 背景穿透
    if (self.hot && ([v isDescendantOfView:self.hot] || v == self.hot)) return v;
    return nil;
}

@end

@interface JBSplitUI : NSObject
@property (nonatomic) BOOL booted;
@property (nonatomic) BOOL engineLoaded;
@property (nonatomic) NSInteger bootTries;
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) JBHandleView *handle;
@property (nonatomic, strong) UIScreenEdgePanGestureRecognizer *edgeGesture;
@property (nonatomic, strong) JBPanel *panel;
@property (nonatomic, strong) UIWindow *handleWindow;   // 短柄专用窄窗口（0.3.0 就是用独立窗口才显示出来）
@property (nonatomic) BOOL handleDragging;        // 拖动时窗口扩成整条边缘
@property (nonatomic, strong) UIView *hotView;       // 热区（比视觉短柄大）
@property (nonatomic, strong) UIView *handleBar;     // 视觉短柄（专用窗口里）
@property (nonatomic, strong) UIView *backupBar;
      // 上下分屏的中间拖动条（自己画，不依赖引擎）

@property (nonatomic, strong) NSTimer *splitTimer;
@property (nonatomic, weak) UIWindow *mirrorHost;   // 真正可见的系统窗口（状态栏那层）     // 备用短柄（画在主窗口上，防止专用窗口被系统吃掉）
@property (nonatomic) CGSize lastScreenSize;
@property (nonatomic) CGFloat handleCenterY;
@property (nonatomic) CGFloat handleCenterX;   // 0..1 屏幕宽度比例（0.8.31 起短柄可自由拖到任意位置）
@property (nonatomic) CGFloat dragStartX;
@property (nonatomic) BOOL centerXLoaded;
@property (nonatomic) BOOL centerLoaded;
@property (nonatomic) CGFloat dragStartY;
@property (nonatomic) BOOL dragStartLoaded;
@property (nonatomic) BOOL remounted;
@property (nonatomic) BOOL sweepOpened;              // 一次手势只触发一次内扫                  // 拖动时窗口扩成整条边缘，手指滑出去也不丢触摸
@property (nonatomic, strong) UIView *quick;      // 环形快捷菜单
@property (nonatomic) CGFloat dragStartMidY;
@property (nonatomic) CGFloat dragInward;
@property (nonatomic, weak) UIWindow *prevKeyWindow;
@property (nonatomic, copy) NSString *side;
@property (nonatomic) CGFloat handleRatio;   // 0..1 屏幕高度比例
@property (nonatomic) CGFloat handleLength;  // 长边像素
@property (nonatomic, copy) NSString *handleHex;
@property (nonatomic, copy) NSString *handleHex2;   // 渐变档的第二个颜色，纯色档为空
@property (nonatomic) CGFloat handleAlpha;
@end

@interface JBQuickController : UIView
@property (nonatomic, copy) void (^onPick)(JBApp *app);
@property (nonatomic, strong) NSArray *apps;
@property (nonatomic) CGPoint anchor;
+ (instancetype)presentIn:(UIView *)host anchor:(CGPoint)anchor apps:(NSArray *)apps
                   onPick:(void (^)(JBApp *))pick;
- (void)dismissQuick;
- (void)buildRing;
@end

@interface JBSplitUI (QuickRing)
- (void)jbShowQuickRingAt:(CGPoint)p;
- (void)jbOpenBundle:(NSString *)bid;
@end

@implementation JBSplitUI

+ (instancetype)shared {
    static JBSplitUI *s;
    if (!s) s = [JBSplitUI new];
    return s;
}

- (UIWindowScene *)scene {
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive)
            return (UIWindowScene *)s;
    }
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]]) return (UIWindowScene *)s;
    }
    return nil;
}

- (void)loadHandlePrefs {
    self.side = JBBool(@"HandleRight", YES) ? @"right" : @"left";
    self.handleRatio = clampd(JBBool(@"HandleYSet", NO) ? (CGFloat)JBStringFloat(@"HandleY") : 0.5, 0.06, 0.94);
    double len = JBStringFloat(@"HandleLength");
    self.handleLength = clampd(len > 1 ? len : 68.0, 40.0, 220.0);
    self.handleHex = JBString(@"HandleColor", @"111111");
    self.handleHex2 = JBString(@"HandleColor2", nil);
    CGFloat a = JBBool(@"HandleAlphaSet", NO) ? (CGFloat)JBStringFloat(@"HandleAlpha") : 0.55;
    self.handleAlpha = clampd(a, 0.15, 1.0);
}

- (void)boot {
    if (self.window) return;                     // 已经建好，不用再管
    self.bootTries += 1;
    if (!self.engineLoaded) {
        self.engineLoaded = YES;
        @try {
            gsLoadPreferences();   // 引擎靠它读自己的缩放等偏好，构造器停用后由我们主动调一次
        } @catch (NSException *e) {
            JBLog(@"引擎初始化异常：%@", e);
        }
    }
    UIWindowScene *ws = [self scene];
    if (!ws && self.bootTries >= 12) {
        JBLog(@"启动：12 次仍无 windowScene，改用旧式 UIWindow 兜底");
    } else if (!ws) {
        JBLog(@"启动：第 %ld 次没拿到 windowScene，1 秒后再试", (long)self.bootTries);
        if (self.bootTries < 90) {
            [self performSelector:@selector(boot) withObject:nil afterDelay:1.0];
        }
        return;
    }
    @try {
    CGSize scr = [UIScreen mainScreen].bounds.size;

    JBWindow *win = ws ? [[JBWindow alloc] initWithWindowScene:ws]
                       : [[JBWindow alloc] initWithFrame:CGRectMake(0, 0, scr.width, scr.height)];
    win.frame = CGRectMake(0, 0, scr.width, scr.height);
    win.windowLevel = UIWindowLevelStatusBar + 3;
    win.backgroundColor = UIColor.clearColor;
    UIViewController *vc = [UIViewController new];
    UIView *root = [[UIView alloc] initWithFrame:win.bounds];
    root.backgroundColor = UIColor.clearColor;
    root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    vc.view = root;
    win.rootViewController = vc;
    win.hidden = NO;
    self.window = win;
    win.frame = CGRectMake(0, 0, scr.width, scr.height);   // attach 之后再补一次，防止 bounds 是 0
    self.booted = YES;
    JBSetObject(@"JBWindowOK", @YES);
    JBLog(@"启动：窗口已建好 level=%.0f 第%ld次", (double)win.windowLevel, (long)self.bootTries);

    [self loadHandlePrefs];
    [self refreshHandle];

    [self healHandleIfNeeded];
    [self normalizeModes];
    for (NSInteger i = 1; i <= 5; i++) {
        [self performSelector:@selector(recheckHandle) withObject:nil afterDelay:(double)i];
    }

    // 边缘向内轻扫呼出（单独 try，别把后面的注册带崩）
    @try {
        UIScreenEdgePanGestureRecognizer *edge =
            [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped:)];
        edge.edges = UIRectEdgeLeft | UIRectEdgeRight;
        edge.cancelsTouchesInView = NO;
        [root addGestureRecognizer:edge];
        self.edgeGesture = edge;
        [self applySweep];
    } @catch (NSException *e) {
        JBLog(@"边缘轻扫手势没加上：%@", e.reason);
    }

    JBLog(@"启动：短柄 %@ 长度%.0f 比例%.2f 显示开关=%@ 轻扫=%@",
          self.side, self.handleLength, self.handleRatio,
          JBBool(@"ShowHandle", YES) ? @"开" : @"关",
          JBBool(@"SweepEdge", YES) ? @"开" : @"关");
    JBLog(@"启动：短柄窗=%@ 颜色=%@ alpha=%.2f Enabled=%@",
          self.hotView ? NSStringFromCGRect(self.hotView.frame) : @"无",
          self.handleHex, (double)self.handleAlpha,
          JBBool(@"Enabled", YES) ? @"开" : @"关");

    // 一眼确认注入成功
    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectMake(16, scr.height * 0.40, scr.width - 32, 64)];
    BOOL vis = (self.hotView && !self.hotView.hidden && self.hotView.superview != nil);
    toast.text = [NSString stringWithFormat:@"季伯分屏 0.7.17 已加载\n短柄%@ %@",
                  vis ? @"已显示" : @"未显示",
                  self.hotView ? NSStringFromCGRect(self.hotView.frame) : @"无短柄"];
    toast.numberOfLines = 3;
toast.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.textColor = UIColor.whiteColor;
    toast.backgroundColor = [UIColor colorWithWhite:0 alpha:0.88];
    toast.layer.cornerRadius = 14;
    toast.layer.borderWidth = 1.5;
    toast.layer.borderColor = JBColorBlue.CGColor;
    toast.clipsToBounds = YES;
    [root addSubview:toast];
    [toast performSelector:@selector(removeFromSuperview) withObject:nil afterDelay:4.0];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self,
                                    JBHandlePrefsChanged, CFSTR("com.jiboteng.split/changed"),
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

    [NSTimer scheduledTimerWithTimeInterval:4.0 target:self selector:@selector(jbWatchdog)
                                   userInfo:nil repeats:YES];
    [self jbStartSplitBarTimer];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        JBCleanSplitRecords();
    });

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(jbRelayout)
                                                 name:UIDeviceOrientationDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(jbRelayout)
                                                 name:UIApplicationDidChangeStatusBarFrameNotification object:nil];
    } @catch (NSException *e) {
        JBLog(@"启动异常：%@ %@", e.name, e.reason);
    }
}

static void JBHandlePrefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                 const void *object, CFDictionaryRef userInfo) {
    JBSplitUI *ui = (__bridge JBSplitUI *)observer;
    [ui normalizeModes];
    [ui loadHandlePrefs];
    [ui applyHandle];
    [ui applySweep];
}

- (void)applySweep {
    // 全屏边缘手势会和系统手势抢触摸，这里恒关；「向内滑」统一从短柄热区识别
    if (!self.edgeGesture) return;
    self.edgeGesture.enabled = NO;
}

- (void)edgeSwiped:(UIScreenEdgePanGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    CGPoint p = [g locationInView:self.window];
    JBLog(@"边缘轻扫：环形菜单 (%.0f,%.0f)", p.x, p.y);
    [self jbShowQuickRingAt:p];
}

- (void)normalizeModes {
    BOOL sp = JBBool(@"ModeSplit", NO);
    BOOL fl = JBBool(@"ModeFloat", YES);
    BOOL fu = JBBool(@"ModeFull", NO);
    NSString *cur = JBString(@"DefaultMode", @"float");
    NSString *pick = nil;
    if (sp && ![cur isEqualToString:@"split"]) pick = @"split";
    else if (fl && ![cur isEqualToString:@"float"]) pick = @"float";
    else if (fu && ![cur isEqualToString:@"full"]) pick = @"full";
    if (!pick.length) return;
    JBSetObject(@"DefaultMode", pick);
    JBSetObject(@"ModeSplit", @([pick isEqualToString:@"split"]));
    JBSetObject(@"ModeFloat", @([pick isEqualToString:@"float"]));
    JBSetObject(@"ModeFull", @([pick isEqualToString:@"full"]));
    JBLog(@"默认模式改成 %@", pick);
}

#pragma mark - 短柄（照 JBSQuickController 的手柄实现重写）

- (void)recheckHandle {
    if (!self.window) {
        JBLog(@"复查：窗口不在了");
        JBSetObject(@"JBHandleShown", @NO);
        return;
    }
    if (!self.hotView) {
        JBLog(@"复查：短柄视图没了，重建");
        [self refreshHandle];
    }
    BOOL show = JBBool(@"Enabled", YES) && JBBool(@"ShowHandle", YES);
    if (show && self.hotView.hidden && !self.panel.superview) {
        self.hotView.hidden = NO;
        [self layoutHandle];
    }
    BOOL visible = show && self.hotView && !self.hotView.hidden && self.hotView.superview != nil &&
                   CGRectGetWidth(self.hotView.frame) > 1;
    JBLog(@"复查：短柄=%@ 层=%.0f 可见=%@ 在视图里=%@ 面板=%@",
          self.hotView ? NSStringFromCGRect(self.hotView.frame) : @"无",
          (double)self.window.windowLevel, visible ? @"是" : @"否",
          (self.hotView.superview != nil) ? @"是" : @"否",
          self.panel.superview ? @"开" : @"关");
    JBSetObject(@"JBHandleShown", @(visible));
}

- (void)healHandleIfNeeded {
    NSString *ver = JBString(@"JBHealVer", @"");
    if ([ver isEqualToString:@"0.7.17"]) return;
    if (!JBBool(@"Enabled", YES)) { JBLog(@"自愈：启用被关掉，强制打开"); JBSetObject(@"Enabled", @YES); }
    if (!JBBool(@"ShowHandle", YES)) { JBLog(@"自愈：显示短柄被关掉，强制打开"); JBSetObject(@"ShowHandle", @YES); }
    JBSetObject(@"JBHealVer", @"0.7.17");
    [self refreshHandle];
}

- (void)refreshHandle {
    if (!self.window) return;
    if (!JBBool(@"Enabled", YES) || !JBBool(@"ShowHandle", YES)) { [self teardownHandle]; return; }

    UIView *host = self.window.rootViewController.view ?: self.window;
    if (!self.hotView || self.hotView.superview != host) {
        [self teardownHandle];

        // 0.3.0 就是这么干的：短柄直接挂在主窗口的 root 视图上，主窗口层级 1003，
        // 能盖在浮窗(999.7)之上；这条路径当年实测可见，别再折腾独立窗口。
        UIView *hot = [UIView new];
        hot.backgroundColor = UIColor.clearColor;

        UIView *bar = [UIView new];
        JBApplyHandleColor(bar, self.handleHex, self.handleHex2, self.handleAlpha);
        bar.layer.borderWidth = 0.5;
        bar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.30].CGColor;
        bar.userInteractionEnabled = NO;
        [hot addSubview:bar];

        UIView *inner = [UIView new];
        inner.backgroundColor = [UIColor colorWithWhite:1 alpha:0.90];
        inner.layer.cornerRadius = 1.5;
        inner.tag = 801;
        inner.userInteractionEnabled = NO;
        [bar addSubview:inner];

        [host addSubview:hot];
        [host bringSubviewToFront:hot];
        self.hotView = hot;
        self.handleBar = bar;

        // 主窗口默认全透传，只有短柄这块接触摸
        if ([self.window isKindOfClass:[JBWindow class]]) ((JBWindow *)self.window).passthroughExcept = hot;

        if (!self.centerXLoaded) {
            double sx = JBStringFloat(@"HandleX");
            if (sx <= 0.0 || sx > 1.0) sx = [self.side isEqualToString:@"right"] ? 1.0 : 0.0;
            self.handleCenterX = clampd(sx, 0.0, 1.0);
            self.centerXLoaded = YES;
        }
        if (!self.centerLoaded) {
            double saved = JBStringFloat(@"HandleCenterY");
            if (saved < 60) {
                UIEdgeInsets si = [self jbSafeInsets];
                CGFloat topY = si.top + 8.0, botY = self.window.bounds.size.height - si.bottom - 8.0;
                saved = topY + self.handleRatio * (botY - topY);
            }
            self.handleCenterY = saved;
            self.centerLoaded = YES;
        }

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePanned:)];
        pan.cancelsTouchesInView = NO;
        pan.maximumNumberOfTouches = 1;
        [hot addGestureRecognizer:pan];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPressed:)];
        lp.minimumPressDuration = 0.42;
        [hot addGestureRecognizer:lp];
        // 只留内扫呼出，不注册点击

        JBLog(@"短柄：挂到主窗口 root 层=%.0f 宿主=%@", (double)self.window.windowLevel,
              NSStringFromClass([host class]));
    }
    [self layoutHandle];
}

- (void)teardownHandle {
    if ([self.window isKindOfClass:[JBWindow class]]) ((JBWindow *)self.window).passthroughExcept = nil;
    [self.hotView removeFromSuperview];
    self.hotView = nil;
    self.handleBar = nil;
    self.handleWindow = nil;
    [self.backupBar removeFromSuperview];
    self.backupBar = nil;
    self.mirrorHost = nil;
}

- (CGRect)jbScreenBounds {
    UIWindowScene *ws = self.window.windowScene ?: [self scene];
    if (ws) return ws.coordinateSpace.bounds;
    return [UIScreen mainScreen].bounds;
}

- (UIEdgeInsets)jbSafeInsets {
    UIEdgeInsets i = self.window.safeAreaInsets;
    if (i.top < 20) i.top = 59;
    if (i.bottom < 10) i.bottom = 34;
    return i;
}

- (CGFloat)jbClampCenterY:(CGFloat)y height:(CGFloat)H safe:(UIEdgeInsets)si hotH:(CGFloat)hotH {
    CGFloat topY = si.top + 8.0;
    CGFloat botY = H - si.bottom - 8.0;
    if (botY - topY < hotH) botY = topY + hotH;
    return MIN(MAX(y, topY + hotH / 2.0), botY - hotH / 2.0);
}

// 0.8.36：短柄上色——HandleColor2 有值就是渐变档（跟季伯快捷的色板一致），否则纯色
static void JBApplyHandleColor(UIView *bar, NSString *hex1, NSString *hex2, CGFloat alpha);

// 0.8.36：短柄上色——HandleColor2 有值就是渐变档（跟季伯快捷的色板一致），否则纯色
static void JBApplyHandleColor(UIView *bar, NSString *hex1, NSString *hex2, CGFloat alpha) {
    if (!bar) return;
    CAGradientLayer *old = nil;
    for (CALayer *l in bar.layer.sublayers) {
        if ([l isKindOfClass:[CAGradientLayer class]] && l.name && [l.name isEqualToString:@"jbg"]) {
            old = (CAGradientLayer *)l;
            break;
        }
    }
    if (hex2.length > 0) {
        bar.backgroundColor = UIColor.clearColor;
        CAGradientLayer *g = old;
        if (!g) {
            g = [CAGradientLayer layer];
            g.name = @"jbg";
            [bar.layer insertSublayer:g atIndex:0];
        }
        g.frame = bar.bounds;
        g.cornerRadius = bar.layer.cornerRadius;
        g.cornerCurve = kCACornerCurveContinuous;
        g.colors = @[(id)JBColorFromHex(hex1, alpha).CGColor, (id)JBColorFromHex(hex2, alpha).CGColor];
        g.startPoint = CGPointMake(0.2, 0.0);
        g.endPoint = CGPointMake(0.8, 1.0);
    } else {
        if (old) [old removeFromSuperlayer];
        bar.backgroundColor = JBColorFromHex(hex1, alpha);
    }
}

- (void)layoutHandle {
    if (!self.window || !self.hotView) return;
    CGRect screen = self.window.bounds;
    UIEdgeInsets safe = [self jbSafeInsets];

    BOOL right = [self.side isEqualToString:@"right"];
    CGFloat scale = MIN(screen.size.width, screen.size.height) / 844.0;
    scale = MAX(0.90, MIN(1.25, scale));

    CGFloat barW = clampd(JBStringFloat(@"HandleBarW") > 0.5 ? JBStringFloat(@"HandleBarW") : 7.0, 6.0, 8.0);
    CGFloat barH = clampd(JBStringFloat(@"HandleBarH") > 0.5 ? JBStringFloat(@"HandleBarH") : 48.0, 44.0, 52.0);
    CGFloat hotW = MAX(24.0, 26.0 * scale);   // 0.7.17：热区从 46.8 收到 26，别再压住右侧屏幕
    CGFloat hotH = MAX(MAX(96.0, barH + 44.0), self.handleLength * scale);

    CGFloat cy = [self jbClampCenterY:self.handleCenterY height:screen.size.height safe:safe hotH:hotH];
    self.handleCenterY = cy;

    // 0.8.35：回到贴边——短柄只沿左右边缘上下移动，不再自由拖动
    CGFloat sw = screen.size.width;
    right = [self.side isEqualToString:@"right"];
    CGFloat centerX = right ? (sw - hotW * 0.5) : (hotW * 0.5);
    self.handleCenterX = right ? 1.0 : 0.0;

    self.hotView.frame = CGRectMake(centerX - hotW * 0.5, cy - hotH * 0.5, hotW, hotH);
    self.handleBar.frame = CGRectMake(right ? hotW - barW - 3.0 : 3.0, (hotH - barH) * 0.5, barW, barH);
    self.handleBar.layer.cornerRadius = barW * 0.5;
    JBApplyHandleColor(self.handleBar, self.handleHex, self.handleHex2, self.handleAlpha);
    UIView *inner = [self.handleBar viewWithTag:801];
    if (inner) inner.frame = CGRectMake((barW - 3.0) * 0.5, 9.0 * scale, 3.0, MAX(8.0, barH - 18.0 * scale));

    [self.window.rootViewController.view bringSubviewToFront:self.hotView];
    if (self.panel.superview) [self.window.rootViewController.view bringSubviewToFront:self.panel];
    [self jbSyncBackupBar];

    JBSetObject(@"JBHandleShown", @YES);
    NSString *info = [NSString stringWithFormat:@"宿主=主窗口 短柄=%@ 层=%.0f 屏=%.0fx%.0f 安全区=%.0f/%.0f",
                      NSStringFromCGRect(self.hotView.frame), (double)self.window.windowLevel,
                      screen.size.width, screen.size.height, (double)safe.top, (double)safe.bottom];
    JBSetObject(@"JBHandleInfo", info);
}

// 备用短柄：同一位置再画一条在主窗口上。专用窗口被系统/引擎吃掉时，这条还在，
// 用户看到的就是一根短柄；两条完全重合，看着一模一样。
// 找出「此刻真的盖在 App 之上」的 SpringBoard 窗口：层级 >= 状态栏、不隐藏、覆盖整屏。
- (UIWindow *)jbTopVisibleWindow {
    UIWindow *best = nil;
    CGFloat lvl = -1;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if (![sc isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w == self.window || w.hidden) continue;
            if (w.windowLevel < UIWindowLevelStatusBar) continue;
            if (w.bounds.size.width < 200) continue;
            if (w.windowLevel > lvl) { lvl = w.windowLevel; best = w; }
        }
    }
    return best;
}

// 兜底镜像：主窗口那条万一不显示，这条挂在系统窗口上一定压在 App 之上
- (void)jbSyncBackupBar {
    // 0.7.17：备用镜像条已删除。
    // 它把整块热区（46.8x96）原样画成实心黑块并挂到系统窗口上，视觉上就是右缘一条大黑边，
    // 还把那一带的触摸挡住。主窗口那条短柄现在能正常显示，不需要镜像兜底了。
    if (self.backupBar) { [self.backupBar removeFromSuperview]; self.backupBar = nil; }
    self.mirrorHost = nil;
}

// 面板收起后立刻恢复短柄（不重建窗口，避免“消失一会再出现”）
// 把短柄从视图树上摘下来再挂回去：视图若是在窗口还没 attach 到场景时加进去的，
// 可能一直不参与渲染；重新 addSubview 会强制重新提交一次。
- (void)jbRemountHandle {
    if (!self.window || !self.hotView) return;
    UIView *host = self.window.rootViewController.view ?: self.window;
    UIView *hot = self.hotView;
    [hot removeFromSuperview];
    [host addSubview:hot];
    [host bringSubviewToFront:hot];
    if ([self.window isKindOfClass:[JBWindow class]]) ((JBWindow *)self.window).passthroughExcept = hot;
    self.remounted = YES;
    [self layoutHandle];
    JBLog(@"短柄：已重挂到 root（防早期加视图不显示）%@", NSStringFromCGRect(hot.frame));
}

- (void)jbRestoreHandleNow {
    if (!JBBool(@"Enabled", YES) || !JBBool(@"ShowHandle", YES)) return;
    if (!self.hotView) { [self refreshHandle]; return; }
    self.hotView.hidden = NO;
    if (!self.remounted) { [self jbRemountHandle]; return; }
    // 兜底：面板已经不在屏幕上，窗口却还以为自己在弹窗状态 —— 那会整屏吞触摸（全屏打开/退出分屏后卡死就是这个）
    if (!self.panel.superview && !self.quick) {
        if ([self.window isKindOfClass:[JBWindow class]] && ((JBWindow *)self.window).modalOpen) {
            [self jbSyncModal];
            JBLog(@"看门狗：窗口 modal 状态残留，已清");
        }
        if (self.window.isKeyWindow) {
            for (UIWindow *w in self.window.windowScene.windows) {
                if (w != self.window && !w.hidden) { [w makeKeyWindow]; break; }
            }
        }
    }
    [self layoutHandle];
    JBLog(@"短柄：面板收完已归位");
}

- (void)applyHandle {
    if (!self.window) return;
    [self refreshHandle];
}

- (void)jbWatchdog {
    // 设置页「重启桌面」拨开关后写这个键，桌面侧看到就自己退出让 launchd 拉起（等于注销桌面）
    if (JBBool(@"JBWantRespring", NO)) {
        JBSetObject(@"JBWantRespring", @NO);
        JBLog(@"收到重启桌面请求，桌面侧即将退出重载");
        kill(getpid(), SIGKILL);
        return;
    }
    if (!self.window) { [self boot]; return; }
    if (!self.hotView) {
        [self refreshHandle];
        JBLog(@"看门狗：短柄视图丢了，已重建");
        return;
    }
    if (!self.remounted) { [self jbRemountHandle]; return; }
    if (self.hotView.hidden && JBBool(@"ShowHandle", YES) && !self.panel.superview) {
        self.hotView.hidden = NO;
        [self layoutHandle];
        JBLog(@"看门狗：短柄被藏，已放出来");
        return;
    }
    [self layoutHandle];
}

#pragma mark - 上下分屏的中间分隔条

- (BOOL)jbSplitActive {
    return gsSplitTopBundleId.length > 0;
}

// 每 0.25 秒对一次位置：分屏开了就显示、关了立刻收起
- (void)jbStartSplitBarTimer {
    if (self.splitTimer) return;
    __weak typeof(self) ws = self;
    self.splitTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) {
        [ws jbSyncSplitBar];
    }];
}

// 0.7.30：自绘分隔条整套删除（拖动、弹菜单都不要）。
// 分屏时只保留系统侧自己的分屏条；这里只负责把老版本残留的条清掉。
// 0.7.30：自绘分隔条整套删除（拖动条、点按弹菜单都不要），分屏只保留系统自己的分隔。
- (void)jbSyncSplitBar {
    if (!self.window) return;
    if ([self.window isKindOfClass:[JBWindow class]]) {
        ((JBWindow *)self.window).passthroughExtra = nil;
    }
}

- (void)jbSyncModal {
    if ([self.window isKindOfClass:[JBWindow class]])
        ((JBWindow *)self.window).modalOpen = (self.panel.superview != nil) || (self.quick != nil);
}

- (void)jbRelayout {
    // 转屏、状态栏高度变了、回到前台：等布局稳定再重排
    [self performSelector:@selector(applyHandle) withObject:nil afterDelay:0.35];
}

#pragma mark - 手势

- (void)jbHaptic:(NSInteger)style {
    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:(UIImpactFeedbackStyle)style];
    [fb prepare];
    [fb impactOccurred];
    [fb prepare];
}

- (void)handlePanned:(UIPanGestureRecognizer *)g {
    @try {
        [self jbHandlePannedInner:g];
    } @catch (NSException *e) {
        JBLog(@"短柄：手势异常 %@ - %@", e.name, e.reason);
        self.handleDragging = NO;
        self.sweepOpened = NO;
        @try { [self layoutHandle]; } @catch (NSException *e2) { (void)e2; }
    }
}

- (void)jbHandlePannedInner:(UIPanGestureRecognizer *)g {
    if (!self.window || !self.hotView) return;
    CGPoint t = [g translationInView:self.window];
    CGRect screen = self.window.bounds;
    CGFloat hotH = self.hotView.bounds.size.height;
    BOOL right = [self.side isEqualToString:@"right"];   // 0.8.35：按贴的那一侧判断内扫方向

    // 只认从短柄向屏幕内部的横向扫：右半屏是左扫，左半屏是右扫
    CGFloat sweepDistance = 46.0;
    BOOL inward = right ? (t.x <= -sweepDistance) : (t.x >= sweepDistance);
    BOOL mostlyHorizontal = fabs(t.x) > fabs(t.y) * 1.20;

    if (g.state == UIGestureRecognizerStateBegan) {
        self.handleDragging = YES;
        self.sweepOpened = NO;
        self.dragStartLoaded = NO;
        [self layoutHandle];
        return;
    }

    if (g.state == UIGestureRecognizerStateChanged) {
        // 内扫够 48pt：直接弹卡片面板（不再有环形菜单）
        if (!self.sweepOpened && inward && mostlyHorizontal && JBBool(@"SweepEdge", YES)) {
            self.sweepOpened = YES;
            self.handleDragging = NO;
            self.dragStartLoaded = NO;
            [self layoutHandle];
            [self jbHaptic:UIImpactFeedbackStyleMedium];
            JBLog(@"短柄：内滑 %.0fpt → 面板", fabs(t.x));
            if (!self.panel.superview) [self togglePanel];
            return;
        }
        if (self.sweepOpened) return;
        // 0.8.35：只上下拖（沿边缘），横向不再移动
        if (!self.dragStartLoaded) {
            self.dragStartY = self.handleCenterY;
            self.dragStartLoaded = YES;
        }
        if (fabs(t.y) > 3.0) {
            self.handleCenterY = [self jbClampCenterY:self.dragStartY + t.y
                                              height:screen.size.height
                                                safe:[self jbSafeInsets]
                                                hotH:hotH];
            [self layoutHandle];
        }
        return;
    }

    if (g.state == UIGestureRecognizerStateEnded) {
        BOOL opened = self.sweepOpened;
        self.handleDragging = NO;
        self.dragStartLoaded = NO;
        [self layoutHandle];
        if (!opened) {
            JBSetObject(@"HandleCenterY", @((double)self.handleCenterY));
            JBSetObject(@"HandleX", @((double)self.handleCenterX));
            UIEdgeInsets si = [self jbSafeInsets];
            CGFloat topY = si.top + 8.0, botY = screen.size.height - si.bottom - 8.0;
            self.handleRatio = clampd((self.handleCenterY - topY) / MAX(botY - topY, 1.0), 0.02, 0.98);
            JBSetObject(@"HandleY", @(self.handleRatio));
            JBSetObject(@"HandleYSet", @YES);
        }
        self.sweepOpened = NO;
    } else if (g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        self.handleDragging = NO;
        self.dragStartLoaded = NO;
        [self layoutHandle];
        self.sweepOpened = NO;
    }
}

- (void)handleLongPressed:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    BOOL wasRight = [self.side isEqualToString:@"right"];
    self.side = wasRight ? @"left" : @"right";
    self.handleCenterX = wasRight ? 0.0 : 1.0;   // 长按仍然一键贴到另一侧
    JBSetObject(@"HandleX", @((double)self.handleCenterX));
    JBSetObject(@"HandleSide", self.side);
    JBSetObject(@"HandleRight", @(!wasRight));
    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [fb impactOccurred];
    [self layoutHandle];
    gsShowToast(wasRight ? @"短柄已移到左侧" : @"短柄已移到右侧", 0, 2);
    JBLog(@"短柄：长按换到 %@", self.side);
}

// 0.8.26：呼出面板整段套 @try/@catch——以前只要构建面板时抛一个异常，
// SpringBoard 就直接没了，表现就是「短柄刚要呼出就自动注销」。现在异常只写日志、不带走桌面。
- (void)togglePanel {
    @try {
        [self jbTogglePanelInner];
    } @catch (NSException *e) {
        JBLog(@"面板：构建异常 %@ - %@", e.name, e.reason);
        NSArray *cs = e.callStackSymbols;
        for (NSUInteger i = 0; i < MIN(cs.count, 8); i++) JBLog(@"面板：  栈%d %@", (int)i, cs[i]);
        [self jbPanelEmergencyCleanup];
    }
}

- (void)jbPanelEmergencyCleanup {
    @try {
        [self.panel removeFromSuperview];
        self.panel = nil;
        self.window.windowLevel = UIWindowLevelStatusBar + 3;
        [self jbRestoreHandleNow];
        [self jbSyncModal];
    } @catch (NSException *e) {
        JBLog(@"面板：急救清理也出错 %@", e.reason);
    }
}

- (void)jbTogglePanelInner {
    JBLog(@"面板：进入 toggle（当前面板=%@）", self.panel.superview ? @"开着" : @"无");
    if (self.panel.superview) {
        [self.panel dismiss];
        self.panel = nil;
        [self jbSyncModal];
        [self jbHaptic:UIImpactFeedbackStyleLight];
        [self jbRestoreHandleNow];
        JBLog(@"面板：收起");
        return;
    }
    CGRect b = self.window.bounds;
    // 让面板能吃键盘：先把当前 key 窗口记下来，收起时还回去
    UIWindow *prev = nil;
    for (UIWindow *w in self.window.windowScene.windows) {
        if (w != self.window && w.isKeyWindow) prev = w;
    }
    self.prevKeyWindow = prev;
    if (!self.window.isKeyWindow) [self.window makeKeyWindow];
    // 0.8.10：面板开着时把窗口降到状态栏下面一层——键盘窗口级别更低时就不会被这张
    // 不透明卡片整块盖住（搜出来的键盘“不显示”就是这么来的）。收起时还原。
    self.window.windowLevel = UIWindowLevelStatusBar - 1;

    JBLog(@"面板：开始构建 屏=%.0fx%.0f", b.size.width, b.size.height);
    JBPanel *p = [[JBPanel alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height)];
    p.keyRestore = prev;
    __weak typeof(self) weakSelf = self;
    p.onDismiss = ^{
        weakSelf.window.windowLevel = UIWindowLevelStatusBar + 3;   // 还原窗口层级（短柄要压在状态栏上）
        [weakSelf jbRestoreHandleNow];                   // 面板自己收完也让短柄马上回来
        [weakSelf jbSyncModal];                          // 关键：把窗口的 modal 状态清掉，否则整屏吞触摸
    };
    p.alpha = 0;
    @try {
        [p build];
    } @catch (NSException *e) {
        JBLog(@"面板：build 抛异常 %@ - %@", e.name, e.reason);
        NSArray *cs2 = e.callStackSymbols;
        for (NSUInteger i = 0; i < MIN(cs2.count, 8); i++) JBLog(@"面板：  栈%d %@", (int)i, cs2[i]);
        @throw;
    }
    JBLog(@"面板：构建完成");
    [self.window.rootViewController.view addSubview:p];
    self.panel = p;
    self.hotView.hidden = YES;           // 面板开着时收起短柄，免得压住卡片边
    [self jbSyncBackupBar];
    self.backupBar.hidden = YES;
    self.backupBar.frame = CGRectZero;
    CGRect finalCard = p.card.frame;
    p.card.frame = CGRectOffset(finalCard, 0, 48);
    [UIView animateWithDuration:0.26 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        p.alpha = 1;
        p.card.frame = finalCard;
    } completion:nil];
    [self jbSyncModal];
    JBLog(@"面板：打开");
}

@end

#pragma mark - 环形快捷菜单

@implementation JBQuickController {
    CGPoint _center;
    CGFloat _radius;
}

+ (instancetype)presentIn:(UIView *)host anchor:(CGPoint)anchor apps:(NSArray *)apps
                   onPick:(void (^)(JBApp *))pick {
    JBQuickController *q = [[JBQuickController alloc] initWithFrame:host.bounds];
    q.backgroundColor = UIColor.clearColor;
    q.apps = apps;
    q.anchor = anchor;
    q.onPick = pick;
    [host addSubview:q];
    [q buildRing];
    return q;
}

- (void)buildRing {
    CGSize s = self.bounds.size;
    if (s.width < 100) s = CGSizeMake(430, 932);
    BOOL rightSide = self.anchor.x > s.width / 2.0;
    _radius = MIN(MAX(MIN(s.width, s.height) * 0.23, 90.0), 134.0);
    _center = CGPointMake(rightSide ? self.anchor.x - _radius - 44 : self.anchor.x + _radius + 44,
                          self.anchor.y);
    _center.x = MIN(MAX(_center.x, _radius + 44), s.width - _radius - 44);
    _center.y = MIN(MAX(_center.y, _radius + 76), s.height - _radius - 70);

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                        action:@selector(bgTapped:)];
    [self addGestureRecognizer:tap];

    NSInteger n = self.apps.count;
    for (NSInteger i = 0; i < n; i++) {
        JBApp *a = self.apps[i];
        CGFloat ang = -M_PI_2 + (2.0 * M_PI / (CGFloat)MAX(n, 1)) * (CGFloat)i;
        CGPoint c = CGPointMake(_center.x + _radius * cos(ang), _center.y + _radius * sin(ang));

        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.frame = CGRectMake(c.x - 27, c.y - 27, 54, 54);
        btn.tag = i;
        btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        btn.layer.cornerRadius = 27;
        btn.layer.cornerCurve = kCACornerCurveContinuous;
        btn.layer.borderWidth = 0.8;
        btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
        [btn addTarget:self action:@selector(itemTapped:) forControlEvents:UIControlEventTouchUpInside];

        UIImageView *iv = [[UIImageView alloc] initWithImage:a.icon];
        iv.frame = CGRectMake(8, 8, 38, 38);
        iv.layer.cornerRadius = 10;
        iv.layer.cornerCurve = kCACornerCurveContinuous;
        iv.clipsToBounds = YES;
        iv.userInteractionEnabled = NO;
        [btn addSubview:iv];
        [self addSubview:btn];

        btn.center = _center;
        btn.transform = CGAffineTransformMakeScale(0.3, 0.3);
        btn.alpha = 0;
        [UIView animateWithDuration:0.34 delay:0.012 * i
             usingSpringWithDamping:0.72 initialSpringVelocity:0.6
                            options:UIViewAnimationOptionCurveEaseOut animations:^{
            btn.center = c;
            btn.transform = CGAffineTransformIdentity;
            btn.alpha = 1;
        } completion:nil];
    }

    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.frame = CGRectMake(_center.x - 23, _center.y - 23, 46, 46);
    close.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.72];
    close.layer.cornerRadius = 23;
    [close setTitle:@"×" forState:UIControlStateNormal];
    [close setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:24 weight:UIFontWeightMedium];
    [close addTarget:self action:@selector(bgTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:close];
    close.transform = CGAffineTransformMakeScale(0.4, 0.4);
    close.alpha = 0;
    [UIView animateWithDuration:0.3 animations:^{
        close.transform = CGAffineTransformIdentity;
        close.alpha = 1;
    }];
}

- (void)bgTapped:(id)sender {
    [self dismissQuick];
}

- (void)itemTapped:(UIButton *)btn {
    if (btn.tag < 0 || btn.tag >= (NSInteger)self.apps.count) return;
    JBApp *a = self.apps[btn.tag];
    void (^pick)(JBApp *) = self.onPick;
    [UIView animateWithDuration:0.12 animations:^{
        btn.transform = CGAffineTransformMakeScale(1.18, 1.18);
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self dismissQuick];
        if (pick) pick(a);
    });
}

- (void)dismissQuick {
    for (UIView *v in self.subviews) {
        if (![v isKindOfClass:[UIButton class]]) continue;
        [UIView animateWithDuration:0.16 animations:^{
            v.transform = CGAffineTransformMakeScale(0.4, 0.4);
            v.alpha = 0;
        }];
    }
    [UIView animateWithDuration:0.2 animations:^{ self.alpha = 0; } completion:^(BOOL f) {
        [self removeFromSuperview];
    }];
}

@end

@implementation JBSplitUI (QuickRing)

- (NSArray *)jbQuickApps {
    NSArray *all = JBLoadApps();
    NSMutableArray *out = [NSMutableArray array];
    NSString *star = JBString(@"Starred", nil);
    if (star.length) {
        for (NSString *bid in [star componentsSeparatedByString:@","]) {
            if (!bid.length) continue;
            for (JBApp *a in all) {
                if ([a.bundleId isEqualToString:bid]) { [out addObject:a]; break; }
            }
            if (out.count >= 8) break;
        }
    }
    if (out.count < 8) {
        for (JBApp *a in all) {
            if ([out containsObject:a]) continue;
            [out addObject:a];
            if (out.count >= 8) break;
        }
    }
    return out;
}

- (void)jbShowQuickRingAt:(CGPoint)p {
    if (self.quick) {
        [(JBQuickController *)self.quick dismissQuick];
        self.quick = nil;
        return;
    }
    if (self.panel.superview) {
        [self.panel dismiss];
        self.panel = nil;
    }
    NSArray *apps = [self jbQuickApps];
    if (!apps.count) {
        gsShowToast(@"没读到应用清单", 0, 2);
        return;
    }
    __weak typeof(self) ws = self;
    self.quick = [JBQuickController presentIn:self.window anchor:p apps:apps onPick:^(JBApp *a) {
        ws.quick = nil;
        [ws jbSyncModal];
        [ws jbOpenBundle:a.bundleId];
    }];
}

- (void)jbOpenBundle:(NSString *)bid {
    if (!bid.length) return;
    NSString *mode = JBString(@"DefaultMode", @"float");
    CGSize scr = self.window.bounds.size;
    if (scr.width < 100) scr = CGSizeMake(430, 932);
    CGPoint spot = CGPointMake(scr.width * 0.45, scr.height * 0.35);
    BOOL inFloat = (gsItemsByBundle[bid] != nil);
    JBLog(@"环形菜单：%@ 模式=%@", bid, mode);

    if ([mode isEqualToString:@"full"] && !inFloat) {
        JBRemember(bid);
        JBOpenFullscreen(bid);
        return;
    }
    if ([mode isEqualToString:@"split"]) {
        // 环里点应用：只记「上半屏是谁」，不先开浮窗；第二个点下去才静默起窗直接铺成分屏
        NSString *pending = JBPendingSplit;
        if (pending.length && ![pending isEqualToString:bid]) {
            gsShowToast(@"正在生成上下分屏…", 0, 1);
            gsLaunchSplitPartner(pending, ^(NSString *e1) {
                if (e1.length) { gsShowToast(e1, 0, 2); return; }
                gsLaunchSplitPartner(bid, ^(NSString *e2) {
                    if (e2.length) { gsShowToast(e2, 0, 2); return; }
                    NSString *err = gsStartSplit(pending, bid);
                    if (err.length) { JBLog(@"上下分屏失败：%@", err); gsShowToast(err, 0, 2); return; }
                    JBPendingSplit = nil;
                    JBRemember(bid);
                    JBForceShowSplitWindows(pending, bid);
                    gsLayoutSplitWindows();
                    gsShowToast(@"上下分屏已开", 0, 2);
                });
            });
            return;
        }
        JBPendingSplit = bid;
        gsShowToast(@"已选上半屏，再点一个应用放下半屏", 0, 2);
        return;
    }

    // 悬浮小窗（默认）
    if (inFloat) { JBRemember(bid); gsShowToast(@"已经是浮窗了", 0, 1); return; }
    gsOpenFloatWindow(spot, bid, ^(NSString *error) {
        if (error.length) { gsShowToast(error, 0, 2); return; }
        JBRemember(bid);
    });
}

@end

__attribute__((constructor)) static void JiboUIInit(void) {
    @autoreleasepool {
        NSDateFormatter *df = [NSDateFormatter new];
        df.dateFormat = @"MM-dd HH:mm:ss";
        // 重复注入守卫：双目录都放了同一份 dylib，若两份都被注入，第二份不要再挂一遍勾子。
        // 注意不能用 NSClassFromString(@"JBSplitUI") 判断 —— 本镜像自己的类在 constructor
        // 跑之前就已经注册好了，那样会把唯一一份也挡掉（0.7.23–0.7.26 桌面侧一直停在旧版本
        // 就是被这个自伤判断挡的）。改成「同一 pid 10 秒内已经 boot 过」才算重复。
        double tNow = [[NSDate date] timeIntervalSince1970];
        NSInteger bootPid = JBInt(@"JBBootPid", 0);
        double bootAt = JBStringFloat(@"JBBootAt");
        if (bootPid == (NSInteger)getpid() && bootAt > 0 && tNow - bootAt < 10.0) {
            NSMutableString *dup = [NSMutableString string];
            for (uint32_t i = 0; i < _dyld_image_count(); i++) {
                const char *n = _dyld_get_image_name(i);
                if (n && strstr(n, "JiboSplitCore.dylib")) [dup appendFormat:@"%s\n", n];
            }
            NSString *p = @"/var/mobile/Library/JiboSplit/dup.txt";
            [[NSString stringWithFormat:@"重复注入，跳过第二份：pid=%d @%@\n%@",
              (int)getpid(), [df stringFromDate:[NSDate date]], dup]
                writeToFile:p atomically:NO encoding:NSUTF8StringEncoding error:NULL];
            return;
        }
        JBSetObject(@"JBBootPid", @(bootPid = (NSInteger)getpid()));
        JBSetObject(@"JBBootAt", @((bootAt = tNow)));
        // 记录「到底是哪个文件被加载了」，用来区分“没重启”和“文件没被替换”
        NSString *imgPath = @"?";
        for (uint32_t i = 0; i < _dyld_image_count(); i++) {
            const char *n = _dyld_get_image_name(i);
            if (n && strstr(n, "JiboSplitCore.dylib")) { imgPath = @(n); break; }
        }
        NSDictionary *ia = [[NSFileManager defaultManager] attributesOfItemAtPath:imgPath error:NULL];
        NSDate *imt = ia[NSFileModificationDate];
        JBLog(@"constructor：季伯分屏 1.0.0 已注入 @%@ 文件=%@ 修改=%@ 大小=%llu",
              [df stringFromDate:[NSDate date]], imgPath,
              imt ? [df stringFromDate:imt] : @"?",
              (unsigned long long)[ia[NSFileSize] unsignedLongLongValue]);
        JBSetObject(@"JBDylibPath", imgPath);
        JBSetObject(@"JBDylibTime", imt ? [df stringFromDate:imt] : @"?");
        JBSetObject(@"JBDylibBoot", [df stringFromDate:[NSDate date]]);
        JBSetObject(@"JBVer", @"1.0.0");        // 设置页拿它和自身版本比对，判断桌面是否真的重载过
        JBSetObject(@"JBAlive", @YES);          // 设置页「已注入」开关读它
        JBSetObject(@"JBWindowOK", @NO);        // 建窗前先置否
        [[JBSplitUI shared] performSelector:@selector(boot) withObject:nil afterDelay:1.2];
    }
}

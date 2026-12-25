// JBTTrailPrefsController.m — 季伯轨迹 设置页（运行时注册，成熟写法）
//
// 关键约束（此前踩过的坑，直接规避）：
//   1) PSListController 的行数读自己缓存的 _specifiers ivar，只覆盖 -specifiers
//      不写回 ivar 会得到"表在、0 行"的空白页。
//   2) 必须实现 -bundle，否则 loadSpecifiersFromPlistName: 拿不到 Root.plist。
//   3) 不静态声明 PSListController（ivar 布局会错位），全部运行时注册。
//   4) 不 import Preferences 私有头（RootHide Theos 无 stub，链接失败）。
//   5) 不用 performSelector 转发（ARC + -Werror 下编译失败）。

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#import "JBTShared.h"

static NSBundle *g_panel;
static Ivar      g_rows;
static char      g_rows_fallback;

@interface NSObject (JBTPrefsRuntime)
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (id)propertyForKey:(NSString *)key;
- (void)closeColorPanel;
- (void)installHeader;
- (void)chooseColor:(UIButton *)btn;
- (void)showSponsor;
- (void)closeSponsorPanel;
- (void)joinQQGroup;
@end

// 预设色板：hex + 显示名。
static NSArray<NSDictionary *> *jbt_palette(void) {
    return @[
        @{ @"hex": @"#FF6B9D", @"name": @"粉红" },
        @{ @"hex": @"#FF3B30", @"name": @"红色" },
        @{ @"hex": @"#FF9500", @"name": @"橙色" },
        @{ @"hex": @"#007AFF", @"name": @"蓝色" },
        @{ @"hex": @"#34C759", @"name": @"绿色" },
        @{ @"hex": @"#AF52DE", @"name": @"紫色" },
    ];
}

// ------------------------------------------------------------------ bundle
static NSBundle *jbt_bundle(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return g_panel;
}

// ------------------------------------------------------------------ 列表
static NSArray *jbt_specifiers(id self, SEL _cmd) {
    (void)_cmd;
    NSArray *items = g_rows ? object_getIvar(self, g_rows) : nil;
    if (items.count == 0) items = objc_getAssociatedObject(self, &g_rows_fallback);
    if (items.count > 0) return items;
    items = [(id)self loadSpecifiersFromPlistName:@"Root" target:self];
    if (items.count > 0) {
        if (g_rows) object_setIvarWithStrongDefault(self, g_rows, items);
        else objc_setAssociatedObject(self, &g_rows_fallback, items,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return items;
}

// ------------------------------------------------------------------ 弹窗
static void jbt_show(id self, NSString *title, NSString *message) {
    UIViewController *owner = (UIViewController *)self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                             message:message
                                                      preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [owner presentViewController:a animated:YES completion:nil];
}

// ------------------------------------------------------------------ 存取值
static id jbt_read_pref(id self, SEL _cmd, id specifier) {
    (void)self; (void)_cmd;
    NSString *key = [(id)specifier propertyForKey:@"key"];
    if (![key isKindOfClass:NSString.class]) return nil;
    JBTConfig c = JBTReadConfig();
    if ([key isEqualToString:@"enabled"])      return @(c.enabled);
    if ([key isEqualToString:@"trackEffect"]) return @(c.trackEffect);
    if ([key isEqualToString:@"fillHex"])     return c.fillHex;
    if ([key isEqualToString:@"strokeHex"])   return c.strokeHex;
    if ([key isEqualToString:@"opacity"])      return @(c.opacity);
    if ([key isEqualToString:@"fillSize"])    return @(c.fillSize);
    if ([key isEqualToString:@"strokeWidth"]) return @(c.strokeWidth);
    if ([key isEqualToString:@"cornerRadius"])return @(c.cornerRadius);
    if ([key isEqualToString:@"animDuration"])return @(c.animDuration);
    if ([key isEqualToString:@"liftScale"])    return @(c.liftScale);
    return nil;
}

static void jbt_fail(id self, SEL _cmd, NSString *why);

static void jbt_set_pref(id self, SEL _cmd, id value, id specifier) {
    (void)_cmd;
    NSString *key = [(id)specifier propertyForKey:@"key"];
    if (![key isKindOfClass:NSString.class]) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value, CFSTR(JBT_DOMAIN));
    if (!CFPreferencesAppSynchronize(CFSTR(JBT_DOMAIN))) {
        jbt_fail(self, _cmd, @"偏好同步失败");
        return;
    }
    id back = jbt_read_pref(self, _cmd, specifier);
    if (back == nil || ![back isEqual:value]) {
        jbt_fail(self, _cmd, @"读回校验失败");
        return;
    }
    JBTNotifyChange();
    [(id)self installHeader];
}

static void jbt_fail(id self, SEL _cmd, NSString *why) {
    (void)_cmd;
    [(id)self reloadSpecifiers];
    jbt_show(self, @"未能确认保存",
             [NSString stringWithFormat:@"%@。当前状态不确定，请重新进入设置确认。", why]);
}

// ------------------------------------------------------------------ 选色面板
static void jbt_pick_color(id self, SEL _cmd, NSString *key) {
    (void)_cmd;
    UIViewController *owner = (UIViewController *)self;
    if (owner.presentedViewController) return;

    NSString *current = nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                    CFSTR(JBT_DOMAIN));
    if (v && CFGetTypeID(v) == CFStringGetTypeID()) current = [(__bridge NSString *)v copy];
    if (v) CFRelease(v);

    UIViewController *page = [[UIViewController alloc] init];
    objc_setAssociatedObject(page, @selector(chooseColor:), key, OBJC_ASSOCIATION_COPY);
    page.modalPresentationStyle = UIModalPresentationOverFullScreen;
    page.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] init];
    backdrop.backgroundColor = UIColor.clearColor;
    [backdrop addTarget:owner action:@selector(closeColorPanel)
       forControlEvents:UIControlEventTouchUpInside];
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [page.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.clipsToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [page.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = [key isEqualToString:@"fillHex"] ? @"选择填充颜色" : @"选择边框颜色";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.distribution = UIStackViewDistributionFillEqually;
    row.spacing = 14.0;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:row];

    for (NSDictionary *c in jbt_palette()) {
        NSString *hex = c[@"hex"];
        UIColor *col = JBTColorFromHex(hex, UIColor.systemPinkColor);
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.backgroundColor = col;
        btn.layer.cornerRadius = 22.0;
        btn.layer.borderWidth = [hex isEqualToString:current] ? 3.0 : 0.0;
        btn.layer.borderColor = UIColor.labelColor.CGColor;
        [btn setTitle:c[@"name"] forState:UIControlStateNormal];
        [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:12];
        objc_setAssociatedObject(btn, @selector(title), hex, OBJC_ASSOCIATION_COPY);
        [btn addTarget:owner action:@selector(chooseColor:)
         forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:btn];
    }

    UILayoutGuide *safe = page.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.leadingAnchor constraintEqualToAnchor:page.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:page.view.trailingAnchor],
        [backdrop.topAnchor constraintEqualToAnchor:page.view.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:page.view.bottomAnchor],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-16],
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [row.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:18],
        [row.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20],
        [row.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20],
        [row.heightAnchor constraintEqualToConstant:44.0],
        [row.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-18],
    ]];

    objc_setAssociatedObject(owner, @selector(closeColorPanel), page,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [owner presentViewController:page animated:YES completion:nil];
}

static void jbt_pick_fill(id self, SEL _cmd) { jbt_pick_color(self, _cmd, @"fillHex"); }
static void jbt_pick_stroke(id self, SEL _cmd) { jbt_pick_color(self, _cmd, @"strokeHex"); }

static void jbt_choose_color(id self, SEL _cmd, UIButton *btn) {
    (void)_cmd;
    NSString *hex = objc_getAssociatedObject(btn, @selector(title));
    if (![hex isKindOfClass:NSString.class]) return;
    UIViewController *page = objc_getAssociatedObject(self, @selector(closeColorPanel));
    NSString *writeKey = objc_getAssociatedObject(page, @selector(chooseColor:));
    if (![writeKey isKindOfClass:NSString.class]) writeKey = @"fillHex";
    CFPreferencesSetAppValue((__bridge CFStringRef)writeKey,
                             (__bridge CFPropertyListRef)hex, CFSTR(JBT_DOMAIN));
    CFPreferencesAppSynchronize(CFSTR(JBT_DOMAIN));
    JBTNotifyChange();
    [(id)self closeColorPanel];
}

static void jbt_close_color(id self, SEL _cmd) {
    (void)_cmd;
    UIViewController *page = objc_getAssociatedObject(self, @selector(closeColorPanel));
    if (!page) return;
    [page dismissViewControllerAnimated:YES completion:^{
        objc_setAssociatedObject(self, @selector(closeColorPanel), nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }];
}

// ------------------------------------------------------------------ 动作
static void jbt_reset(id self, SEL _cmd) {
    (void)_cmd;
    UIViewController *owner = (UIViewController *)self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"恢复默认？"
        message:@"总开关关闭，颜色、尺寸、圆角、动画与轨迹效果全部恢复默认；不会改动其他插件或系统设置。"
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak __typeof(owner) weakOwner = owner;
    [a addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDestructive
                                       handler:^(UIAlertAction *x) {
        (void)x;
        JBTConfig d = JBTDefaultConfig();
        CFPreferencesSetAppValue(CFSTR("enabled"),      (__bridge CFPropertyListRef)@(d.enabled),      CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("trackEffect"), (__bridge CFPropertyListRef)@(d.trackEffect), CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("fillHex"),     (__bridge CFPropertyListRef)d.fillHex,          CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("strokeHex"),    (__bridge CFPropertyListRef)d.strokeHex,        CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("opacity"),     (__bridge CFPropertyListRef)@(d.opacity),      CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("fillSize"),    (__bridge CFPropertyListRef)@(d.fillSize),     CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("strokeWidth"), (__bridge CFPropertyListRef)@(d.strokeWidth),  CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("cornerRadius"),(__bridge CFPropertyListRef)@(d.cornerRadius), CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("animDuration"),(__bridge CFPropertyListRef)@(d.animDuration), CFSTR(JBT_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("liftScale"),   (__bridge CFPropertyListRef)@(d.liftScale),    CFSTR(JBT_DOMAIN));
        BOOL ok = CFPreferencesAppSynchronize(CFSTR(JBT_DOMAIN));
        JBTNotifyChange();
        id owner2 = weakOwner;
        if (!owner2) return;
        [(id)owner2 reloadSpecifiers];
        jbt_show(owner2, ok ? @"已恢复默认" : @"同步失败",
                 ok ? @"默认值已写入并广播；已运行的桌面会在下一次触摸时生效。"
                    : @"写入未能确认，请重新进入设置检查。");
    }]];
    [owner presentViewController:a animated:YES completion:nil];
}

static void jbt_about(id self, SEL _cmd) {
    (void)_cmd;
    jbt_show(self, @"季伯轨迹 · 0.1.0",
             @"在屏幕上为每根手指绘制圆点与轨迹连线，方便录屏演示与操作讲解。\n\n"
             @"· 填充 / 边框颜色、不透明度、圆点大小、边框宽度、圆角半径均可调节。\n"
             @"· 动画时长控制出现与淡出速度；抬起缩放控制松手时圆点放大的倍数。\n\n"
             @"适配 iOS 15.0 – 17.3.1，无根（Dopamine 等）与隐根（roothide）双包可选。");
}

// ------------------------------------------------------------------ 赞助面板
static void jbt_sponsor(id self, SEL _cmd) {
    (void)_cmd;
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = UIColor.clearColor;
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

    UIImage *qr = [UIImage imageNamed:@"SponsorQR.png" inBundle:g_panel
              compatibleWithTraitCollection:nil];
    UIImageView *qrView = [[UIImageView alloc] initWithImage:qr];
    qrView.contentMode = UIViewContentModeScaleAspectFit;
    qrView.layer.cornerRadius = 8.0;
    qrView.layer.masksToBounds = YES;
    qrView.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qrView];

    UILabel *hint = [[UILabel alloc] init];
    hint.text = @"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = UIColor.secondaryLabelColor;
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
        [qrView.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qrView.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qrView.widthAnchor constraintEqualToConstant:200.0],
        [qrView.heightAnchor constraintEqualToConstant:272.0],
        [hint.topAnchor constraintEqualToAnchor:qrView.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [(UIViewController *)self presentViewController:vc animated:YES completion:nil];
}

static void jbt_close_sponsor(id self, SEL _cmd) {
    (void)_cmd;
    [(UIViewController *)self dismissViewControllerAnimated:YES completion:nil];
}

static void jbt_join_qq(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal"
                                     @"&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (!qq) return;
    [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
        if (ok) return;
        NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
        if (web) [[UIApplication sharedApplication] openURL:web options:@{}
                                                completionHandler:nil];
    }];
}

// ------------------------------------------------------------------ 头部卡片
static UITableView *jbt_settings_table(id self) {
    id table = nil;
    @try { table = [self valueForKey:@"table"]; } @catch (id ignored) {}
    if ([table isKindOfClass:UITableView.class]) return table;
    UIViewController *vc = (UIViewController *)self;
    if ([vc.view isKindOfClass:UITableView.class]) return (UITableView *)vc.view;
    for (UIView *v in vc.view.subviews) {
        if ([v isKindOfClass:UITableView.class]) return (UITableView *)v;
    }
    return nil;
}

static void jbt_install_header(id self, SEL _cmd) {
    (void)_cmd;
    UITableView *table = jbt_settings_table(self);
    if (!table) return;
    CGFloat width = UIScreen.mainScreen.bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 118)];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 8, width - 32, 102)];
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [header addSubview:card];

    UIImage *icon = [UIImage imageNamed:@"JiboTrailIcon" inBundle:g_panel
                     compatibleWithTraitCollection:nil];
    if (icon) {
        UIImageView *view = [[UIImageView alloc] initWithImage:icon];
        view.frame = CGRectMake(16, 23, 56, 56);
        view.layer.cornerRadius = 13.0;
        view.layer.cornerCurve = kCACornerCurveContinuous;
        view.clipsToBounds = YES;
        [card addSubview:view];
    }

    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(88, 20, width - 32 - 104, 26)];
    name.text = @"季伯轨迹";
    name.font = [UIFont systemFontOfSize:19 weight:UIFontWeightBold];
    [card addSubview:name];

    UILabel *tagline = [[UILabel alloc] initWithFrame:CGRectMake(88, 47, width - 32 - 104, 18)];
    tagline.text = @"触摸圆点 · 轨迹连线 · 录屏演示";
    tagline.font = [UIFont systemFontOfSize:12.5];
    tagline.textColor = UIColor.secondaryLabelColor;
    [card addSubview:tagline];

    NSDictionary *info = [g_panel infoDictionary];
    NSString *version = info[@"CFBundleShortVersionString"] ?: @"";
    NSString *build = info[@"CFBundleVersion"] ?: @"";

    BOOL enabled = NO;
    CFPreferencesAppSynchronize(CFSTR(JBT_DOMAIN));
    id enValue = (__bridge_transfer id)CFPreferencesCopyAppValue(CFSTR("enabled"),
                                                                 CFSTR(JBT_DOMAIN));
    if (enValue) enabled = [enValue boolValue];

    CGFloat pillW = 72.0;
    UIView *pill = [[UIView alloc] initWithFrame:CGRectMake(CGRectGetMaxX(card.bounds) - 16 - pillW, 22, pillW, 24)];
    pill.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    pill.backgroundColor = enabled
        ? [UIColor colorWithRed:0.16 green:0.68 blue:0.32 alpha:0.15]
        : [UIColor colorWithWhite:0.5 alpha:0.12];
    pill.layer.cornerRadius = 12.0;
    [card addSubview:pill];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(10, 9, 6, 6)];
    dot.backgroundColor = enabled ? [UIColor colorWithRed:0.16 green:0.68 blue:0.32 alpha:1]
                                  : [UIColor colorWithWhite:0.55 alpha:1];
    dot.layer.cornerRadius = 3.0;
    [pill addSubview:dot];
    UILabel *pillText = [[UILabel alloc] initWithFrame:CGRectMake(21, 0, pillW - 24, 24)];
    pillText.text = enabled ? @"已启用" : @"未开启";
    pillText.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    pillText.textColor = enabled ? [UIColor colorWithRed:0.10 green:0.55 blue:0.26 alpha:1]
                                 : UIColor.secondaryLabelColor;
    [pill addSubview:pillText];

    UILabel *ver = [[UILabel alloc] initWithFrame:CGRectMake(88, 68, width - 32 - 104, 16)];
    ver.text = build.length ? [NSString stringWithFormat:@"版本 %@ (%@)", version, build]
                            : [NSString stringWithFormat:@"版本 %@", version];
    ver.font = [UIFont systemFontOfSize:11];
    ver.textColor = UIColor.tertiaryLabelColor;
    [card addSubview:ver];

    table.tableHeaderView = header;

    UILabel *footer = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, width, 46)];
    footer.text = @"季伯轨迹 · 由 季伯腾 制作";
    footer.textAlignment = NSTextAlignmentCenter;
    footer.font = [UIFont systemFontOfSize:11.5];
    footer.textColor = UIColor.tertiaryLabelColor;
    table.tableFooterView = footer;
}

// ------------------------------------------------------------------ 生命周期
static void jbt_view_will_appear(id self, SEL _cmd, BOOL animated) {
    (void)_cmd; (void)animated;
    // 每次出现都按当前偏好重建头部胶囊，避免头部停留在首次进入时的旧快照。
    [(id)self installHeader];
    [(id)self reloadSpecifiers];
}

// ------------------------------------------------------------------ 注册
__attribute__((constructor))
static void jbt_register_prefs_page(void) {
    @autoreleasepool {
        Dl_info info = {0};
        if (!dladdr((void *)&jbt_register_prefs_page, &info) || !info.dli_fname) return;
        NSString *exe = [NSString stringWithUTF8String:info.dli_fname];
        g_panel = [NSBundle bundleWithPath:exe.stringByDeletingLastPathComponent];
        if (!g_panel) return;

        Class parent = NSClassFromString(@"PSListController");
        if (!parent) return;
        if (NSClassFromString(@"JBTTrailPrefsController")) return;

        Class cls = objc_allocateClassPair(parent, "JBTTrailPrefsController", 0);
        if (!cls) return;

        g_rows = class_getInstanceVariable(parent, "_specifiers");

        struct { const char *sel; IMP imp; const char *types; } methods[] = {
            {"specifiers",                    (IMP)jbt_specifiers,        "@@:"},
            {"bundle",                        (IMP)jbt_bundle,            "@@:"},
            {"readPreferenceValue:",          (IMP)jbt_read_pref,        "@@:@"},
            {"setPreferenceValue:specifier:", (IMP)jbt_set_pref,          "v@:@@@"},
            {"pickFillColor",                 (IMP)jbt_pick_fill,         "v@:"},
            {"pickStrokeColor",              (IMP)jbt_pick_stroke,       "v@:"},
            {"chooseColor:",                  (IMP)jbt_choose_color,      "v@:@"},
            {"closeColorPanel",               (IMP)jbt_close_color,       "v@:"},
            {"resetSettings",                 (IMP)jbt_reset,             "v@:"},
            {"about",                         (IMP)jbt_about,             "v@:"},
            {"installHeader",                 (IMP)jbt_install_header,   "v@:"},
            {"showSponsor",                   (IMP)jbt_sponsor,          "v@:"},
            {"closeSponsorPanel",             (IMP)jbt_close_sponsor,    "v@:"},
            {"joinQQGroup",                   (IMP)jbt_join_qq,           "v@:"},
            {"viewWillAppear:",               (IMP)jbt_view_will_appear,   "v@:B"},
        };
        for (size_t i = 0; i < sizeof(methods) / sizeof(methods[0]); ++i) {
            class_addMethod(cls, sel_registerName(methods[i].sel),
                            methods[i].imp, methods[i].types);
        }
        objc_registerClassPair(cls);
    }
}

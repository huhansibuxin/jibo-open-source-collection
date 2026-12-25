#import "LGPRootListController.h"
#import "LGPSurfaceController.h"
#import "LGPrefsSurfaceCatalog.h"
#import "LGPrefsDataSupport.h"
#import "LGPrefsUIHelpers.h"
#import "LGPSearchController.h"
#import "../Shared/LGSharedSupport.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <notify.h>

#ifndef LG_PACKAGE_VERSION
#define LG_PACKAGE_VERSION @""
#endif

@interface LGPRootListController () <UIScrollViewDelegate>
@property (nonatomic, strong) UIScrollView *lg_scrollView;
@property (nonatomic, strong) UIStackView *lg_stackView;
@property (nonatomic, strong) NSArray<UIButton *> *lg_menuButtons;
@property (nonatomic, weak) UIViewController *lg_sponsorPanel;
@property (nonatomic, strong) UIView *lg_respringBar;
@property (nonatomic, strong) UIView *lg_pendingApplyBar;
@property (nonatomic, strong) UISwitch *lg_globalToggle;
@property (nonatomic, assign) CFTimeInterval lg_lastFloatingGlassScrollRefreshTime;
@end

/// 顶部卡片的液态渐变底（用 CAGradientLayer 作 layerClass，尺寸随卡片自动跟随）
/// 顶部渐变横幅底（CAGradientLayer 作 layerClass，尺寸自动跟随）
@interface LGPHeroGradientView : UIView
@end

@implementation LGPHeroGradientView
+ (Class)layerClass {
    return [CAGradientLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        CAGradientLayer *gradient = (CAGradientLayer *)self.layer;
        gradient.colors = @[
            (id)[LGColorFromRGBAHex(@"#3F6FF0") CGColor],
            (id)[LGColorFromRGBAHex(@"#6A5AF0") CGColor],
            (id)[LGColorFromRGBAHex(@"#A65BEE") CGColor],
        ];
        gradient.locations = @[@0.0, @0.5, @1.0];
        gradient.startPoint = CGPointMake(0.0, 0.0);
        gradient.endPoint = CGPointMake(1.0, 0.75);
    }
    return self;
}
@end

@implementation LGPRootListController

- (void)reloadRootLocalizedContent {
    for (UIView *subview in [self.lg_stackView.arrangedSubviews copy]) {
        [self.lg_stackView removeArrangedSubview:subview];
        [subview removeFromSuperview];
    }

    self.title = LGPrefsAppName();
    UIView *hero = [self heroCard];
    UIButton *surfacesButton = (UIButton *)[self navTileWithTitle:LGPrefsSurfaceTitle(LGPrefsSurfaceSurfaces)
                                                          color:LGPrefsSurfaceTintColor(LGPrefsSurfaceSurfaces)
                                                     symbolName:LGPrefsSurfaceSymbolName(LGPrefsSurfaceSurfaces)
                                                         action:@selector(openSurfaces)];
    UIButton *searchButton = (UIButton *)[self navTileWithTitle:LGLocalized(@"prefs.search.title")
                                                         color:[UIColor systemTealColor]
                                                    symbolName:@"magnifyingglass"
                                                        action:@selector(openSearch)];
    UIButton *moreOptionsButton = (UIButton *)[self navTileWithTitle:LGPrefsSurfaceTitle(LGPrefsSurfaceMoreOptions)
                                                              color:LGPrefsSurfaceTintColor(LGPrefsSurfaceMoreOptions)
                                                         symbolName:LGPrefsSurfaceSymbolName(LGPrefsSurfaceMoreOptions)
                                                             action:@selector(handleAboutPressed)];
    UIButton *respringButton = (UIButton *)[self navTileWithTitle:LGLocalized(@"prefs.misc.respring.title")
                                                           color:[UIColor systemOrangeColor]
                                                      symbolName:@"arrow.counterclockwise.circle.fill"
                                                          action:@selector(handleRespringPressed)];
    UIButton *aboutButton = (UIButton *)[self navTileWithTitle:LGPrefsSurfaceTitle(LGPrefsSurfaceSettings)
                                                        color:LGPrefsSurfaceTintColor(LGPrefsSurfaceSettings)
                                                   symbolName:LGPrefsSurfaceSymbolName(LGPrefsSurfaceSettings)
                                                       action:@selector(openPrefsSettings)];
    UIButton *sponsorButton = (UIButton *)[self navTileWithTitle:LGLocalized(@"prefs.misc.sponsor.title")
                                                          color:[UIColor systemPinkColor]
                                                     symbolName:@"cup.and.saucer.fill"
                                                         action:@selector(showSponsor)];
    UIButton *qqGroupButton = (UIButton *)[self navTileWithTitle:LGLocalized(@"prefs.misc.qq.title")
                                                          color:[UIColor systemBlueColor]
                                                     symbolName:@"person.3.fill"
                                                         action:@selector(joinQQGroup)];
    UIButton *sourceButton = (UIButton *)[self navTileWithTitle:LGLocalized(@"prefs.misc.source.title")
                                                         color:[UIColor systemIndigoColor]
                                                    symbolName:@"shippingbox.fill"
                                                        action:@selector(openAuthorRepo)];
    self.lg_menuButtons = @[surfacesButton, searchButton, moreOptionsButton, respringButton,
                            aboutButton, sponsorButton, qqGroupButton, sourceButton];

    UIView *primaryCard = [self cardWithRows:@[[self globalToggleRow]]];
    UIView *gridCard = [self tileGridCardWithTiles:@[surfacesButton, searchButton,
                                                      moreOptionsButton, respringButton,
                                                      aboutButton, sponsorButton,
                                                      qqGroupButton, sourceButton]];
    UIView *footer = [self versionFooterRow];

    [self.lg_stackView addArrangedSubview:hero];
    [self.lg_stackView addArrangedSubview:primaryCard];
    [self.lg_stackView addArrangedSubview:gridCard];
    [self.lg_stackView addArrangedSubview:footer];
    [self.lg_stackView setCustomSpacing:18.0 afterView:gridCard];
    [self updateMenuAvailability];
    [self updateSafeModeAvailability];
}

- (NSArray *)specifiers {
    return @[];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = LGPrefsAppName();
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    if ([self respondsToSelector:@selector(table)] && self.table) self.table.hidden = YES;
    self.navigationItem.rightBarButtonItem = LGMakeCircularMenuItem(self, @selector(handleApplyPressed),
                                                                      @selector(handleResetPressed),
                                                                      LGLocalized(@"prefs.button.reset"));
    LGRefreshCircularBackItem(self.navigationItem.rightBarButtonItem);
    [self applyNavigationBarStyle];
    LGInstallScrollableStack(self, 8.0, 12.0, &_lg_scrollView, &_lg_stackView);
    self.lg_scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.lg_scrollView.delegate = self;
    LGInstallBottomRespringBar(self, &_lg_respringBar);
    self.lg_pendingApplyBar = LGInstallPendingApplyBar(self, self, @selector(handleApplyBarTapped));
    [self reloadRootLocalizedContent];
    LGObservePrefsNotifications(self);
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleLanguageChanged:)
                                                 name:kLGPrefsLanguageChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handlePendingChanged:)
                                                 name:kLGPrefsPendingChangedNotification
                                               object:nil];
    [self updateRespringBarAnimated:NO];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // 导航栏是透明的，内容需要自己让开状态栏 + 导航栏，否则头图会顶到状态栏下面
    CGFloat navHeight = self.navigationController.navigationBar.frame.size.height;
    if (navHeight <= 0.0) navHeight = 44.0;
    CGFloat topInset = self.view.safeAreaInsets.top + navHeight + 4.0;
    UIEdgeInsets inset = self.lg_scrollView.contentInset;
    if (fabs(inset.top - topInset) > 0.5) {
        inset.top = topInset;
        self.lg_scrollView.contentInset = inset;
        self.lg_scrollView.scrollIndicatorInsets = inset;
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self applyNavigationBarStyle];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.lg_globalToggle setOn:[self isGlobalEnabled] animated:NO];
    [self updateMenuAvailability];
    [self updateSafeModeAvailability];
    [self updateRespringBarAnimated:NO];
    LGRefreshCircularBackItem(self.navigationItem.rightBarButtonItem);
    LGScheduleRespringBarGlassRefresh(self.lg_respringBar);
    if (self.navigationController.topViewController == self) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.navigationController.topViewController != self) return;
            if (self.presentedViewController) return;
            LGPresentTabBarNoticeIfNeeded(self);
        });
    }

    NSString *surface = LGLastSurfaceIdentifier();
    if (self.navigationController.topViewController != self) return;
    if (!surface.length) return;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.navigationController.topViewController != self) return;
        if ([surface isEqualToString:@"Surfaces"]) [self openSurfaces];
        else if ([surface isEqualToString:@"Homescreen"]) [self openHomescreen];
        else if ([surface isEqualToString:@"Lockscreen"]) [self openLockscreen];
        else if ([surface isEqualToString:@"AppLibrary"]) [self openAppLibrary];
        else if ([surface isEqualToString:@"MoreOptions"]) [self openMoreOptions];
        else if ([surface isEqualToString:@"PrefsSettings"]) [self openPrefsSettings];
    });
}

- (void)handleBackPressed {
    if (self.navigationController && self.navigationController.topViewController != self) return;
    if (LGHasPendingPreferences()) {
        __weak typeof(self) weakSelf = self;
        LGPresentPendingChangesAlert(self, ^{
            [weakSelf.navigationController popViewControllerAnimated:YES];
        }, ^{
            [weakSelf.navigationController popViewControllerAnimated:YES];
        });
        return;
    }
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)handleApplyBarTapped {
    LGForceSynchronizePreferences();
    LGUpdatePendingApplyBar(self.lg_pendingApplyBar, YES);
}

- (void)handlePendingChanged:(NSNotification *)notification {
    (void)notification;
    LGUpdatePendingApplyBar(self.lg_pendingApplyBar, YES);
}

- (void)openSearch {
    LGPSearchController *search = [[LGPSearchController alloc] init];
    [self.navigationController pushViewController:search animated:YES];
}

- (void)performAnimatedPreferenceReset {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.67 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LGResetAllPreferences();
    });
}

- (BOOL)isGlobalEnabled {
    return [LGReadPreference(@"Global.Enabled", @NO) boolValue];
}

- (void)handleSliderValueLabelTapped:(UITapGestureRecognizer *)gesture {
    LGPresentSliderValuePrompt(self, (UILabel *)gesture.view, nil);
}

- (void)handleSliderInfoPressed:(UIButton *)sender {
    NSString *controlTitle = objc_getAssociatedObject(sender, kLGControlTitleKey);
    NSString *subtitle = objc_getAssociatedObject(sender, kLGControlSubtitleKey);

    LGPresentInfoSheet(self, (controlTitle.length ? controlTitle : LGLocalized(@"prefs.info.title")), subtitle);
}

- (void)updateMenuAvailability {
    BOOL enabled = [self isGlobalEnabled];
    for (UIButton *button in self.lg_menuButtons) {
        button.alpha = enabled ? 1.0 : 0.42;
        button.userInteractionEnabled = enabled;
    }
}

- (void)updateSafeModeAvailability {
    // 首页已去掉「退出安全模式」入口，这里保留空实现以兼容既有调用点
}

- (void)handlePrefsUIRefresh:(NSNotification *)notification {
    (void)notification;
    if (!self.isViewLoaded) return;
    BOOL enabled = [self isGlobalEnabled];
    [self.lg_globalToggle setOn:enabled animated:YES];
    [self updateMenuAvailability];
    [self updateRespringBarAnimated:YES];
}

- (void)handleRespringStateChanged:(NSNotification *)notification {
    (void)notification;
    [self updateRespringBarAnimated:YES];
}

- (void)handleLanguageChanged:(NSNotification *)notification {
    (void)notification;
    if (!self.isViewLoaded) return;
    [self reloadRootLocalizedContent];
    [self updateRespringBarAnimated:NO];
}

- (void)updateRespringBarAnimated:(BOOL)animated {
    BOOL shouldShow = LGNeedsRespring() && !LGRespringBarDismissed();
    if (!self.lg_respringBar) return;
    LGRefreshRespringBarGlass(self.lg_respringBar);
    if (shouldShow == !self.lg_respringBar.hidden) {
        [self.view layoutIfNeeded];
        if (shouldShow) {
            LGScheduleRespringBarGlassRefresh(self.lg_respringBar);
        }
        return;
    }
    if (shouldShow) {
        self.lg_respringBar.hidden = NO;
        LGRefreshRespringBarGlass(self.lg_respringBar);
        if (animated) {
            [UIView animateWithDuration:0.22 animations:^{
                self.lg_respringBar.alpha = 1.0;
                self.lg_respringBar.transform = CGAffineTransformIdentity;
            } completion:^(__unused BOOL finished) {
                LGRefreshRespringBarGlass(self.lg_respringBar);
            }];
        } else {
            self.lg_respringBar.alpha = 1.0;
            self.lg_respringBar.transform = CGAffineTransformIdentity;
            LGRefreshRespringBarGlass(self.lg_respringBar);
        }
        LGScheduleRespringBarGlassRefresh(self.lg_respringBar);
    } else {
        void (^hideBlock)(void) = ^{
            self.lg_respringBar.alpha = 0.0;
            self.lg_respringBar.transform = CGAffineTransformMakeTranslation(0.0, 10.0);
        };
        void (^completion)(BOOL) = ^(BOOL finished) {
            (void)finished;
            self.lg_respringBar.hidden = YES;
        };
        if (animated) {
            [UIView animateWithDuration:0.18 animations:hideBlock completion:completion];
        } else {
            hideBlock();
            completion(YES);
        }
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.lg_scrollView) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - self.lg_lastFloatingGlassScrollRefreshTime < (1.0 / 30.0)) return;
    self.lg_lastFloatingGlassScrollRefreshTime = now;
    LGRefreshCircularBackItem(self.navigationItem.rightBarButtonItem);
    LGRefreshRespringBarGlass(self.lg_respringBar);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (scrollView == self.lg_scrollView && !decelerate) {
        LGRefreshCircularBackItem(self.navigationItem.rightBarButtonItem);
        LGRefreshRespringBarGlass(self.lg_respringBar);
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == self.lg_scrollView) {
        LGRefreshCircularBackItem(self.navigationItem.rightBarButtonItem);
        LGRefreshRespringBarGlass(self.lg_respringBar);
    }
}

- (UIView *)globalToggleRow {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = LGLocalized(@"prefs.control.enabled");
    titleLabel.font = [UIFont systemFontOfSize:16.5 weight:UIFontWeightRegular];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UISwitch *toggle = [[LGPrefsSwitchClass() alloc] initWithFrame:CGRectZero];
    toggle.onTintColor = [UIColor colorWithRed:0.039 green:0.518 blue:1.0 alpha:1.0]; // #0A84FF
    toggle.on = [self isGlobalEnabled];
    self.lg_globalToggle = toggle;
    toggle.translatesAutoresizingMaskIntoConstraints = NO;
    [toggle addAction:[UIAction actionWithHandler:^(__kindof UIAction * _Nonnull action) {
        UISwitch *sender = (UISwitch *)action.sender;
        LGWritePreferenceAndMaybeRequireRespring(@"Global.Enabled", @(sender.isOn));
        [self updateMenuAvailability];
        [self updateRespringBarAnimated:YES];
    }] forControlEvents:UIControlEventValueChanged];

    [row addSubview:titleLabel];
    [row addSubview:toggle];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:56.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16.0],
        [titleLabel.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:toggle.leadingAnchor constant:-12.0],
        [toggle.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16.0],
        [toggle.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    ]];
    return row;
}

- (void)applyNavigationBarStyle {
    LGApplyNavigationBarAppearance(self.navigationItem);
}



/// 微信风整块分隔线：0.5pt 细线
static UIView *LGPWeChatSeparatorLine(void) {
    UIView *line = [[UIView alloc] initWithFrame:CGRectZero];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    line.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return [UIColor colorWithWhite:1.0 alpha:0.08];
        }
        return [UIColor colorWithWhite:0.0 alpha:0.055];
    }];
    [line.heightAnchor constraintEqualToConstant:0.5].active = YES;
    return line;
}

/// 渐变横幅上的小胶囊
static UIView *LGPHeroPillView(NSString *text) {
    UIView *pill = [[UIView alloc] initWithFrame:CGRectZero];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    pill.layer.cornerRadius = 11.0;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.borderWidth = 0.5;
    pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.30].CGColor;

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = text;
    label.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.7;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [pill addSubview:label];

    [NSLayoutConstraint activateConstraints:@[
        [label.topAnchor constraintEqualToAnchor:pill.topAnchor constant:4.0],
        [label.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-4.0],
        [label.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:9.0],
        [label.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-9.0],
    ]];
    [pill setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [pill setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return pill;
}

/// 打包方式（无根 / 隐根 / 有根），由 Makefile 的 THEOS_PACKAGE_SCHEME 决定
static NSString *LGPPackageSchemeText(void) {
#if defined(LG_SCHEME_ROOTHIDE)
    return LGLocalized(@"prefs.dof.roothide");
#elif defined(LG_SCHEME_ROOTLESS)
    return LGLocalized(@"prefs.dof.rootless");
#else
    return LGLocalized(@"prefs.dof.rootful");
#endif
}

/// 顶部渐变横幅：图标 + 名称 + 简介 + 胶囊（无小字引导语）
- (UIView *)heroCard {
    UIView *hero = [[LGPHeroGradientView alloc] initWithFrame:CGRectZero];
    hero.translatesAutoresizingMaskIntoConstraints = NO;
    hero.layer.cornerRadius = 20.0;
    hero.layer.cornerCurve = kCACornerCurveContinuous;
    hero.layer.masksToBounds = YES;

    NSBundle *bundle = [NSBundle bundleForClass:[self class]];
    NSString *iconPath = [bundle pathForResource:@"icon@3x" ofType:@"png"];
    if (!iconPath.length) iconPath = [bundle pathForResource:@"icon" ofType:@"png"];
    UIImage *iconImage = iconPath.length ? [UIImage imageWithContentsOfFile:iconPath] : nil;

    UIView *iconBox = [[UIView alloc] initWithFrame:CGRectZero];
    iconBox.translatesAutoresizingMaskIntoConstraints = NO;
    iconBox.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    iconBox.layer.cornerRadius = 12.0;
    iconBox.layer.cornerCurve = kCACornerCurveContinuous;
    iconBox.layer.borderWidth = 0.5;
    iconBox.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.42].CGColor;

    UIImageView *iconView = [[UIImageView alloc] initWithImage:iconImage];
    iconView.contentMode = UIViewContentModeScaleAspectFill;
    iconView.layer.cornerRadius = 9.0;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.layer.masksToBounds = YES;
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    [iconBox addSubview:iconView];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = LGPrefsAppName();
    titleLabel.font = [UIFont systemFontOfSize:25.0 weight:UIFontWeightBlack];
    titleLabel.textColor = UIColor.whiteColor;
    titleLabel.adjustsFontSizeToFitWidth = YES;
    titleLabel.minimumScaleFactor = 0.7;
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    subtitleLabel.text = LGLocalized(@"prefs.hero.subtitle");
    subtitleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    subtitleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.86];
    subtitleLabel.numberOfLines = 0;
    subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *pillRow = [[UIView alloc] initWithFrame:CGRectZero];
    pillRow.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *pills = [[UIStackView alloc] initWithFrame:CGRectZero];
    pills.axis = UILayoutConstraintAxisHorizontal;
    pills.alignment = UIStackViewAlignmentCenter;
    pills.spacing = 6.0;
    pills.translatesAutoresizingMaskIntoConstraints = NO;
    [pillRow addSubview:pills];
    [NSLayoutConstraint activateConstraints:@[
        [pills.topAnchor constraintEqualToAnchor:pillRow.topAnchor],
        [pills.bottomAnchor constraintEqualToAnchor:pillRow.bottomAnchor],
        [pills.leadingAnchor constraintEqualToAnchor:pillRow.leadingAnchor],
        [pills.trailingAnchor constraintLessThanOrEqualToAnchor:pillRow.trailingAnchor],
    ]];

    NSString *version = LG_PACKAGE_VERSION.length ? LG_PACKAGE_VERSION : @"";
    NSMutableArray *items = [NSMutableArray array];
    if (version.length) [items addObject:LGPHeroPillView([@"v" stringByAppendingString:version])];
    [items addObject:LGPHeroPillView(LGLocalized(@"prefs.hero.pill.firmware"))];
    [items addObject:LGPHeroPillView(LGPPackageSchemeText())];
    for (UIView *pill in items) [pills addArrangedSubview:pill];

    [hero addSubview:iconBox];
    [hero addSubview:titleLabel];
    [hero addSubview:subtitleLabel];
    [hero addSubview:pillRow];
    [NSLayoutConstraint activateConstraints:@[
        [iconBox.topAnchor constraintEqualToAnchor:hero.topAnchor constant:18.0],
        [iconBox.leadingAnchor constraintEqualToAnchor:hero.leadingAnchor constant:18.0],
        [iconBox.widthAnchor constraintEqualToConstant:42.0],
        [iconBox.heightAnchor constraintEqualToConstant:42.0],
        [iconView.centerXAnchor constraintEqualToAnchor:iconBox.centerXAnchor],
        [iconView.centerYAnchor constraintEqualToAnchor:iconBox.centerYAnchor],
        [iconView.widthAnchor constraintEqualToConstant:34.0],
        [iconView.heightAnchor constraintEqualToConstant:34.0],

        [titleLabel.topAnchor constraintEqualToAnchor:iconBox.bottomAnchor constant:13.0],
        [titleLabel.leadingAnchor constraintEqualToAnchor:hero.leadingAnchor constant:18.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:hero.trailingAnchor constant:-18.0],

        [subtitleLabel.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:5.0],
        [subtitleLabel.leadingAnchor constraintEqualToAnchor:hero.leadingAnchor constant:18.0],
        [subtitleLabel.trailingAnchor constraintEqualToAnchor:hero.trailingAnchor constant:-18.0],

        [pillRow.topAnchor constraintEqualToAnchor:subtitleLabel.bottomAnchor constant:13.0],
        [pillRow.leadingAnchor constraintEqualToAnchor:hero.leadingAnchor constant:18.0],
        [pillRow.trailingAnchor constraintEqualToAnchor:hero.trailingAnchor constant:-18.0],
        [pillRow.bottomAnchor constraintEqualToAnchor:hero.bottomAnchor constant:-16.0],
    ]];
    return hero;
}

/// 18pt 圆角白卡（带轻微投影），行间细线从图标右侧起
- (UIView *)cardWithRows:(NSArray<UIView *> *)rows {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 18.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.shadowColor = UIColor.blackColor.CGColor;
    card.layer.shadowOpacity = 0.055;
    card.layer.shadowRadius = 9.0;
    card.layer.shadowOffset = CGSizeMake(0.0, 5.0);

    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 0.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];

    for (NSUInteger i = 0; i < rows.count; i++) {
        if (i > 0) {
            UIView *separatorRow = [[UIView alloc] initWithFrame:CGRectZero];
            separatorRow.translatesAutoresizingMaskIntoConstraints = NO;
            UIView *line = LGPWeChatSeparatorLine();
            [separatorRow addSubview:line];
            [NSLayoutConstraint activateConstraints:@[
                [line.leadingAnchor constraintEqualToAnchor:separatorRow.leadingAnchor constant:58.0],
                [line.trailingAnchor constraintEqualToAnchor:separatorRow.trailingAnchor],
                [line.topAnchor constraintEqualToAnchor:separatorRow.topAnchor],
                [line.bottomAnchor constraintEqualToAnchor:separatorRow.bottomAnchor],
            ]];
            [stack addArrangedSubview:separatorRow];
        }
        [stack addArrangedSubview:rows[i]];
    }
    return card;
}

/// 底部三行说明：版本 / 致谢 / 本人声明
- (UIView *)versionFooterRow {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    NSString *version = LG_PACKAGE_VERSION.length ? LG_PACKAGE_VERSION : @"";
    label.text = [NSString stringWithFormat:@"%@ %@ · %@ · %@\n%@\n%@",
                  LGLocalized(@"prefs.footer.version"), version,
                  LGLocalized(@"prefs.hero.pill.firmware"), LGPPackageSchemeText(),
                  LGLocalized(@"prefs.footer.credit"),
                  LGLocalized(@"prefs.footer.disclaimer")];
    label.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular];
    label.textColor = [UIColor tertiaryLabelColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}

- (UIView *)tileGridCardWithTiles:(NSArray<UIView *> *)tiles {
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    card.layer.cornerRadius = 18.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.shadowColor = UIColor.blackColor.CGColor;
    card.layer.shadowOpacity = 0.055;
    card.layer.shadowRadius = 9.0;
    card.layer.shadowOffset = CGSizeMake(0.0, 5.0);

    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 0.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
    ]];

    NSMutableArray<UIView *> *rowViews = [NSMutableArray array];
    for (NSUInteger index = 0; index < tiles.count; index += 2) {
        UIStackView *row = [[UIStackView alloc] initWithFrame:CGRectZero];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.spacing = 0.0;
        row.distribution = UIStackViewDistributionFillEqually;
        row.translatesAutoresizingMaskIntoConstraints = NO;

        [row addArrangedSubview:tiles[index]];
        if (index + 1 < tiles.count) {
            [row addArrangedSubview:tiles[index + 1]];
        } else {
            UIView *filler = [[UIView alloc] initWithFrame:CGRectZero];
            filler.translatesAutoresizingMaskIntoConstraints = NO;
            [row addArrangedSubview:filler];
        }
        [rowViews addObject:row];
    }

    for (NSUInteger i = 0; i < rowViews.count; i++) {
        if (i > 0) {
            UIView *line = [[UIView alloc] initWithFrame:CGRectZero];
            line.translatesAutoresizingMaskIntoConstraints = NO;
            line.backgroundColor = UIColor.separatorColor;
            [line.heightAnchor constraintEqualToConstant:0.5].active = YES;
            [stack addArrangedSubview:line];
        }
        [stack addArrangedSubview:rowViews[i]];
    }
    return card;
}

- (UIView *)navTileWithTitle:(NSString *)title color:(UIColor *)color symbolName:(NSString *)symbolName action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = UIColor.clearColor;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
    if (action) {
        [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    }

    UIView *chip = [[UIView alloc] initWithFrame:CGRectZero];
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    chip.backgroundColor = color ?: [UIColor systemBlueColor];
    chip.layer.cornerRadius = 9.0;
    chip.layer.cornerCurve = kCACornerCurveContinuous;
    chip.userInteractionEnabled = NO;

    UIView *glyph = LGMakeNavCardGlyphView(symbolName, UIColor.whiteColor);
    glyph.userInteractionEnabled = NO;
    [chip addSubview:glyph];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightMedium];
    titleLabel.textColor = UIColor.labelColor;
    titleLabel.numberOfLines = 2;
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [button addSubview:chip];
    [button addSubview:titleLabel];
    [NSLayoutConstraint activateConstraints:@[
        [button.heightAnchor constraintGreaterThanOrEqualToConstant:84.0],
        [chip.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:14.0],
        [chip.topAnchor constraintEqualToAnchor:button.topAnchor constant:14.0],
        [chip.widthAnchor constraintEqualToConstant:29.0],
        [chip.heightAnchor constraintEqualToConstant:29.0],
        [glyph.centerXAnchor constraintEqualToAnchor:chip.centerXAnchor],
        [glyph.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
        [titleLabel.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:14.0],
        [titleLabel.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-10.0],
        [titleLabel.topAnchor constraintEqualToAnchor:chip.bottomAnchor constant:9.0],
        [titleLabel.bottomAnchor constraintLessThanOrEqualToAnchor:button.bottomAnchor constant:-10.0],
    ]];
    return button;
}

- (void)openAuthorRepo {
    NSArray<NSString *> *candidates = @[
        @"sileo://source/https://xiaohuoche1.github.io/jibo-repo/",
        @"zbra://sources/add/https://xiaohuoche1.github.io/jibo-repo/",
        @"https://xiaohuoche1.github.io/jibo-repo/",
    ];
    [self openFirstAvailableURL:candidates index:0];
}

- (void)openFirstAvailableURL:(NSArray<NSString *> *)candidates index:(NSUInteger)index {
    if (index >= candidates.count) {
        LGPresentInfoSheet(self,
                           LGLocalized(@"prefs.misc.source.title"),
                           @"xiaohuoche1.github.io/jibo-repo/");
        return;
    }
    NSURL *url = [NSURL URLWithString:candidates[index]];
    if (!url) {
        [self openFirstAvailableURL:candidates index:index + 1];
        return;
    }
    __weak typeof(self) weakSelf = self;
    [UIApplication.sharedApplication openURL:url
                                     options:@{}
                           completionHandler:^(BOOL success) {
        if (success) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf openFirstAvailableURL:candidates index:index + 1];
        });
    }];
}

- (UIView *)navCardWithTitle:(NSString *)title subtitle:(NSString *)subtitle color:(UIColor *)color symbolName:(NSString *)symbolName action:(SEL)action {
    return [self navCardWithTitle:title subtitle:subtitle color:color
                            image:nil symbolName:symbolName action:action];
}

- (UIView *)navCardWithTitle:(NSString *)title subtitle:(NSString *)subtitle color:(UIColor *)color image:(UIImage *)image action:(SEL)action {
    return [self navCardWithTitle:title subtitle:subtitle color:color
                            image:image symbolName:nil action:action];
}

- (UIView *)navCardWithTitle:(NSString *)title subtitle:(NSString *)subtitle color:(UIColor *)color image:(UIImage *)image symbolName:(NSString *)symbolName action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.backgroundColor = UIColor.clearColor;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
    if (action) {
        [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    }

    UIView *chip = [[UIView alloc] initWithFrame:CGRectZero];
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    chip.backgroundColor = color ?: [UIColor systemBlueColor];
    chip.layer.cornerRadius = 10.0;
    chip.layer.cornerCurve = kCACornerCurveContinuous;
    chip.userInteractionEnabled = NO;

    UIView *glyph = image ? [[UIImageView alloc] initWithImage:image]
                          : LGMakeNavCardGlyphView(symbolName, UIColor.whiteColor);
    glyph.userInteractionEnabled = NO;
    if (image) {
        glyph.translatesAutoresizingMaskIntoConstraints = NO;
        ((UIImageView *)glyph).contentMode = UIViewContentModeScaleAspectFit;
        glyph.layer.cornerRadius = 4.0;
        glyph.layer.masksToBounds = YES;
        [NSLayoutConstraint activateConstraints:@[
            [glyph.widthAnchor constraintEqualToConstant:19.0],
            [glyph.heightAnchor constraintEqualToConstant:19.0],
        ]];
    }
    [chip addSubview:glyph];

    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:16.5 weight:UIFontWeightMedium];
    titleLabel.textColor = UIColor.labelColor;
    titleLabel.numberOfLines = 1;
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.tintColor = [UIColor colorWithWhite:0.78 alpha:1.0];
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    [chevron setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [chevron setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    [button addSubview:chip];
    [button addSubview:titleLabel];
    [button addSubview:chevron];
    [NSLayoutConstraint activateConstraints:@[
        [button.heightAnchor constraintGreaterThanOrEqualToConstant:56.0],
        [chip.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:14.0],
        [chip.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [chip.widthAnchor constraintEqualToConstant:32.0],
        [chip.heightAnchor constraintEqualToConstant:32.0],
        [glyph.centerXAnchor constraintEqualToAnchor:chip.centerXAnchor],
        [glyph.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor],
        [titleLabel.leadingAnchor constraintEqualToAnchor:chip.trailingAnchor constant:12.0],
        [titleLabel.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor constant:-8.0],
        [chevron.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-14.0],
        [chevron.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [chevron.widthAnchor constraintEqualToConstant:10.0],
        [chevron.heightAnchor constraintEqualToConstant:18.0],
    ]];
    return button;
}

- (void)pushSurfaceWithIdentifier:(NSString *)identifier {
    LGPSurfaceController *controller = [[LGPSurfaceController alloc] initWithTitle:LGPrefsSurfaceTitle(identifier)
                                                                          subtitle:LGPrefsSurfaceSubtitle(identifier)
                                                                         tintColor:LGPrefsSurfaceTintColor(identifier)
                                                                        identifier:identifier
                                                                             items:LGPrefsSurfaceItems(identifier)];
    [self.navigationController pushViewController:controller animated:YES];
}

- (void)openHomescreen { [self pushSurfaceWithIdentifier:LGPrefsSurfaceHomescreen]; }
- (void)openLockscreen { [self pushSurfaceWithIdentifier:LGPrefsSurfaceLockscreen]; }
- (void)openAppLibrary { [self pushSurfaceWithIdentifier:LGPrefsSurfaceAppLibrary]; }
- (void)openSurfaces { [self pushSurfaceWithIdentifier:LGPrefsSurfaceSurfaces]; }
- (void)openPrefsSettings { [self pushSurfaceWithIdentifier:LGPrefsSurfaceSettings]; }
- (void)openMoreOptions { [self pushSurfaceWithIdentifier:LGPrefsSurfaceMoreOptions]; }
- (void)handleAboutPressed { [self openMoreOptions]; }

- (void)handleResetPressed {
    LGPresentResetConfirmation(self);
}

- (void)handleApplyPressed {
    LGForceSynchronizePreferences();
}

- (void)handleRespringPressed {
    LGSetRespringBarDismissed(YES);
    [self updateRespringBarAnimated:YES];
    LGPresentRespringConfirmation(self);
}

- (void)handleExitSafeModePressed {
    if (!LGBackboardSafeModeActive()) {
        [self updateSafeModeAvailability];
        return;
    }
    LGClearBackboardSafeMode();
    notify_post(LGPrefsRespringNotificationCString);
}

- (void)showSponsor {
    UIViewController *panel = [[UIViewController alloc] init];
    panel.modalPresentationStyle = UIModalPresentationOverFullScreen;
    panel.view.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:CGRectZero];
    backdrop.backgroundColor = UIColor.clearColor;
    backdrop.translatesAutoresizingMaskIntoConstraints = NO;
    [backdrop addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    [panel.view addSubview:backdrop];

    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [panel.view addSubview:card];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.text = LGLocalized(@"prefs.sponsor.panel.title");
    title.font = [UIFont boldSystemFontOfSize:17.0];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    NSBundle *bundle = [NSBundle bundleForClass:self.class];
    UIImage *qrImage = [UIImage imageNamed:@"SponsorQR" inBundle:bundle compatibleWithTraitCollection:nil];
    UIImageView *qr = [[UIImageView alloc] initWithImage:qrImage];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 8.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectZero];
    hint.text = LGLocalized(@"prefs.sponsor.panel.hint");
    hint.font = [UIFont systemFontOfSize:13.0];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:LGLocalized(@"prefs.sponsor.panel.close") forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15.0];
    [close addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [backdrop.topAnchor constraintEqualToAnchor:panel.view.topAnchor],
        [backdrop.leadingAnchor constraintEqualToAnchor:panel.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:panel.view.trailingAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:panel.view.bottomAnchor],

        [card.centerXAnchor constraintEqualToAnchor:panel.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:panel.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:200.0],
        [qr.heightAnchor constraintEqualToAnchor:qr.widthAnchor multiplier:1.07],

        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    self.lg_sponsorPanel = panel;
    [self presentViewController:panel animated:YES completion:nil];
}

- (void)closeSponsorPanel {
    UIViewController *panel = self.lg_sponsorPanel ?: self.presentedViewController;
    self.lg_sponsorPanel = nil;
    if (!panel) return;
    [panel dismissViewControllerAnimated:YES completion:nil];
}

- (void)joinQQGroup {
    NSURL *group = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (group) {
        [UIApplication.sharedApplication openURL:group options:@{} completionHandler:^(BOOL success) {
            if (success) return;
            NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
            if (web) [UIApplication.sharedApplication openURL:web options:@{} completionHandler:nil];
        }];
    }
}

- (void)handleLaterPressed {
    LGSetRespringBarDismissed(YES);
    [self updateRespringBarAnimated:YES];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static NSString * const WGTargetBundleIdentifier = @"com.tencent.xin";
static char WGNavigationSnapshotKey;
static char WGGlassBackdropKey;

@interface WGNavigationSnapshot : NSObject
@property (nonatomic, strong) UINavigationBarAppearance *standard;
@property (nonatomic, strong) UINavigationBarAppearance *scrollEdge;
@property (nonatomic, strong) UINavigationBarAppearance *compact;
@property (nonatomic, strong) UIColor *tintColor;
@end
@implementation WGNavigationSnapshot
@end

static BOOL WGIsTargetProcess(void) {
    return [NSBundle.mainBundle.bundleIdentifier isEqualToString:WGTargetBundleIdentifier];
}

static UIVisualEffect *WGGlassEffect(void) {
    if (UIAccessibilityIsReduceTransparencyEnabled()) return nil;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26.0, *)) {
        return [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    }
#endif
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
}

static UIView *WGNewGlassBackdrop(CGRect frame, CGFloat radius) {
    UIVisualEffect *effect = WGGlassEffect();
    UIView *view = effect ? [[UIVisualEffectView alloc] initWithEffect:effect] : [[UIView alloc] initWithFrame:frame];
    view.frame = frame;
    view.userInteractionEnabled = NO;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    view.layer.cornerRadius = radius;
    view.layer.masksToBounds = YES;
    if (!effect) view.backgroundColor = UIColor.secondarySystemBackgroundColor;
    view.layer.borderWidth = 0.5;
    view.layer.borderColor = [UIColor.separatorColor colorWithAlphaComponent:0.22].CGColor;
    return view;
}

static void WGInstallBackdropOnInputHost(UIView *host) {
    if (!host || objc_getAssociatedObject(host, &WGGlassBackdropKey)) return;
    UIView *backdrop = WGNewGlassBackdrop(host.bounds, 18.0);
    [host insertSubview:backdrop atIndex:0];
    objc_setAssociatedObject(host, &WGGlassBackdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    host.backgroundColor = UIColor.clearColor;
    host.layer.cornerRadius = 18.0;
    host.layer.masksToBounds = YES;
}

static NSArray<UIView *> *WGSubviewsOfClass(UIView *root, Class wantedClass) {
    if (!root || !wantedClass) return @[];
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (pending.count && visited < 1400) {
        UIView *view = pending.lastObject;
        [pending removeLastObject];
        visited++;
        if ([view isKindOfClass:wantedClass]) [found addObject:view];
        [pending addObjectsFromArray:view.subviews];
    }
    return found;
}

static BOOL WGNameContainsAny(NSString *name, NSArray<NSString *> *tokens) {
    NSString *lower = name.lowercaseString;
    for (NSString *token in tokens) {
        if ([lower containsString:token]) return YES;
    }
    return NO;
}

static BOOL WGIsChatController(UIViewController *controller) {
    NSString *name = NSStringFromClass(controller.class);
    return WGNameContainsAny(name, @[@"msgcontent", @"chatroom", @"chatview", @"chatcontroller", @"conversation"]);
}

static BOOL WGIsProfileController(UIViewController *controller) {
    NSString *name = NSStringFromClass(controller.class);
    return WGNameContainsAny(name, @[@"profile", @"contactinfo", @"personalcenter", @"myprofile", @"mineview", @"moreview"]);
}

static void WGApplyGlassToNavigationBar(UINavigationBar *bar) {
    if (!bar) return;
    WGNavigationSnapshot *snapshot = objc_getAssociatedObject(bar, &WGNavigationSnapshotKey);
    if (!snapshot) {
        snapshot = [WGNavigationSnapshot new];
        snapshot.standard = [bar.standardAppearance copy];
        snapshot.scrollEdge = [bar.scrollEdgeAppearance copy];
        snapshot.compact = [bar.compactAppearance copy];
        snapshot.tintColor = bar.tintColor;
        objc_setAssociatedObject(bar, &WGNavigationSnapshotKey, snapshot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UINavigationBarAppearance *appearance = [bar.standardAppearance copy] ?: [UINavigationBarAppearance new];
    UIVisualEffect *effect = WGGlassEffect();
    appearance.backgroundEffect = effect;
    appearance.backgroundColor = effect ? UIColor.clearColor : UIColor.secondarySystemBackgroundColor;
    appearance.shadowColor = UIColor.clearColor;
    bar.standardAppearance = appearance;
    bar.scrollEdgeAppearance = [appearance copy];
    bar.compactAppearance = [appearance copy];
    bar.tintColor = UIColor.systemBlueColor;
}

static void WGRestoreNavigationBar(UINavigationBar *bar) {
    if (!bar) return;
    WGNavigationSnapshot *snapshot = objc_getAssociatedObject(bar, &WGNavigationSnapshotKey);
    if (!snapshot) return;
    bar.standardAppearance = snapshot.standard;
    bar.scrollEdgeAppearance = snapshot.scrollEdge;
    bar.compactAppearance = snapshot.compact;
    bar.tintColor = snapshot.tintColor;
    objc_setAssociatedObject(bar, &WGNavigationSnapshotKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void WGApplyGlassToTabBar(UITabBar *bar) {
    if (!bar) return;
    UITabBarAppearance *appearance = [bar.standardAppearance copy] ?: [UITabBarAppearance new];
    UIVisualEffect *effect = WGGlassEffect();
    appearance.backgroundEffect = effect;
    appearance.backgroundColor = effect ? UIColor.clearColor : UIColor.secondarySystemBackgroundColor;
    appearance.shadowColor = UIColor.clearColor;
    appearance.stackedLayoutAppearance.selected.iconColor = UIColor.systemBlueColor;
    appearance.stackedLayoutAppearance.selected.titleTextAttributes = @{ NSForegroundColorAttributeName: UIColor.systemBlueColor };
    appearance.inlineLayoutAppearance.selected.iconColor = UIColor.systemBlueColor;
    appearance.inlineLayoutAppearance.selected.titleTextAttributes = @{ NSForegroundColorAttributeName: UIColor.systemBlueColor };
    appearance.compactInlineLayoutAppearance.selected.iconColor = UIColor.systemBlueColor;
    appearance.compactInlineLayoutAppearance.selected.titleTextAttributes = @{ NSForegroundColorAttributeName: UIColor.systemBlueColor };
    bar.standardAppearance = appearance;
    bar.scrollEdgeAppearance = [appearance copy];
    bar.tintColor = UIColor.systemBlueColor;
}

static void WGStyleChatInputs(UIView *root) {
    for (UIView *input in WGSubviewsOfClass(root, UITextField.class)) {
        UIView *host = input.superview;
        NSUInteger depth = 0;
        while (host && depth < 4 && (host.bounds.size.height < 32.0 || host.bounds.size.height > 112.0)) {
            host = host.superview;
            depth++;
        }
        if (host && host.bounds.size.height >= 32.0 && host.bounds.size.height <= 112.0) WGInstallBackdropOnInputHost(host);
    }
    for (UIView *input in WGSubviewsOfClass(root, UITextView.class)) {
        UIView *host = input.superview;
        NSUInteger depth = 0;
        while (host && depth < 4 && (host.bounds.size.height < 32.0 || host.bounds.size.height > 112.0)) {
            host = host.superview;
            depth++;
        }
        if (host && host.bounds.size.height >= 32.0 && host.bounds.size.height <= 112.0) WGInstallBackdropOnInputHost(host);
    }
}

static void WGStyleProfileCells(UIView *root) {
    for (UITableView *table in WGSubviewsOfClass(root, UITableView.class)) {
        table.backgroundColor = UIColor.clearColor;
        for (UITableViewCell *cell in table.visibleCells) {
            if (cell.backgroundView || objc_getAssociatedObject(cell, &WGGlassBackdropKey)) continue;
            UIView *backdrop = WGNewGlassBackdrop(cell.bounds, 14.0);
            cell.backgroundView = backdrop;
            cell.backgroundColor = UIColor.clearColor;
            objc_setAssociatedObject(cell, &WGGlassBackdropKey, backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void WGApplyThemeToController(UIViewController *controller) {
    if (!controller || !WGIsTargetProcess()) return;

    UITabBarController *tabController = controller.tabBarController;
    if ([controller isKindOfClass:UITabBarController.class]) tabController = (UITabBarController *)controller;
    if (tabController) WGApplyGlassToTabBar(tabController.tabBar);

    BOOL isChat = WGIsChatController(controller);
    BOOL isProfile = WGIsProfileController(controller);
    UINavigationBar *navigationBar = controller.navigationController.navigationBar;
    if ([controller isKindOfClass:UINavigationController.class]) {
        navigationBar = ((UINavigationController *)controller).navigationBar;
    }
    if (isChat || isProfile) WGApplyGlassToNavigationBar(navigationBar);
    else WGRestoreNavigationBar(navigationBar);

    if (isChat) WGStyleChatInputs(controller.view);
    if (isProfile) WGStyleProfileCells(controller.view);
}

@interface UIViewController (WXLiquidGlassHook)
- (void)wg_liquidGlass_viewDidAppear:(BOOL)animated;
@end

@implementation UIViewController (WXLiquidGlassHook)
- (void)wg_liquidGlass_viewDidAppear:(BOOL)animated {
    [self wg_liquidGlass_viewDidAppear:animated];
    if (WGIsTargetProcess()) WGApplyThemeToController(self);
}
@end

__attribute__((constructor))
static void WGInstallHooks(void) {
    @autoreleasepool {
        if (!WGIsTargetProcess()) return;
        Method original = class_getInstanceMethod(UIViewController.class, @selector(viewDidAppear:));
        Method replacement = class_getInstanceMethod(UIViewController.class, @selector(wg_liquidGlass_viewDidAppear:));
        if (original && replacement) method_exchangeImplementations(original, replacement);
    }
}

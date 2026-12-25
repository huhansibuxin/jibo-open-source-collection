#import "WXGlassView.h"
#import "WXTheme.h"
#import <objc/message.h>
#import <objc/runtime.h>

static const void *kWXGlassAssocKey = &kWXGlassAssocKey;
static const void *kWXBarSavedStateKey = &kWXBarSavedStateKey;
static const void *kWXBgOriginalHiddenKey = &kWXBgOriginalHiddenKey;

static NSHashTable<WXGlassView *> *sWXAllGlasses = nil;
static NSHashTable<UIView *> *sWXHosts = nil;

@interface WXGlassView ()

@property (nonatomic, strong) UIView *tintView;
@property (nonatomic, strong) CAGradientLayer *specularGradient;
@property (nonatomic, strong) CAShapeLayer *specularMask;
@property (nonatomic, strong) CAShapeLayer *edgeLayer;

@end

@implementation WXGlassView

+ (void)initialize {
    if (self == [WXGlassView class]) {
        sWXAllGlasses = [NSHashTable weakObjectsHashTable];
        sWXHosts = [NSHashTable weakObjectsHashTable];
    }
}

+ (Class)layerClass {
    return NSClassFromString(@"CABackdropLayer") ?: [CALayer class];
}

+ (instancetype)glassWithFrame:(CGRect)frame cornerRadius:(CGFloat)radius {
    WXGlassView *glass = [[WXGlassView alloc] initWithFrame:frame];
    glass.wxCornerRadius = radius;
    [glass refreshParameters];
    return glass;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        self.clipsToBounds = YES;
        if (@available(iOS 13.0, *)) {
            self.layer.cornerCurve = kCACornerCurveContinuous;
        }

        _tintView = [[UIView alloc] initWithFrame:self.bounds];
        _tintView.userInteractionEnabled = NO;
        _tintView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _tintView.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection *traitCollection) {
            WXTheme *theme = [WXTheme shared];
            if (traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:0.0 alpha:theme.tintAlphaDark];
            }
            return [UIColor colorWithWhite:1.0 alpha:theme.tintAlphaLight];
        }];
        [self addSubview:_tintView];

        _specularGradient = [CAGradientLayer layer];
        _specularGradient.locations = @[@0.0, @0.14, @0.38, @0.62, @0.86, @1.0];
        _specularGradient.startPoint = CGPointMake(0.0, 0.0);
        _specularGradient.endPoint = CGPointMake(1.0, 1.0);
        _specularMask = [CAShapeLayer layer];
        _specularMask.fillColor = UIColor.clearColor.CGColor;
        _specularMask.strokeColor = UIColor.blackColor.CGColor;
        _specularMask.lineWidth = 1.4;
        _specularGradient.mask = _specularMask;
        [self.layer addSublayer:_specularGradient];

        _edgeLayer = [CAShapeLayer layer];
        _edgeLayer.fillColor = UIColor.clearColor.CGColor;
        _edgeLayer.lineWidth = 1.0;
        [self.layer addSublayer:_edgeLayer];

        [self updateSpecularColors];
        [self updateEdgeColor];
    }
    return self;
}

- (void)setWxCornerRadius:(CGFloat)wxCornerRadius {
    _wxCornerRadius = wxCornerRadius;
    self.layer.cornerRadius = wxCornerRadius;
    [self setNeedsLayout];
}

- (void)refreshParameters {
    WXTheme *theme = [WXTheme shared];
    _wxBlurRadius = theme.blurRadius;
    _wxSaturation = theme.saturation;
    _wxContrast = theme.contrast;
    _wxSpecularOpacity = theme.specularOpacity;
    [self updateSpecularColors];
    [self applyFilters];
    [self setNeedsLayout];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self applyFilters];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _tintView.frame = self.bounds;

    CGRect bounds = self.bounds;
    CGFloat radius = self.wxCornerRadius;
    if (radius <= 0.0) radius = self.layer.cornerRadius;

    _specularGradient.frame = bounds;
    CGRect inset = CGRectInset(bounds, 0.7, 0.7);
    _specularMask.frame = bounds;
    _specularMask.path = [UIBezierPath bezierPathWithRoundedRect:inset
                                                    cornerRadius:MAX(0.0, radius - 0.7)].CGPath;

    _edgeLayer.frame = bounds;
    _edgeLayer.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5)
                                                cornerRadius:MAX(0.0, radius - 0.5)].CGPath;

    [self applyFilters];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (previousTraitCollection.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self updateEdgeColor];
        // 动态 tint 颜色在 trait 变化后需要刷新
        [self setNeedsLayout];
    }
}

- (void)updateSpecularColors {
    CGFloat a = self.wxSpecularOpacity;
    if (a <= 0.01) {
        _specularGradient.hidden = YES;
        return;
    }
    _specularGradient.hidden = NO;
    _specularGradient.colors = @[
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:a * 0.34].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:a * 0.12].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        (__bridge id)[UIColor colorWithWhite:0.0 alpha:a * 0.04].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:a * 0.10].CGColor,
        (__bridge id)[UIColor colorWithWhite:1.0 alpha:a * 0.22].CGColor
    ];
}

- (void)updateEdgeColor {
    UIColor *color = [UIColor colorWithWhite:1.0 alpha:0.32];
    if (@available(iOS 13.0, *)) {
        color = [color resolvedColorWithTraitCollection:self.traitCollection];
    }
    _edgeLayer.strokeColor = color.CGColor;
}

- (void)applyFilters {
    CALayer *layer = self.layer;
    Class backdropClass = NSClassFromString(@"CABackdropLayer");
    if (!backdropClass || ![layer isKindOfClass:backdropClass]) return;

    @try {
        [layer setValue:@NO forKey:@"layerUsesCoreImageFilters"];
        [layer setValue:@YES forKey:@"windowServerAware"];
        [layer setValue:@(0.4) forKey:@"scale"];

        Class filterClass = NSClassFromString(@"CAFilter");
        if (!filterClass) return;

        NSMutableArray *filters = [NSMutableArray array];
        id (*msgSend)(id, SEL, NSString *) = (id (*)(id, SEL, NSString *))objc_msgSend;

        if (self.wxBlurRadius > 0.1) {
            id blur = msgSend(filterClass, NSSelectorFromString(@"filterWithType:"), @"gaussianBlur");
            if (blur) {
                @try { [blur setValue:@(self.wxBlurRadius) forKey:@"inputRadius"]; }
                @catch (__unused NSException *e) {}
                [filters addObject:blur];
            }
        }
        if (self.wxSaturation > 1.01) {
            id saturate = msgSend(filterClass, NSSelectorFromString(@"filterWithType:"), @"colorSaturate");
            if (saturate) {
                @try { [saturate setValue:@(self.wxSaturation) forKey:@"inputAmount"]; }
                @catch (__unused NSException *e) {}
                [filters addObject:saturate];
            }
        }
        if (fabs(self.wxContrast - 1.0) > 0.01) {
            id contrast = msgSend(filterClass, NSSelectorFromString(@"filterWithType:"), @"colorContrast");
            if (contrast) {
                @try { [contrast setValue:@(self.wxContrast) forKey:@"inputAmount"]; }
                @catch (__unused NSException *e) {}
                [filters addObject:contrast];
            }
        }
        layer.filters = filters;
    } @catch (NSException *exception) {
        [[WXTheme shared] log:@"applyFilters error: %@", exception.reason];
    }
}

#pragma mark - host installation

+ (UIView *)firstBarBackgroundView:(UIView *)host {
    Class bgClass = objc_getClass("_UIBarBackground");
    for (UIView *sub in host.subviews) {
        if ((bgClass && [sub isKindOfClass:bgClass]) ||
            [NSStringFromClass(sub.class) containsString:@"BarBackground"]) {
            return sub;
        }
    }
    return nil;
}

/// 幂等：每次 layoutSubviews 都调用。系统可能在首次布局之后才创建/重建 _UIBarBackground，
/// 或在后续布局中把 hidden 重置，因此不能只在首次安装时处理一次。
+ (void)configureBarBackground:(UIView *)host {
    if (!host) return;

    // 1) 首次保存 bar 自身原始外观，便于关闭时恢复
    if (!objc_getAssociatedObject(host, kWXBarSavedStateKey)) {
        NSMutableDictionary *state = [NSMutableDictionary dictionary];
        if ([host isKindOfClass:[UINavigationBar class]]) {
            UINavigationBar *nb = (UINavigationBar *)host;
            state[@"bgColor"] = nb.backgroundColor ?: NSNull.null;
            state[@"barTint"] = nb.barTintColor ?: NSNull.null;
            state[@"bgImage"] = [nb backgroundImageForBarMetrics:UIBarMetricsDefault] ?: NSNull.null;
            state[@"shadowImage"] = nb.shadowImage ?: NSNull.null;
        } else if ([host isKindOfClass:[UITabBar class]]) {
            UITabBar *tb = (UITabBar *)host;
            state[@"bgColor"] = tb.backgroundColor ?: NSNull.null;
            state[@"barTint"] = tb.barTintColor ?: NSNull.null;
            state[@"bgImage"] = tb.backgroundImage ?: NSNull.null;
            state[@"shadowImage"] = tb.shadowImage ?: NSNull.null;
        }
        state[@"clips"] = @(host.clipsToBounds);
        objc_setAssociatedObject(host, kWXBarSavedStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 2) 把 bar 自身背景透明化（玻璃的 backdrop 才能采样到 bar 下方的页面内容）
    UIImage *emptyImage = [UIImage new];
    if ([host isKindOfClass:[UINavigationBar class]]) {
        UINavigationBar *nb = (UINavigationBar *)host;
        nb.backgroundColor = UIColor.clearColor;
        nb.barTintColor = UIColor.clearColor;
        [nb setBackgroundImage:emptyImage forBarMetrics:UIBarMetricsDefault];
        nb.shadowImage = emptyImage;
    } else if ([host isKindOfClass:[UITabBar class]]) {
        UITabBar *tb = (UITabBar *)host;
        tb.backgroundColor = UIColor.clearColor;
        tb.barTintColor = UIColor.clearColor;
        tb.backgroundImage = emptyImage;
        tb.shadowImage = emptyImage;
    }

    // 3) 隐藏系统背景 view（每次都重新隐藏，防系统重建/重置）
    Class bgClass = objc_getClass("_UIBarBackground");
    for (UIView *sub in host.subviews) {
        BOOL isSysBg = (bgClass && [sub isKindOfClass:bgClass]);
        BOOL isNameBg = [NSStringFromClass(sub.class) containsString:@"BarBackground"];
        if (!isSysBg && !isNameBg) continue;

        NSNumber *origHidden = objc_getAssociatedObject(sub, kWXBgOriginalHiddenKey);
        if (!origHidden) {
            objc_setAssociatedObject(sub, kWXBgOriginalHiddenKey,
                                     @(sub.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        sub.hidden = YES;
        sub.alpha = 0.0;
    }
}

+ (void)restoreBarBackground:(UIView *)host {
    if (!host) return;

    NSDictionary *state = objc_getAssociatedObject(host, kWXBarSavedStateKey);
    if (state) {
        id (^val)(NSString *) = ^id(NSString *key) {
            id v = state[key];
            return [v isKindOfClass:[NSNull class]] ? nil : v;
        };
        if ([host isKindOfClass:[UINavigationBar class]]) {
            UINavigationBar *nb = (UINavigationBar *)host;
            nb.backgroundColor = val(@"bgColor");
            nb.barTintColor = val(@"barTint");
            [nb setBackgroundImage:(UIImage *)val(@"bgImage") forBarMetrics:UIBarMetricsDefault];
            nb.shadowImage = val(@"shadowImage");
        } else if ([host isKindOfClass:[UITabBar class]]) {
            UITabBar *tb = (UITabBar *)host;
            tb.backgroundColor = val(@"bgColor");
            tb.barTintColor = val(@"barTint");
            tb.backgroundImage = val(@"bgImage");
            tb.shadowImage = val(@"shadowImage");
        }
        host.clipsToBounds = [state[@"clips"] boolValue];
        objc_setAssociatedObject(host, kWXBarSavedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    for (UIView *sub in host.subviews) {
        NSNumber *origHidden = objc_getAssociatedObject(sub, kWXBgOriginalHiddenKey);
        if (origHidden) {
            sub.hidden = origHidden.boolValue;
            sub.alpha = 1.0;
            objc_setAssociatedObject(sub, kWXBgOriginalHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

+ (void)applyToHost:(UIView *)host cornerRadius:(CGFloat)radius {
    if (!host || CGRectIsEmpty(host.bounds)) return;

    BOOL enabled = [WXTheme shared].enabled;
    WXGlassView *glass = objc_getAssociatedObject(host, kWXGlassAssocKey);

    if (enabled) {
        if (!glass) {
            glass = [[WXGlassView alloc] initWithFrame:host.bounds];
            glass.wxCornerRadius = radius;
            glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

            // 插到系统背景之下（背景会被隐藏），保证玻璃位于 bar 内容（标题/按钮/图标）之下
            UIView *bg = [self firstBarBackgroundView:host];
            if (bg) {
                [host insertSubview:glass belowSubview:bg];
            } else {
                [host insertSubview:glass atIndex:0];
            }

            objc_setAssociatedObject(host, kWXGlassAssocKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [sWXAllGlasses addObject:glass];
            [sWXHosts addObject:host];
        }

        // 每次布局都幂等处理背景（修复背景延迟创建/被系统重置导致玻璃被盖住）
        [self configureBarBackground:host];

        glass.frame = host.bounds;
        glass.wxCornerRadius = radius;
        glass.hidden = NO;
        glass.alpha = 1.0;
        [glass refreshParameters];
    } else {
        if (glass) glass.hidden = YES;
        [self restoreBarBackground:host];
    }
}

+ (NSUInteger)installedHostCount {
    return sWXHosts.allObjects.count;
}

+ (void)refreshAll {
    for (UIView *host in sWXHosts.allObjects) {
        CGFloat radius = 0.0;
        [self applyToHost:host cornerRadius:radius];
    }
    for (WXGlassView *glass in sWXAllGlasses.allObjects) {
        [glass refreshParameters];
    }
}

@end

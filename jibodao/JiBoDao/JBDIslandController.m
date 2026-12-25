#import "JBDIslandController.h"
#import "JBDIslandView.h"
#import "JBDMediaRemote.h"
#import "JBDPrefs.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdio.h>
#import <stdarg.h>
#import <math.h>
#import <CoreFoundation/CoreFoundation.h>

static NSInteger JBDLastLoggedMode = -1;

static void JBDLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDate date], msg ?: @""];
    for (NSString *path in @[@"/var/mobile/Documents/JiBoDao.log", @"/tmp/JiBoDao.log"]) {
        FILE *fp = fopen(path.UTF8String, "a");
        if (fp) {
            fputs(line.UTF8String, fp);
            fclose(fp);
            break;
        }
    }
}

#pragma mark - 窗口（只显示、不吃触摸）

@interface JBDWindow : UIWindow
@property (nonatomic, assign) BOOL tapEnabled;
@end

@implementation JBDWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeVisibleWithoutLogin { return YES; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.tapEnabled || !self.rootViewController) return nil;
    UIView *island = self.rootViewController.view.subviews.firstObject;
    if (!island || island.hidden || island.alpha < 0.01) return nil;
    CGPoint p = [island convertPoint:point fromView:self];
    if ([island pointInside:p withEvent:event]) {
        UIView *hit = [island hitTest:p withEvent:event];
        return hit ?: island;
    }
    return nil;
}
@end

#pragma mark - App 名 / 图标

static NSCache *JBDIconCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [[NSCache alloc] init]; cache.countLimit = 40; });
    return cache;
}

static UIImage *JBDFallbackIcon(NSString *name) {
    NSString *letter = name.length ? [[name substringToIndex:1] uppercaseString] : @"?";
    CGSize size = CGSizeMake(84, 84);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithWhite:0.22 alpha:1.0] setFill];
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:18];
        [path fill];
        NSDictionary *attrs = @{
            NSForegroundColorAttributeName: [UIColor whiteColor],
            NSFontAttributeName: [UIFont systemFontOfSize:40 weight:UIFontWeightSemibold],
        };
        CGSize textSize = [letter sizeWithAttributes:attrs];
        [letter drawAtPoint:CGPointMake((size.width - textSize.width) / 2.0, (size.height - textSize.height) / 2.0)
              withAttributes:attrs];
    }];
}

static UIImage *JBDIconForBundle(NSString *bundleID) {
    if (bundleID.length == 0) return nil;
    UIImage *cached = [JBDIconCache() objectForKey:bundleID];
    if (cached) return cached;
    UIImage *icon = nil;
    @try {
        SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
        if ([[UIImage class] respondsToSelector:sel]) {
            typedef id (*Fn)(id, SEL, NSString *, int, CGFloat);
            Fn fn = (Fn)[[UIImage class] methodForSelector:sel];
            icon = fn([UIImage class], sel, bundleID, 0, [UIScreen mainScreen].scale);
        }
    } @catch (NSException *e) {}
    if (icon) [JBDIconCache() setObject:icon forKey:bundleID];
    return icon;
}

static NSString *JBDAppNameForBundle(NSString *bundleID) {
    if (bundleID.length == 0) return nil;
    NSString *name = nil;
    @try {
        Class ctl = objc_getClass("SBApplicationController");
        if ([ctl respondsToSelector:@selector(sharedInstance)]) {
            id shared = ((id (*)(id, SEL))objc_msgSend)(ctl, @selector(sharedInstance));
            SEL sel = NSSelectorFromString(@"applicationWithBundleIdentifier:");
            if ([shared respondsToSelector:sel]) {
                id app = ((id (*)(id, SEL, NSString *))objc_msgSend)(shared, sel, bundleID);
                name = [app valueForKey:@"displayName"];
            }
        }
    } @catch (NSException *e) {}
    if (name.length == 0) {
        @try {
            Class proxyCls = objc_getClass("LSApplicationProxy");
            SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
            if ([proxyCls respondsToSelector:sel]) {
                id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(proxyCls, sel, bundleID);
                name = [proxy valueForKey:@"localizedName"];
            }
        } @catch (NSException *e) {}
    }
    return name.length ? name : nil;
}


#pragma mark - 原生灵动岛

static BOOL JBDViewLooksLikeIsland(UIView *v, NSInteger depth) {
    if (!v || depth > 12) return NO;
    NSString *cn = NSStringFromClass([v class]);
    if ([cn containsString:@"Aperture"] || [cn containsString:@"DynamicIsland"] ||
        [cn containsString:@"SystemAperture"] || [cn containsString:@"IslandSensor"]) {
        return YES;
    }
    for (UIView *sub in v.subviews) {
        if (JBDViewLooksLikeIsland(sub, depth + 1)) return YES;
    }
    return NO;
}

#pragma mark - 控制器

@implementation JBDIslandController {
    JBDWindow *_win;
    JBDIslandView *_island;
    NSTimer *_tick;
    BOOL _started;
    BOOL _visible;

    NSString *_msgAppName;
    NSString *_msgTitle;
    NSString *_msgBody;
    UIImage *_msgIcon;
    CFAbsoluteTime _msgUntil;

    CGFloat _curWidth;
    CGFloat _curHeight;
    NSString *_curColor;
    UIView *_nativeIslandView;
    UIWindow *_nativeIslandWindow;
    NSMutableArray *_hiddenAperture;
    NSString *_msgBundleID;
    NSMutableArray *_hiddenBanners;
    CGRect _islandFrame;
}

+ (instancetype)shared {
    static JBDIslandController *obj = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[JBDIslandController alloc] init]; });
    return obj;
}

- (void)start {
    @try {
        if (_started) return;
        _started = YES;
        [[JBDMediaRemote shared] start];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self ensureWindow];
            [self tick];
            self->_tick = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(tick) userInfo:nil repeats:YES];
            [self->_tick setTolerance:0.2];
        });
    } @catch (NSException *e) {
        NSLog(@"[JiBoDao] start exception: %@", e.reason);
    }
}

#pragma mark 窗口

- (UIWindowScene *)activeScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (!fallback) fallback = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
    }
    return fallback;
}

- (void)ensureWindow {
    UIWindowScene *scene = [self activeScene];
    if (!scene) return;
    if (_win && _win.windowScene == scene) return;

    if (_win) {
        [_island stopAnimating];
        _win.hidden = YES;
        _win = nil;
        _island = nil;
        _visible = NO;
    }

    _win = [[JBDWindow alloc] initWithWindowScene:scene];
    _win.frame = scene.coordinateSpace.bounds;
    _win.windowLevel = UIWindowLevelStatusBar + 2;
    _win.backgroundColor = [UIColor clearColor];
    _win.userInteractionEnabled = YES;
    _win.hidden = NO;

    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    root.view.userInteractionEnabled = YES;
    _win.rootViewController = root;

    _island = [[JBDIslandView alloc] initWithFrame:CGRectZero];
    _island.hidden = YES;
    [root.view addSubview:_island];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleIslandTap)];
    [_island addGestureRecognizer:tap];
    _island.userInteractionEnabled = YES;
}

#pragma mark 状态机

- (void)tick {
    @try {
        [self ensureWindow];
        if (!_win || !_island) return;

        BOOL enabled = [JBDPrefs boolForKey:kJBDEnabled default:YES];
        BOOL musicOn = [JBDPrefs boolForKey:kJBDMusicOn default:YES];
        BOOL msgOn = [JBDPrefs boolForKey:kJBDMsgOn default:YES];

        NSInteger offsetX = [JBDPrefs intForKey:@"JBDOffsetX" default:0];
        NSInteger offsetY = [JBDPrefs intForKey:@"JBDOffsetY" default:0];
        NSInteger width = [JBDPrefs intForKey:kJBDWidth default:330];
        NSInteger height = [JBDPrefs intForKey:kJBDHeight default:64];
        NSString *colorHex = [JBDPrefs stringForKey:kJBDTextColor default:@"#FFFFFF"];

        CGRect screen = _win.bounds;
        CGFloat maxW = screen.size.width - 24.0;
        width = MAX(200, MIN(width, (NSInteger)maxW));
        height = MAX(40, MIN(height, 120));

        BOOL landscape = screen.size.width > screen.size.height;
        if (!enabled || landscape) {
            [self hideIsland:NO];
            return;
        }

        CGFloat safeTop = _win.safeAreaInsets.top;
        if (safeTop < 20.0) safeTop = 59.0;   // SpringBoard 窗口偶发拿不到安全区，按灵动岛机型兜底
        CGFloat top = (safeTop >= 55.0) ? (safeTop + 6.0) : (safeTop + 5.0);
        CGFloat originX = (screen.size.width - width) / 2.0 + offsetX;
        CGFloat originY = top + offsetY;
        originX = MAX(6.0, MIN(originX, screen.size.width - width - 6.0));
        originY = MAX(0.0, MIN(originY, screen.size.height - height - 6.0));
        CGRect frame = CGRectMake(originX, originY, width, height);

        _islandFrame = frame;
        if (!CGRectEqualToRect(_island.frame, frame)) {
            _island.transform = CGAffineTransformIdentity;
            _island.frame = frame;
            [self->_island setNeedsLayout];
            [self->_island layoutIfNeeded];
        }
        if (![colorHex isEqualToString:_curColor ?: @""]) {
            _curColor = colorHex;
            _island.textColor = [JBDPrefs colorFromHex:colorHex];
        }

        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        JBDMediaRemote *media = [JBDMediaRemote shared];

        JBDIslandMode want = JBDIslandModeNone;
        if (msgOn && now < _msgUntil && (_msgTitle.length || _msgBody.length)) {
            want = JBDIslandModeMessage;
        } else if (musicOn && media.playing && (media.title.length || media.artist.length)) {
            want = JBDIslandModeMusic;
        }

        if ((NSInteger)want != JBDLastLoggedMode) {
            JBDLastLoggedMode = (NSInteger)want;
            JBDLog(@"mode=%ld musicPlaying=%d title=%@ artist=%@ msg=%@", (long)want, media.playing, media.title, media.artist, _msgBody);
        }

        if (want == JBDIslandModeNone) {
            _win.tapEnabled = NO;
            [self hideIsland:YES];
            return;
        }

        if (want == JBDIslandModeMusic) {
            // 有的播放器把“歌名 — 歌手”放 artist、把歌词行放 title：
            // 按内容判断，含“ — ”的那行当歌名（上），另一行当歌词（下、扫光）
            NSString *a = media.title ?: @"";
            NSString *b = media.artist ?: @"";
            BOOL aDash = [a containsString:@" — "] || [a containsString:@" - "];
            BOOL bDash = [b containsString:@" — "] || [b containsString:@" - "];
            NSString *song = media.title;
            NSString *lyric = media.artist;
            if (bDash && !aDash) {
                song = media.artist;
                lyric = media.title;
            }
            [_island applyMusicTitle:song
                             subtitle:lyric
                              artwork:media.artwork
                              playing:media.playing];
        } else {
            [_island applyMessageApp:_msgAppName title:_msgTitle body:_msgBody icon:_msgIcon];
        }
        [self showIsland];
    } @catch (NSException *e) {}
}


#pragma mark 横幅抑制（不拦声音）


static UIView *JBDFindBannerView(UIView *v, NSInteger depth) {
    if (!v || depth > 14) return nil;
    NSString *cn = NSStringFromClass([v class]);
    if ([cn containsString:@"Banner"] && ![cn containsString:@"BannerDestination"]) return v;
    for (UIView *sub in v.subviews) {
        UIView *hit = JBDFindBannerView(sub, depth + 1);
        if (hit) return hit;
    }
    return nil;
}

- (void)hideBannerWindows {
    if (![JBDPrefs boolForKey:kJBDBlockBanner default:YES]) return;
    for (UIWindow *win in [UIApplication sharedApplication].windows) {
        if (win == _win) continue;
        NSString *wn = NSStringFromClass([win class]);
        NSString *rn = win.rootViewController ? NSStringFromClass([win.rootViewController class]) : @"";
        if ([wn containsString:@"Banner"] || [rn containsString:@"Banner"] ||
            [wn containsString:@"Notification"] || [rn containsString:@"Notification"]) {
            if (win.alpha > 0.01) {
                win.alpha = 0.0;
                if (!_hiddenBanners) _hiddenBanners = [NSMutableArray array];
                [_hiddenBanners addObject:win];
            }
            JBDLog(@"hid banner window %@", wn);
            return;
        }
    }
    for (UIWindow *win in [UIApplication sharedApplication].windows) {
        if (win == _win) continue;
        UIView *bv = win.rootViewController ? JBDFindBannerView(win.rootViewController.view, 0) : nil;
        if (!bv) {
            for (UIView *v in win.subviews) {
                bv = JBDFindBannerView(v, 0);
                if (bv) break;
            }
        }
        if (bv) {
            JBDLog(@"hid banner view %@ in %@", NSStringFromClass([bv class]), NSStringFromClass([win class]));
            bv.hidden = YES;
            if (!_hiddenBanners) _hiddenBanners = [NSMutableArray array];
            [_hiddenBanners addObject:bv];
            return;
        }
    }
    JBDLog(@"no banner view found to hide");
}

- (void)restoreBannerWindows {
    for (id obj in _hiddenBanners) {
        if ([obj isKindOfClass:[UIWindow class]]) ((UIWindow *)obj).alpha = 1.0;
        else if ([obj isKindOfClass:[UIView class]]) ((UIView *)obj).hidden = NO;
    }
    [_hiddenBanners removeAllObjects];
}

#pragma mark 点击打开

- (void)handleIslandTap {
    JBDLog(@"island tapped mode=%ld bid=%@", (long)_island.mode, _msgBundleID);
    if (_island.mode != JBDIslandModeMessage) return;
    NSString *bid = _msgBundleID;
    if (bid.length == 0) return;
    [self openAppWithBundleID:bid];
    _msgUntil = 0;
    [self hideIsland:YES];
}

- (void)openAppWithBundleID:(NSString *)bid {
    BOOL ok = NO;
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        SEL launch = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
        if ([app respondsToSelector:launch]) {
            ((void (*)(id, SEL, NSString *, BOOL))objc_msgSend)(app, launch, bid, NO);
            ok = YES;
        }
    } @catch (NSException *e) {}
    if (!ok) {
        @try {
            Class ws = objc_getClass("LSApplicationWorkspace");
            id shared = ((id (*)(id, SEL))objc_msgSend)(ws, @selector(defaultWorkspace));
            SEL sel = NSSelectorFromString(@"openApplicationWithBundleIdentifier:");
            if ([shared respondsToSelector:sel]) {
                ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(shared, sel, bid);
                ok = YES;
            }
        } @catch (NSException *e) {}
    }
    JBDLog(@"tap open app %@ ok=%d", bid, ok);
}

#pragma mark 原生岛隐藏

- (void)hideNativeIsland {
    if (_nativeIslandWindow) return;
    if (!_nativeIslandWindow) _nativeIslandWindow = nil;
    for (UIWindow *win in [UIApplication sharedApplication].windows) {
        if (win == _win) continue;
        NSString *wn = NSStringFromClass([win class]);
        if (![wn containsString:@"Aperture"]) continue;
        if (!_hiddenAperture) _hiddenAperture = [NSMutableArray array];
        [_hiddenAperture addObject:win];
        win.alpha = 0.0;
        JBDLog(@"hid aperture window %@", wn);
    }
}

- (BOOL)windowHasIslandView:(UIWindow *)win {
    UIViewController *rvc = win.rootViewController;
    if (rvc) {
        if (JBDViewLooksLikeIsland(rvc.view, 0)) return YES;
        NSString *cn = NSStringFromClass([rvc class]);
        if ([cn containsString:@"Aperture"] || [cn containsString:@"Island"]) return YES;
    }
    for (UIView *v in win.subviews) {
        if (JBDViewLooksLikeIsland(v, 0)) return YES;
    }
    return NO;
}

- (void)restoreNativeIsland {
    for (UIWindow *w in _hiddenAperture) w.alpha = 1.0;
    [_hiddenAperture removeAllObjects];
    if (_nativeIslandView) {
        _nativeIslandView.hidden = NO;
        _nativeIslandView = nil;
    }
}

static CGRect JBDCompactFrame(CGRect target) {
    CGFloat w = MIN(126.0, target.size.width);
    CGFloat h = MIN(37.0, target.size.height);
    return CGRectMake(CGRectGetMidX(target) - w / 2.0,
                      CGRectGetMidY(target) - h / 2.0,
                      w, h);
}

- (void)showIsland {
    [self restoreNativeIsland];
    if (_visible) return;
    _visible = YES;
    _island.hidden = NO;
    _island.alpha = 1.0;
    [_island resumeAnimations];

    CGRect target = _islandFrame;
    if (CGRectIsEmpty(target)) target = _island.frame;
    _island.transform = CGAffineTransformIdentity;
    _island.frame = JBDCompactFrame(target);

    // 原装岛手感：从胶囊尺寸“展开”成岛，带一次轻微回弹
    [UIView animateWithDuration:0.52 delay:0
         usingSpringWithDamping:0.70 initialSpringVelocity:0.55
                          options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
                             self->_island.frame = target;
                         } completion:nil];
}

- (void)hideIsland:(BOOL)animated {
    if (!_island) return;
    if (!_visible) {
        _island.hidden = YES;
        return;
    }
    _visible = NO;
    [_island stopAnimating];
    if (!animated) {
        _island.hidden = YES;
        _island.alpha = 1.0;
        _island.transform = CGAffineTransformIdentity;
        return;
    }
    CGRect target = _islandFrame;
    if (CGRectIsEmpty(target)) target = _island.frame;
    [UIView animateWithDuration:0.30 delay:0
         usingSpringWithDamping:0.85 initialSpringVelocity:0.3
                          options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
                             self->_island.frame = JBDCompactFrame(target);
                             self->_island.alpha = 0.0;
                         } completion:^(BOOL finished) {
        if (self->_visible) return;   // 收起过程中又被呼出，别把它藏掉
        self->_island.hidden = YES;
        self->_island.alpha = 1.0;
        self->_island.transform = CGAffineTransformIdentity;
    }];
}

- (void)mediaDidChange {
    dispatch_async(dispatch_get_main_queue(), ^{ [self tick]; });
}

#pragma mark 通知

- (void)handleNotificationRequest:(id)request {
    if (![JBDPrefs boolForKey:kJBDMsgOn default:YES]) return;
    if (!request) return;

    @try {
        NSString *bundleID = nil;
        if ([request respondsToSelector:NSSelectorFromString(@"sectionIdentifier")]) {
            id bid = ((id (*)(id, SEL))objc_msgSend)(request, NSSelectorFromString(@"sectionIdentifier"));
            if ([bid isKindOfClass:[NSString class]]) bundleID = bid;
        }

        id content = nil;
        if ([request respondsToSelector:NSSelectorFromString(@"content")]) {
            content = ((id (*)(id, SEL))objc_msgSend)(request, NSSelectorFromString(@"content"));
        }

        NSString *title = nil, *subtitle = nil, *message = nil;
        if (content) {
            if ([content respondsToSelector:NSSelectorFromString(@"title")]) {
                title = ((id (*)(id, SEL))objc_msgSend)(content, NSSelectorFromString(@"title"));
            }
            if ([content respondsToSelector:NSSelectorFromString(@"subtitle")]) {
                subtitle = ((id (*)(id, SEL))objc_msgSend)(content, NSSelectorFromString(@"subtitle"));
            }
            if ([content respondsToSelector:NSSelectorFromString(@"message")]) {
                message = ((id (*)(id, SEL))objc_msgSend)(content, NSSelectorFromString(@"message"));
            }
        }

        if (![title isKindOfClass:[NSString class]]) title = nil;
        if (![subtitle isKindOfClass:[NSString class]]) subtitle = nil;
        if (![message isKindOfClass:[NSString class]]) message = nil;

        JBDLog(@"banner bundle=%@ title=%@ message=%@", bundleID, title, message);
        if (bundleID.length == 0) {
            @try {
                for (NSString *k in @[@"bundleIdentifier", @"bulletinSectionIdentifier"]) {
                    id v = [request valueForKey:k];
                    if ([v isKindOfClass:[NSString class]] && [v length]) { bundleID = v; break; }
                }
            } @catch (NSException *e) {}
        }
        JBDLog(@"msg bundle=%@", bundleID);
        if (bundleID.length == 0 || [bundleID hasPrefix:@"com.apple.springboard"]) return;
        if (title.length == 0 && message.length == 0 && subtitle.length == 0) return;

        NSString *appName = JBDAppNameForBundle(bundleID);
        UIImage *icon = JBDIconForBundle(bundleID) ?: JBDFallbackIcon(appName ?: title ?: @"消息");

        _msgAppName = appName;
        _msgBundleID = bundleID;
        _msgTitle = title.length ? title : (appName.length ? appName : @"新消息");
        _msgBody = message.length ? message : (subtitle.length ? subtitle : @"");
        _msgIcon = icon;
        _msgUntil = CFAbsoluteTimeGetCurrent() + 6.0;

        dispatch_async(dispatch_get_main_queue(), ^{
            [self tick];
            if (self->_visible) {   // 已在显示时直接刷新内容
                [self->_island applyMessageApp:self->_msgAppName title:self->_msgTitle body:self->_msgBody icon:self->_msgIcon];
            }
        });
    } @catch (NSException *e) {}
}

@end

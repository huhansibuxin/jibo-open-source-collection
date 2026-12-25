#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <dlfcn.h>
#import <os/lock.h>
#import <math.h>
#import <stdint.h>
#import <string.h>
#import <time.h>







static const unsigned char gsDisplayModeCipher[11] = {
    26, 224, 231, 239, 198, 212, 185, 134, 185, 133, 137,
};
static const unsigned char gsEffectiveDisplayModeCipher[20] = {
    30, 32, 119, 185, 196, 6, 84, 126, 182, 218, 0, 71,
    143, 166, 244, 25, 102, 153, 165, 233,
};
static const unsigned char gsScrollToAppLayoutCipher[49] = {
    136, 221, 230, 46, 92, 102, 141, 236, 224, 39, 77, 100,
    167, 163, 224, 31, 50, 106, 207, 173, 205, 19, 60, 73,
    139, 179, 201, 190, 58, 94, 96, 135, 217, 227, 0, 82,
    103, 208, 162, 247, 2, 54, 113, 145, 191, 203, 22, 62,
    29,
};
static NSString *gsDecodedString(const unsigned char *cipher, NSInteger length,
                                 NSInteger step, NSInteger seed) {
    char buffer[64];
    for (NSInteger i = 0; i < length; i++) {
        buffer[i] = (char)((i * step + seed) ^ cipher[i]);
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}


void gsSplitSwitchCompletion(NSString *from, NSString *to, BOOL swap, BOOL closeFrom, BOOL keepHidden) {
    if (swap) {
        gsSwitchSplitTo(from, to, YES, nil);
        return;
    }
    id pair = gsCreateSplitPair(from, to);
    if (pair) {
        gsShowToast(pair, 0, 2);
        _G573996df *item = gsItemsByBundle[from];
        if (closeFrom) {
            gsCloseItemForBundle(from);
        } else if (!keepHidden) {
            item.window.hidden = NO;
            item.window.alpha = 1.0;
        }
    }
}

void gsSwitchSplitTo(NSString *from, NSString *to, BOOL flag, void (^done)(void)) {
    _G573996df *fromItem = gsItemsByBundle[from];
    if (!fromItem.window || [from isEqualToString:to]) {
        if (done) {
            done();
        }
        return;
    }
    if (gsSplitTopBundleId) {
        gsTeardownSplitKeeping([NSSet setWithObjects:from, nil]);
    }
    CGSize screen = gsFixedSize();
    gsSplitLaunchActive = YES;
    if (!gsSplitLaunching) {
        gsSplitLaunching = [NSMutableSet set];
    }
    _G573996df *toItem = gsItemsByBundle[to];
    if (!toItem.window) {
        [gsSplitLaunching addObject:to];
    }
    gsOpenFloatWindow(CGPointMake(screen.width * 0.5, screen.height * 0.5), to, ^(id error) {
        [gsSplitLaunching removeObject:to];
        gsSplitLaunchActive = NO;
        if (!error) {
            _G573996df *item = gsItemsByBundle[to];
            item.window.hidden = YES;
            BOOL islandShown = gsSplitCardSwitching;
            if (islandShown) {
                gsSplitStarting = YES;
            }
            id pair = flag ? gsCreateSplitPair(from, to) : gsCreateSplitPair(to, from);
            if (islandShown) {
                gsSplitStarting = NO;
            }
            if (pair) {
                gsShowToast(pair, 0, 2);
            }
            if (done) {
                done();
            }
        } else {
            gsShowToast(error, 0, 2);
            if (done) {
                done();
            }
        }
    });
}

id gsCreateSplitPair(NSString *top, NSString *bottom) {
    if (gsSplitTopBundleId) {
        gsSaveAndTeardownSplit();
    }
    gsSplitRatioCurrent = 0.5;
    return gsStartSplit(top, bottom);
}

void gsLaunchCompletion(void (^block)(void), id error) {
    if (!error) {
        block();
        return;
    }
    gsShowToast(error, 0, 2);
}

UIColor *gsWashColorForBundle(BOOL dark, NSString *bundleId) {
    UIColor *color = gsLightenedColor(gsDominantColor(gsAppIcon(bundleId)));
    CGFloat red, green, blue;
    if (dark && [color getRed:&red green:&green blue:&blue alpha:NULL]) {
        color = [UIColor colorWithRed:red * 0.45 green:green * 0.45 blue:blue * 0.45 alpha:1.0];
    }
    return color;
}

void gsFadeViewsOut(UIView *first, UIView *second) {
    first.alpha = 0;
    second.alpha = 0;
}

void gsLayoutSplitCardAnimation(UIView *card, UIImageView *icon, UIView *other,
                                CGRect cardFrame, CGRect otherFrame) {
    card.transform = CGAffineTransformIdentity;
    card.frame = cardFrame;
    card.layer.maskedCorners = 12;
    icon.bounds = CGRectMake(0, 0, 56, 56);
    icon.layer.cornerRadius = 12.5;
    icon.center = CGPointMake(cardFrame.size.width * 0.5, cardFrame.size.height * 0.5 + 20.0);
    other.frame = otherFrame;
}

NSString *gsDisplayModeName(void) {
    return gsDecodedString(gsDisplayModeCipher, 11, 11, 0x7e);
}

NSString *gsEffectiveDisplayModeName(void) {
    return gsDecodedString(gsEffectiveDisplayModeCipher, 20, -0x35, 0x7b);
}

void gsSplitCardTimerTick(NSTimer *timer, NSString *top, NSString *bottom, UIWindow *window,
                          UIView *card, UIView *other, UIView *gradient, UIView *label,
                          UIView *button, CAGradientLayer *wash, CALayer *oldWash,
                          UIImageView *icon, double start) {
    double elapsed = CACurrentMediaTime() - start;
    BOOL ready = elapsed > 0.3;
    for (NSString *bundleId in @[top, bottom]) {
        _G573996df *item = gsItemsByBundle[bundleId];
        id sceneView = item.sceneView;
        SEL displayMode = NSSelectorFromString(gsDisplayModeName());
        NSInteger mode = -1;
        if ([sceneView respondsToSelector:displayMode]) {
            mode = ((NSInteger (*)(id, SEL))objc_msgSend)(sceneView, displayMode);
        }
        SEL effectiveMode = NSSelectorFromString(gsEffectiveDisplayModeName());
        NSInteger effective = mode;
        if ([sceneView respondsToSelector:effectiveMode]) {
            effective = ((NSInteger (*)(id, SEL))objc_msgSend)(sceneView, effectiveMode);
        }
        if (item.splitRole == 0) {
            ready = NO;
        } else {
            BOOL hidden = item.window.hidden;
            if (effective != mode) {
                hidden = YES;
            }
            if (hidden) {
                ready = NO;
            }
        }
    }
    if (ready || elapsed >= 3.0) {
        [timer invalidate];
        [UIView animateWithDuration:0.2 animations:^{
            other.alpha = 0;
            label.alpha = 0;
            button.alpha = 0;
        } completion:^(BOOL finished) {
            gsSplitCardSwitching = NO;
            [gradient removeFromSuperview];
            [other removeFromSuperview];
            window.hidden = YES;
            card.alpha = 1.0;
            button.alpha = 1.0;
            label.alpha = 1.0;
            wash.opacity = 1.0f;
            oldWash.opacity = 1.0f;
            card.backgroundColor = [UIColor clearColor];
            icon.bounds = CGRectMake(0, 0, 40, 40);
            icon.layer.cornerRadius = 9;
            window.windowLevel = UIWindowLevelStatusBar - 2.0;
            if (gsSplitCardBundleId) {
                _G573996df *item = gsItemsByBundle[gsSplitCardBundleId];
                if (item.splitRole == 0) {
                    UIImage *image = item.iconImage;
                    if (!image) {
                        image = gsAppIcon(gsSplitCardBundleId);
                    }
                    gsShowSplitCardWindow(image, NO);
                }
            }
        }];
    }
}

void gsHideIslandCard(void) {
    if (gsSplitCardShown != YES) {
        return;
    }
    gsSplitCardShown = NO;
    UIWindow *window = gsSplitCardWindow;
    UIView *card = [window viewWithTag:1];
    GSWindowLayout layout = gsWindowGeom(window);
    gsLayoutIslandCard();
    CGRect bounds = card.bounds;
    CGFloat offsetX = layout.size.width > layout.size.height ? -bounds.size.width : 0;
    CGFloat offsetY = layout.size.width > layout.size.height ? 0 : -bounds.size.height;
    CGPoint center = card.center;
    CGAffineTransform transform = layout.snapped;
    CGPoint point = CGPointMake(transform.tx + transform.a * offsetX + transform.c * offsetY,
                                transform.ty + transform.b * offsetX + transform.d * offsetY);
    [UIView animateWithDuration:0.25 delay:0 options:0x10004 animations:^{
        card.center = CGPointMake(center.x + point.x, center.y + point.y);
    } completion:^(BOOL finished) {
        if (!gsSplitCardShown) {
            window.hidden = YES;
        }
    }];
}

void gsShowItemWindowAnimation(_G573996df *item) {
    item.window.alpha = 1.0;
}

static NSString *gsIslandLayoutSignature;

void gsLayoutIslandCard(void) {
    UIWindow *window = gsSplitCardWindow;
    if (!window || gsSplitCardSwitching) {
        return;
    }
    window.frame = [UIScreen mainScreen].bounds;
    GSWindowLayout layout = gsWindowGeom(window);
    NSInteger islandSide = gsComputeIslandSide(layout.orientation);
    CGFloat length = islandSide == 1 ? 130.0 : 76.0;
    UIView *card = [window viewWithTag:1];
    CGFloat width = layout.size.width;
    CGFloat height = layout.size.height;
    BOOL portrait = width <= height;
    CGFloat cardWidth = portrait ? width : length;
    CGFloat cardHeight = portrait ? length : height;
    CACornerMask corners = portrait ? 12 : 10;
    CGPoint mid = CGPointMake(cardWidth * 0.5, cardHeight * 0.5);
    CGAffineTransform transform = layout.transform;
    CGPoint cardCenter = CGPointMake(
        transform.tx + transform.c * mid.y + transform.a * mid.x,
        transform.ty + transform.d * mid.y + transform.b * mid.x);
    CGFloat inset = (portrait ? cardHeight : cardWidth) - 76.0;
    CGRect content;
    if (portrait) {
        content = CGRectMake(0, inset, cardWidth, cardHeight - inset);
    } else {
        content = CGRectMake(inset, 0, cardWidth - inset, cardHeight);
    }
    UIView *icon = [card viewWithTag:2];
    UIView *label = [card viewWithTag:3];
    UIView *button = [card viewWithTag:4];
    CGPoint iconCenter;
    CGRect labelFrame;
    CGPoint buttonCenter;
    if (portrait) {
        iconCenter = CGPointMake(CGRectGetMidX(content), CGRectGetMidY(content) - 9.0);
        labelFrame = CGRectMake(0, CGRectGetMidY(content) + 14.0, content.size.width, 16);
        buttonCenter = CGPointMake(CGRectGetMaxX(content) - 34.0, CGRectGetMidY(content));
    } else {
        iconCenter = CGPointMake(CGRectGetMidX(content), CGRectGetMidY(content) - 14.0);
        labelFrame = CGRectMake(content.origin.x, CGRectGetMidY(content) + 12.0,
                                content.size.width, 16);
        buttonCenter = CGPointMake(CGRectGetMidX(content), CGRectGetMaxY(content) - 36.0);
    }
    BOOL dark = window.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    CGRect screen = [UIScreen mainScreen].bounds;
    NSString *signature = [NSString stringWithFormat:
        @"%.3f|%.3f|%.3f|%.3f|%ld|%ld|%d", screen.origin.x, screen.origin.y,
        screen.size.width, screen.size.height, (long)layout.orientation,
        (long)islandSide, dark ? 1 : 0];
    if ([gsIslandLayoutSignature isEqualToString:signature] &&
        fabs(card.bounds.size.width - cardWidth) < 0.01 &&
        fabs(card.bounds.size.height - cardHeight) < 0.01 &&
        fabs(card.center.x - cardCenter.x) < 0.01 &&
        fabs(card.center.y - cardCenter.y) < 0.01 &&
        CGAffineTransformEqualToTransform(card.transform, layout.snapped) &&
        card.layer.cornerRadius == 26 && card.layer.maskedCorners == corners &&
        fabs(icon.center.x - iconCenter.x) < 0.01 &&
        fabs(icon.center.y - iconCenter.y) < 0.01 &&
        CGRectEqualToRect(label.frame, labelFrame) &&
        fabs(button.center.x - buttonCenter.x) < 0.01 &&
        fabs(button.center.y - buttonCenter.y) < 0.01) {
        return;
    }
    card.transform = CGAffineTransformIdentity;
    card.bounds = CGRectMake(0, 0, cardWidth, cardHeight);
    card.center = cardCenter;
    card.transform = layout.snapped;
    card.layer.cornerRadius = 26;
    card.layer.maskedCorners = corners;
    icon.center = iconCenter;
    label.frame = labelFrame;
    button.center = buttonCenter;
    gsUpdateWashLayer(card, card.bounds, dark);
    gsIslandLayoutSignature = [signature copy];
}

void gsTeardownSplitKeeping(NSSet *keep) {
    gsSplitKeepBundleIds = keep;
    gsSaveAndTeardownSplit();
    gsSplitKeepBundleIds = nil;
}

void gsSaveAndTeardownSplit(void) {
    if (!gsSplitTopBundleId || !gsSplitBottomBundleId) {
        return;
    }
    _G1027eee4 *pair = [_G1027eee4 new];
    pair.top = gsSplitTopBundleId;
    pair.bottom = gsSplitBottomBundleId;
    pair.ratio = gsSplitRatioCurrent;
    pair.mini = gsSplitMiniRole;
    pair.orient = gsOrientation;
    gsSplitHostActive = NO;
    for (NSInteger role = 1; role < 3; role++) {
        _G573996df *item = gsSplitItem(role);
        BOOL running = [((id (*)(id, SEL))objc_msgSend)(item.app, @selector(processState)) isRunning];
        UIImage *shot;
        if (!item.splitAway && running) {
            shot = gsSnapshotItem(item);
            if (!shot) {
                shot = item.splitShot;
            }
        } else {
            shot = item.splitShot;
            if (!shot) {
                NSString *bundleId = role == 1 ? pair.top : pair.bottom;
                if (gsSplitTopBundleId && gsSplitBottomBundleId) {
                    NSString *base = gsSplitGroupBasePath(gsSplitTopBundleId, gsSplitBottomBundleId);
                    NSString *suffix = [bundleId isEqualToString:gsSplitTopBundleId] ? @"-1.jpg" : @"-2.jpg";
                    NSData *data = [NSData dataWithContentsOfFile:[base stringByAppendingString:suffix]];
                    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                        [base stringByAppendingString:@".plist"]];
                    NSString *scaleKey = [bundleId isEqualToString:gsSplitTopBundleId] ? @"topScale" : @"bottomScale";
                    double scale = [info[scaleKey] doubleValue];
                    if (data) {
                        shot = [UIImage imageWithData:data scale:scale >= 1.0 ? scale : 1.0];
                    }
                }
            }
        }
        NSString *name = [item.app displayName];
        if (!name) {
            name = role == 1 ? pair.top : pair.bottom;
        }
        if (role == 1) {
            pair.topShot = shot;
            pair.topName = name;
        } else {
            pair.bottomShot = shot;
            pair.bottomName = name;
        }
    }
    if (!gsSplitGroups) {
        gsSplitGroups = [NSMutableArray array];
    }
    [gsSplitGroups addObject:pair];
    gsSaveSplitPair(pair);
    gsClearSplitOverlays();
    for (UIView *view in gsSplitWindows()) {
        view.hidden = YES;
    }
    gsClearSplitState();
    for (NSString *bundleId in @[pair.top, pair.bottom]) {
        _G573996df *item = gsItemsByBundle[bundleId];
        if (!item) {
            continue;
        }
        BOOL away = item.splitAway;
        item.splitRole = 0;
        item.splitAway = NO;
        if (!away) {
            BOOL keep = [gsSplitKeepBundleIds containsObject:bundleId];
            item.window.hidden = YES;
            if (!keep) {
                if (![((id (*)(id, SEL))objc_msgSend)(item.app, @selector(processState)) isRunning]) {
                    gsCloseItem(item, NO);
                } else {
                    gsUpdateSceneSettings(item);
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600000000),
                                   dispatch_get_main_queue(), ^{
                        BOOL stillSplit = YES;
                        if (gsCurrentSplitPair) {
                            if ([gsCurrentSplitPair.top isEqualToString:bundleId]) {
                                stillSplit = NO;
                            } else if ([gsCurrentSplitPair.bottom isEqualToString:bundleId]) {
                                stillSplit = NO;
                            }
                        }
                        if (gsItemsByBundle[bundleId] != item || item.splitRole != 0) {
                            return;
                        }
                        if (item.window.hidden && stillSplit) {
                            gsCloseItem(item, YES);
                        }
                    });
                }
            }
        } else {
            item.window.hidden = YES;
            gsCloseItem(item, NO);
        }
    }
    gsClearVisibleItemContainers();
}

void gsIslandCloseCompletion(void) {
    gsClearSplitCard(YES);
}

void gsSetViewCenterAnimation(UIView *view, CGPoint center) {
    view.center = center;
}

BOOL gsIsSwitcherVisible(void) {
    Class cls = NSClassFromString(gsSBMainSwitcherCoordinatorName());
    id switcher = ((id (*)(Class, SEL))objc_msgSend)(cls, @selector(sharedInstance));
    SEL selector = @selector(isAnySwitcherVisible);
    if (![switcher respondsToSelector:selector]) {
        return NO;
    }
    return ((BOOL (*)(id, SEL))objc_msgSend)(switcher, selector);
}

NSString *gsGroupKeyForContainer(id container) {
    return gsSplitPairKeyForClipId(gsWebClipIdFromLayout(gsValueForKeySafe(container, @"appLayout")));
}


void gsUpdateCardMenu(id container) {
    _G4ebd6f28 *menu = objc_getAssociatedObject(container, &gsCardMenuKey);
    NSString *groupKey = gsSyncSplitHost(container) ? gsGroupKeyForContainer(container) : nil;
    UIView *pageView = gsValueForKeySafe(container, @"_pageView");
    NSString *mode = groupKey ? nil : gsSingleAppBundleId(container);
    if (menu && (groupKey != nil) != menu.group) {
        [menu removeFromSuperview];
        objc_setAssociatedObject(container, &gsCardMenuKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        menu = nil;
    }
    menu.groupKey = groupKey;
    if (gsPrefEnabled && gsPrefCardMenu) {
        if ((groupKey || mode) &&
            [pageView isKindOfClass:[UIView class]] && pageView.window) {
            CGRect rect = [pageView convertRect:pageView.bounds toView:nil];
            CGRect screen = [UIScreen mainScreen].bounds;
            CGFloat rectSide = MAX(rect.size.width, rect.size.height);
            CGFloat screenSide = MAX(screen.size.width, screen.size.height);
            if (rectSide < screenSide * 0.95) {
                BOOL wasHidden;
                if (!menu) {
                    menu = gsCreateCardMenu(container, groupKey != nil);
                    menu.groupKey = groupKey;
                    wasHidden = YES;
                    objc_setAssociatedObject(container, &gsCardMenuKey, menu,
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                } else {
                    wasHidden = menu.hidden;
                }
                if (menu.superview == pageView) {
                    if (pageView.subviews.lastObject != menu) {
                        [pageView bringSubviewToFront:menu];
                    }
                } else {
                    [pageView addSubview:menu];
                }
                menu.layer.zPosition = 1000.0;
                menu.hidden = NO;
                if (gsSwitcherTransitioning()) {
                    gsFadeDotsOut(menu.dots, ^BOOL {
                        return gsSwitcherTransitioning();
                    });
                }
                if (menu.superview == pageView) {
                    id< UICoordinateSpace> fixed = [UIScreen mainScreen].fixedCoordinateSpace;
                    CGPoint origin = [pageView convertPoint:CGPointZero toCoordinateSpace:fixed];
                    CGPoint xPoint = [pageView convertPoint:CGPointMake(100, 0)
                                         toCoordinateSpace:fixed];
                    CGPoint yPoint = [pageView convertPoint:CGPointMake(0, 100)
                                         toCoordinateSpace:fixed];
                    CGFloat dx = (xPoint.x - origin.x) / 100.0;
                    CGFloat dy = (xPoint.y - origin.y) / 100.0;
                    CGFloat scale = hypot(dx, dy);
                    if (scale >= 0.01) {
                        CGFloat ex = (yPoint.x - origin.x) / 100.0;
                        CGFloat ey = (yPoint.y - origin.y) / 100.0;
                        CGFloat angle = round(atan2(dy, dx) / 1.5707963267948966) *
                                        1.5707963267948966;
                        CGFloat sine = sin(angle);
                        CGFloat determinant = dx * ey - dy * ex;
                        CGFloat inverseX = determinant ? ex / determinant : 0;
                        CGFloat inverseY = determinant ? -dx / determinant : -1.0;
                        CGFloat norm = hypot(inverseX, inverseY);
                        CGFloat directionX = norm > 0 ? round(inverseX / norm) : 0;
                        CGFloat directionY = norm > 0 ? round(inverseY / norm) : -1.0;
                        CGRect bounds = pageView.bounds;
                        CGFloat along = fabs(sine) > 0.5 ? bounds.size.width : bounds.size.height;
                        CGFloat across = fabs(sine) > 0.5 ? bounds.size.height : bounds.size.width;
                        UIView *menuContainer = menu.container;
                        if (menuContainer) {
                            CGAffineTransform transform = menuContainer.transform;
                            CGFloat containerScale = hypot(transform.a, transform.b);
                            if (containerScale > 0.05 && gsCardDeckScale > 0) {
                                scale *= gsCardDeckScale / containerScale;
                            }
                        }
                        if (scale < 0.3) {
                            gsCardMenuUpdateCount++;
                        }
                        if (!menu.row || fabs(scale - menu.shownScale) >= 0.03) {
                            menu.shownScale = scale;
                            CGFloat shown = MAX(scale, 0.2);
                            menu.hot = round((1.0 / shown) * 56.0);
                            CGFloat fraction = (scale - 0.25) / 0.75;
                            fraction = MIN(MAX(fraction, 0.0), 1.0);
                            menu.dots.image = gsDotsImage(
                                round((1.0 / shown) * (fraction * 13.0 + 11.0)));
                            [menu.dots sizeToFit];
                            if (menu.row && menu.row.hidden) {
                                menu.rowStale = YES;
                            } else {
                                gsRebuildCardMenuRow(menu);
                            }
                        }
                        CGFloat shown = MAX(menu.shownScale, 0.2);
                        CGFloat hot = MIN(menu.hot, along);
                        CGPoint center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
                        CGAffineTransform rotation = CGAffineTransformMakeRotation(-angle);
                        CGPoint menuCenter = CGPointMake(
                            center.x + directionX * (along - hot) * 0.5,
                            center.y + directionY * (along - hot) * 0.5);
                        CGFloat inverseShown = 1.0 / shown;
                        [UIView performWithoutAnimation:^{
                            if (!CGAffineTransformEqualToTransform(menu.transform, rotation)) {
                                menu.transform = rotation;
                            }
                            if (!CGSizeEqualToSize(menu.bounds.size, CGSizeMake(across, hot))) {
                                menu.bounds = CGRectMake(0, 0, across, hot);
                                menu.dotsButton.frame = CGRectMake(0, 0, across, hot);
                            }
                            if (hypot(menu.center.x - menuCenter.x,
                                      menu.center.y - menuCenter.y) > 0.01) {
                                menu.center = menuCenter;
                            }
                            CGFloat dotsY = round(inverseShown * 16.0);
                            if (menu.dots.center.x != across * 0.5 || across != dotsY) {
                                menu.dots.center = CGPointMake(across * 0.5, dotsY);
                            }
                            CGFloat rowY = round(inverseShown * 24.0);
                            if (menu.row.center.x != across * 0.5 || dotsY != rowY) {
                                menu.row.center = CGPointMake(across * 0.5, rowY);
                            }
                        }];
                    }
                }
                if (!gsPendingCardMenus) {
                    gsUpdateCardMenuAlphas();
                    if (wasHidden) {
                        gsFadeInCardMenu(menu);
                    }
                } else if (wasHidden) {
                    [gsPendingCardMenus addObject:menu];
                }
                return;
            }
        }
    }
    menu.hidden = YES;
}

_G4ebd6f28 *gsCreateCardMenu(id container, BOOL group) {
    _G4ebd6f28 *menu = [_G4ebd6f28 new];
    menu.container = container;
    menu.group = group;
    __weak _G4ebd6f28 *weakMenu = menu;
    _G61912705 *toggle = [_G61912705 new];
    toggle.block = ^{
        _G4ebd6f28 *strongMenu = weakMenu;
        if (gsCardMenuThrottle(strongMenu)) {
            gsSetCardMenuRowVisible(strongMenu, strongMenu.row.hidden);
        }
    };
    UIButton *dotsButton = [UIButton buttonWithType:UIButtonTypeCustom];
    dotsButton.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    dotsButton.accessibilityLabel = @"更多";
    [dotsButton addTarget:toggle action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
    UIImageView *dots = [[UIImageView alloc] initWithImage:gsDotsImage(24)];
    dots.tintColor = [UIColor systemGrayColor];
    dots.userInteractionEnabled = NO;
    [dotsButton addSubview:dots];
    [menu addSubview:dotsButton];
    menu.dotsButton = dotsButton;
    menu.dots = dots;
    _G61912705 * (^makeTarget)(BOOL) = ^_G61912705 *(BOOL mode) {
        _G61912705 *target = [_G61912705 new];
        target.block = ^{
            _G4ebd6f28 *strongMenu = weakMenu;
            if (gsCardMenuThrottle(strongMenu) && strongMenu.container) {
                NSString *containerMode = gsSingleAppBundleId(strongMenu.container);
                if (containerMode) {
                    gsDismissApp(strongMenu.container, containerMode, mode, NO);
                }
            }
        };
        return target;
    };
    id first = makeTarget(NO);
    id second = makeTarget(YES);
    _G61912705 *secondToggle = [_G61912705 new];
    secondToggle.block = ^{
        _G4ebd6f28 *strongMenu = weakMenu;
        if (gsCardMenuThrottle(strongMenu) && strongMenu.container) {
            NSString *containerMode = gsSingleAppBundleId(strongMenu.container);
            if (containerMode) {
                gsDismissApp(strongMenu.container, containerMode, NO, YES);
            }
        }
    };
    menu.toggle = toggle;
    if (!group) {
        menu.targets = @[toggle, first, secondToggle, second];
        menu.buttonActions = @[second, first, secondToggle];
    } else {
        _G61912705 * (^makeGroupTarget)(NSInteger) = ^_G61912705 *(NSInteger action) {
            _G61912705 *target = [_G61912705 new];
            target.block = ^{
                _G4ebd6f28 *strongMenu = weakMenu;
                if (!gsCardMenuThrottle(strongMenu) || !strongMenu.container) {
                    return;
                }
                NSString *groupKey = gsGroupKeyForContainer(strongMenu.container);
                if (!groupKey) {
                    return;
                }
                gsSetCardMenuRowVisible(strongMenu, NO);
                if (action == 1) {
                    NSArray *parts = [groupKey componentsSeparatedByString:@"|"];
                    if (parts.count == 2) {
                        gsSaveSplitToHome(parts[0], parts[1]);
                    }
                } else if (action == 0) {
                    NSArray *parts = [groupKey componentsSeparatedByString:@"|"];
                    if (parts.count == 2) {
                        if (gsIsSplitPair(groupKey, gsSplitTopBundleId, gsSplitBottomBundleId)) {
                            gsSwapSplitRoles(!gsSplitGestureArmed);
                            gsClearVisibleItemContainers();
                        } else {
                            _G1027eee4 *pair = gsSavedSplitGroup(groupKey);
                            if (pair) {
                                NSString *swappedKey = gsPairKey(pair.bottom, pair.top);
                                if (!gsSavedSplitGroup(swappedKey) && !gsSplitClipIdForPair(swappedKey)) {
                                    gsDeleteSplitPairFiles(pair.top, pair.bottom);
                                    NSString *top = pair.top;
                                    NSString *bottom = pair.bottom;
                                    pair.top = bottom;
                                    pair.bottom = top;
                                    UIImage *topShot = pair.topShot;
                                    UIImage *bottomShot = pair.bottomShot;
                                    pair.topShot = bottomShot;
                                    pair.bottomShot = topShot;
                                    NSString *topName = pair.topName;
                                    NSString *bottomName = pair.bottomName;
                                    pair.topName = bottomName;
                                    pair.bottomName = topName;
                                    pair.ratio = 1.0 - pair.ratio;
                                    if (pair.mini) {
                                        pair.mini = 3 - pair.mini;
                                    }
                                    gsSaveSplitPair(pair);
                                    gsSyncSplitClipPair(groupKey, swappedKey);
                                    gsClearVisibleItemContainers();
                                } else {
                                    gsShowToast(@"已有同一组（上下顺序相反）", 0, 2);
                                }
                            }
                        }
                    }
                } else {
                    id layout = gsValueForKeySafe(strongMenu.container, @"appLayout");
                    id layoutKey = gsWebClipIdFromLayout(layout);
                    _G1027eee4 *pair = gsSavedSplitGroup(groupKey);
                    if (!pair) {
                        if (!gsIsSplitPair(groupKey, gsSplitTopBundleId, gsSplitBottomBundleId)) {
                            return;
                        }
                        gsCloseSplitPair();
                    } else {
                        [gsSplitGroups removeObject:pair];
                        gsDeleteSplitPairFiles(pair.top, pair.bottom);
                    }
                    if (layout && layoutKey) {
                        gsDeleteAppLayout(layout);
                    }
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1000000000),
                                   dispatch_get_main_queue(), ^{
                        gsRemoveSplitClip(groupKey, NO);
                    });
                }
            };
            return target;
        };
        NSArray *actions = @[makeGroupTarget(2), makeGroupTarget(0), makeGroupTarget(1)];
        menu.targets = [@[toggle] arrayByAddingObjectsFromArray:actions];
        menu.buttonActions = actions;
    }
    return menu;
}

double gsCardMenuOverlapAlpha(CGRect first, CGRect second, double centerX, BOOL flag) {
    CGFloat minX = CGRectGetMinX(first);
    CGFloat width = MAX(CGRectGetWidth(first), 1.0);
    CGFloat otherMinX = CGRectGetMinX(second);
    CGFloat result;
    if (centerX <= otherMinX) {
        CGFloat anchor = minX + width * (flag ? 0.57 : 0.75);
        result = ((anchor - otherMinX) * 0.5) / MAX(anchor - centerX, 1.0);
    } else {
        CGFloat anchor = minX + width * 0.25;
        result = ((centerX - otherMinX) * 0.5) / MAX(centerX - anchor, 1.0) + 0.5;
    }
    return MIN(MAX(result, 0.0), 1.0);
}

void gsUpdateCardMenuAlphas(void) {
    id containers = gsValueForKeySafe(gsSwitcherController, @"visibleItemContainers");
    if (![containers isKindOfClass:[NSDictionary class]]) {
        return;
    }
    id<UICoordinateSpace> space = [UIScreen mainScreen].coordinateSpace;
    CGFloat screenWidth = CGRectGetWidth([UIScreen mainScreen].bounds);
    NSMutableArray *entries = [NSMutableArray array];
    for (id container in [containers allValues]) {
        if ([container isKindOfClass:[UIView class]] && [container window]) {
            CGRect rect = [container convertRect:[container bounds] toCoordinateSpace:space];
            id menu = objc_getAssociatedObject(container, &gsCardMenuKey);
            [entries addObject:@{@"r": [NSValue valueWithCGRect:rect],
                                 @"menu": menu ?: [NSNull null]}];
        }
    }
    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *first, NSDictionary *second) {
        CGFloat firstMidX = CGRectGetMidX([first[@"r"] CGRectValue]);
        CGFloat secondMidX = CGRectGetMidX([second[@"r"] CGRectValue]);
        if (firstMidX < secondMidX) {
            return NSOrderedAscending;
        }
        if (secondMidX < firstMidX) {
            return NSOrderedDescending;
        }
        return NSOrderedSame;
    }];
    for (NSUInteger i = 0; i < entries.count; i++) {
        id menu = entries[i][@"menu"];
        if (![menu isKindOfClass:[_G4ebd6f28 class]] || [menu isHidden]) {
            continue;
        }
        CGRect rect = [entries[i][@"r"] CGRectValue];
        double alpha = 1.0;
        if (i + 1 < entries.count) {
            CGRect next = [entries[i + 1][@"r"] CGRectValue];
            alpha = 1.0 - gsCardMenuOverlapAlpha(rect, next, screenWidth * 0.5, i == 0);
        }
        if (i > 0) {
            CGRect previous = [entries[i - 1][@"r"] CGRectValue];
            alpha *= gsCardMenuOverlapAlpha(previous, rect, screenWidth * 0.5, i - 1 == 0);
        }
        if (alpha > 0) {
            CGRect dotsRect = [[menu dots] convertRect:[[menu dots] bounds]
                                    toCoordinateSpace:space];
            CGFloat margin = MIN(CGRectGetMinX(dotsRect),
                                 screenWidth * 0.5 * 2.0 - CGRectGetMaxX(dotsRect));
            alpha *= MIN(MAX(margin / 40.0, 0.0), 1.0);
        }
        [menu setWantAlpha:alpha];
        [menu setInFocus:alpha > 0.5];
        if (![menu inFocus]) {
            gsSetCardMenuRowVisible(menu, NO);
        }
        if (fabs([menu alpha] - alpha) > 0.004) {
            [menu setAlpha:alpha];
        }
    }
}

void gsFadeInCardMenu(_G4ebd6f28 *menu) {
    CGFloat alpha = menu.wantAlpha;
    menu.alpha = 0;
    [UIView animateWithDuration:0.35 delay:0 options:2 animations:^{
        menu.alpha = alpha;
    } completion:nil];
}

BOOL gsCardMenuThrottle(_G4ebd6f28 *menu) {
    double now = CACurrentMediaTime();
    if (!menu || now - menu.lastFire < 0.35) {
        return NO;
    }
    menu.lastFire = now;
    return YES;
}

void gsSetCardMenuRowVisible(_G4ebd6f28 *menu, BOOL visible) {
    if (!visible && menu.row.hidden) {
        return;
    }
    if (visible && menu.rowStale) {
        gsRebuildCardMenuRow(menu);
    }
    NSUInteger seq = menu.seq + 1;
    menu.seq = seq;
    if (visible) {
        menu.row.hidden = NO;
    }
    [UIView animateWithDuration:0.18 animations:^{
        menu.row.alpha = visible ? 1.0 : 0;
        menu.dots.alpha = visible ? 0 : 1.0;
    } completion:^(BOOL finished) {
        if (!visible && menu.seq == seq) {
            menu.row.hidden = YES;
        }
    }];
    if (visible) {
        __weak _G4ebd6f28 *weakMenu = menu;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3000000000),
                       dispatch_get_main_queue(), ^{
            _G4ebd6f28 *strongMenu = weakMenu;
            if (strongMenu && strongMenu.seq == seq) {
                gsSetCardMenuRowVisible(strongMenu, NO);
            }
        });
    }
}

UIButton *gsCardMenuButton(CGFloat size, UIColor *color, NSString *symbol,
                           NSString *label, id target) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
    button.accessibilityLabel = label;
    UIView *circle = [UIView new];
    circle.userInteractionEnabled = NO;
    circle.translatesAutoresizingMaskIntoConstraints = NO;
    circle.backgroundColor = color;
    circle.layer.cornerRadius = size * 0.5;
    circle.layer.borderWidth = 0.5;
    circle.layer.borderColor = [[UIColor blackColor] colorWithAlphaComponent:0.18].CGColor;
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:gsSymbolImage(round(size * 0.46), symbol, 7)];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.tintColor = [[UIColor blackColor] colorWithAlphaComponent:0.6];
    [circle addSubview:icon];
    [button addSubview:circle];
    [NSLayoutConstraint activateConstraints:@[
        [circle.widthAnchor constraintEqualToConstant:size],
        [circle.heightAnchor constraintEqualToConstant:size],
        [circle.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [circle.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [icon.centerXAnchor constraintEqualToAnchor:circle.centerXAnchor],
        [icon.centerYAnchor constraintEqualToAnchor:circle.centerYAnchor],
    ]];
    [button addTarget:target action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

void gsRebuildCardMenuRow(_G4ebd6f28 *menu) {
    CGFloat shown = MAX(menu.shownScale, 0.2);
    BOOL wasVisible = menu.row ? !menu.row.hidden : NO;
    [menu.row removeFromSuperview];
    CGFloat size = round((1.0 / shown) * 30.0);
    NSArray *actions = menu.buttonActions;
    NSArray *buttons;
    if (!menu.group) {
        buttons = @[
            gsCardMenuButton(size,
                [UIColor colorWithRed:1.0 green:0.74 blue:0.18 alpha:1.0],
                @"minus", @"收起", actions[0]),
            gsCardMenuButton(size,
                [UIColor colorWithRed:0.78 green:0.78 blue:0.8 alpha:1.0],
                @"pip", @"开浮窗", actions[1]),
            gsCardMenuButton(size,
                [UIColor colorWithRed:0.25 green:0.56 blue:1.0 alpha:1.0],
                @"rectangle.split.2x1", @"分屏", actions[2]),
        ];
    } else {
        buttons = @[
            gsCardMenuButton(size,
                [UIColor colorWithRed:1.0 green:0.37 blue:0.34 alpha:1.0],
                @"rectangle.split.2x1.slash", @"解除组合", actions[0]),
            gsCardMenuButton(size,
                [UIColor colorWithRed:0.78 green:0.78 blue:0.8 alpha:1.0],
                @"hxs.swap", @"上下互换", actions[1]),
            gsCardMenuButton(size,
                [UIColor colorWithRed:0.78 green:0.78 blue:0.8 alpha:1.0],
                @"plus", @"存到主屏幕", actions[2]),
        ];
    }
    CGFloat spacing = round(size / 3.0);
    CGFloat buttonSize = round(size * 1.45);
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:buttons];
    row.spacing = spacing;
    row.distribution = UIStackViewDistributionFillEqually;
    CGFloat width = spacing + spacing + buttonSize * 3.0;
    row.frame = CGRectMake(0, 0, width, buttonSize);
    row.hidden = !wasVisible;
    row.alpha = wasVisible ? 1.0 : 0;
    row.center = CGPointMake(menu.bounds.size.width * 0.5, round((1.0 / shown) * 24.0));
    [menu addSubview:row];
    menu.row = row;
    menu.rowStale = NO;
}

void gsDeleteSplitPairFiles(NSString *top, NSString *bottom) {
    if (!top || !bottom) {
        return;
    }
    NSString *base = gsSplitGroupBasePath(top, bottom);
    dispatch_async(dispatch_get_global_queue(0x11, 0), ^{
        for (NSString *suffix in @[@".plist", @"-1.jpg", @"-2.jpg"]) {
            [[NSFileManager defaultManager]
                removeItemAtPath:[base stringByAppendingString:suffix] error:nil];
        }
    });
}

void gsCloseSplitPair(void) {
    NSString *top = gsSplitTopBundleId;
    NSString *bottom = gsSplitBottomBundleId;
    gsSplitHostActive = NO;
    gsClearSplitOverlays();
    gsClearSplitState();
    _G573996df *topItem = gsItemsByBundle[top ?: @""];
    _G573996df *bottomItem = gsItemsByBundle[bottom ?: @""];
    bottomItem.splitRole = 0;
    topItem.splitRole = 0;
    for (NSString *bundleId in @[top ?: @"", bottom ?: @""]) {
        if (bundleId.length) {
            _G573996df *item = gsItemsByBundle[bundleId];
            if (item) {
                gsUpdateSceneSettings(item);
            }
            gsCloseItemForBundle(bundleId);
        }
    }
}

NSInteger gsCardMenuHitIndex(_G4ebd6f28 *menu, CGPoint point) {
    if (!menu || menu.hidden || !menu.superview || !menu.inFocus) {
        return -1;
    }
    if (!menu.row.hidden && menu.row.alpha > 0.5) {
        CGRect hit = CGRectInset(menu.row.frame, -6, -10);
        if (CGRectContainsPoint(hit, point)) {
            NSInteger index = (NSInteger)((point.x - hit.origin.x) / (hit.size.width / 3.0));
            if (index < 0) {
                index = 0;
            }
            if (index > 2) {
                index = 2;
            }
            return index + 1;
        }
    }
    if (point.y >= 0 && point.y <= menu.hot && point.x >= 0 &&
        point.x <= menu.bounds.size.width) {
        return 0;
    }
    return -1;
}

void gsCardMenuFireBlock(_G4ebd6f28 *menu, NSInteger index) {
    gsCardMenuFire(menu, index);
}

void gsCardMenuFire(_G4ebd6f28 *menu, NSInteger index) {
    if (index == 0) {
        id container = menu.container;
        id layout = gsValueForKeySafe(container, @"appLayout");
        SEL selector = NSSelectorFromString(
            gsDecodedString(gsScrollToAppLayoutCipher, 49, -0x29, -0x29));
        if (gsSwitcherController && layout && [gsSwitcherController respondsToSelector:selector]) {
            for (NSNumber *delay in @[@0, @0.25]) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(delay.doubleValue * 1000000000.0)),
                               dispatch_get_main_queue(), ^{
                    @try {
                        ((void (*)(id, SEL, id, BOOL, NSInteger, id))objc_msgSend)(
                            gsSwitcherController, selector, layout, YES, 0, nil);
                    } @catch (NSException *exception) {
                    }
                });
            }
        }
        ((void (*)(id, SEL, id))objc_msgSend)(menu.toggle, @selector(fire:), nil);
    } else if (index > 0 && index <= (NSInteger)menu.buttonActions.count) {
        ((void (*)(id, SEL, id))objc_msgSend)(menu.buttonActions[index - 1], @selector(fire:), nil);
    }
}


void gsUpdateCardMenus(id switcher, BOOL force) {
    gsSwitcherController = switcher;
    if (!gsSwitcherScrollClass) {
        id scrollView = gsValueForKeySafe(switcher, @"scrollView");
        if ([scrollView isKindOfClass:[UIScrollView class]]) {
            gsInstallScrollViewHook(scrollView);
        }
    }
    id containers = gsValueForKeySafe(switcher, @"visibleItemContainers");
    if (![containers isKindOfClass:[NSDictionary class]]) {
        return;
    }
    CGFloat maxScale = 0;
    BOOL animating = NO;
    for (id container in [containers allValues]) {
        if ([container isKindOfClass:[UIView class]]) {
            CGAffineTransform transform = [(UIView *)container transform];
            maxScale = MAX(maxScale, hypot(transform.a, transform.b));
            if ([[container layer] animationKeys].count) {
                animating = YES;
            }
        }
    }
    BOOL settled = !animating;
    if (!gsCardDeckRestLoaded) {
        gsCardDeckRestLoaded = YES;
        NSArray *rest = [[NSUserDefaults standardUserDefaults] arrayForKey:@"hxsCardDeckRest"];
        for (NSUInteger i = 0; i < 2 && i < rest.count; i++) {
            id value = rest[i];
            if ([value respondsToSelector:@selector(doubleValue)]) {
                double scale = [value doubleValue];
                if (scale >= 0.45 && scale < 0.95) {
                    gsCardDeckRestScales[i] = scale;
                }
            }
        }
    }
    GSHostLayout host = gsCurrentGeometry();
    BOOL landscape = (NSUInteger)(host.orientation - 3) < 2;
    BOOL sample;
    if (gsSwitcherPanning) {
        sample = CACurrentMediaTime() - gsSwitcherPanBeganAt >= 15.0 && (force || settled) &&
                 CACurrentMediaTime() - gsCardDeckSampledAt > 0.6;
    } else {
        sample = (force || settled) && CACurrentMediaTime() - gsCardDeckSampledAt > 0.6;
    }
    if (maxScale >= 0.45 && maxScale < 0.95 && gsIsSwitcherVisible()) {
        double rest = gsCardDeckRestScales[landscape];
        if (sample) {
            if (fabs(rest - maxScale) > 0.005) {
                gsCardDeckRestScales[landscape] = maxScale;
                [[NSUserDefaults standardUserDefaults]
                    setObject:@[@(gsCardDeckRestScales[0]), @(gsCardDeckRestScales[1])]
                       forKey:@"hxsCardDeckRest"];
            }
        } else if (rest <= 0 && fabs(rest - maxScale) > 0.005) {
            gsCardDeckRestScales[landscape] = maxScale;
        }
    }
    gsCardDeckScale = gsCardDeckRestScales[landscape];
    NSMutableArray *pending = [NSMutableArray array];
    gsPendingCardMenus = pending;
    for (id container in [containers allValues]) {
        if ([container isKindOfClass:[UIView class]]) {
            @try {
                gsUpdateCardMenu(container);
            } @catch (NSException *exception) {
            }
        }
    }
    gsPendingCardMenus = nil;
    @try {
        gsUpdateCardMenuAlphas();
    } @catch (NSException *exception) {
    }
    for (_G4ebd6f28 *menu in pending) {
        gsFadeInCardMenu(menu);
    }
}

void gsCardMenusRetry(__weak id switcher, long seq) {
    if (switcher && seq == gsCardMenuSeq) {
        gsUpdateCardMenus(switcher, YES);
    }
}

static BOOL gsScrollViewShouldBegin(id self, SEL _cmd, UIGestureRecognizer *gesture) {
    if ([self isKindOfClass:gsSwitcherScrollClass] &&
        [self panGestureRecognizer] == gesture && gsSwitcherController &&
        [gesture isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint location = [gesture locationInView:nil];
        CGPoint translation = [(UIPanGestureRecognizer *)gesture translationInView:nil];
        id containers = gsValueForKeySafe(gsSwitcherController, @"visibleItemContainers");
        NSArray *values = [containers isKindOfClass:[NSDictionary class]]
            ? [containers allValues] : @[];
        for (id container in values) {
            if (![container isKindOfClass:[UIView class]]) {
                continue;
            }
            _G4ebd6f28 *menu = objc_getAssociatedObject(container, &gsCardMenuKey);
            if (!menu || menu.hidden || !menu.superview || !menu.inFocus || !menu.window) {
                continue;
            }
            CGPoint point = [menu convertPoint:CGPointMake(location.x - translation.x,
                                                           location.y - translation.y)
                                    fromView:nil];
            NSInteger index = -1;
            if (!menu.row.hidden && menu.row.alpha > 0.5) {
                index = gsCardMenuHitIndex(menu, point);
                if (index < 1) {
                    index = -1;
                }
            }
            if (index < 0) {
                CGRect dotsFrame = menu.dots.frame;
                CGFloat insetX = -MAX(20.0, dotsFrame.size.width * 0.6);
                CGFloat insetY = -MAX(16.0, dotsFrame.size.height * 1.5);
                if (!CGRectContainsPoint(CGRectInset(dotsFrame, insetX, insetY), point)) {
                    continue;
                }
                index = 0;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                gsCardMenuFire(menu, index);
            });
            return NO;
        }
    }
    if (!gsOrigScrollShouldBegin) {
        struct objc_super super = {self, class_getSuperclass(gsSwitcherScrollClass)};
        return ((BOOL (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(
            &super, _cmd, gesture);
    }
    return ((BOOL (*)(id, SEL, id))gsOrigScrollShouldBegin)(self, _cmd, gesture);
}

void gsInstallScrollViewHook(id scrollView) {
    if (!scrollView || gsSwitcherScrollClass) {
        return;
    }
    Class cls = [scrollView class];
    if (cls == [UIScrollView class]) {
        return;
    }
    gsSwitcherScrollClass = cls;
    SEL selector = @selector(gestureRecognizerShouldBegin:);
    Method method = class_getInstanceMethod(cls, selector);
    Method superMethod = class_getInstanceMethod(class_getSuperclass(cls), selector);
    if (method == superMethod) {
        class_addMethod(cls, selector, (IMP)gsScrollViewShouldBegin,
                        method_getTypeEncoding(method));
        return;
    }
    gsOrigScrollShouldBegin = method_setImplementation(method, (IMP)gsScrollViewShouldBegin);
}

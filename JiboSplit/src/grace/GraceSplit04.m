#import "GraceSplit.h"
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <stdint.h>
#import <string.h>
#import <time.h>




static NSString *gsDecodeString(const uint8_t *cipher, NSInteger length,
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

void gsRestoreSplitClips(void) {
    NSDictionary *clips =
        [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"hxsSplitClips"];
    for (NSString *key in clips) {
        id value = clips[key];
        if ([value isKindOfClass:[NSString class]]) {
            NSString *path = [NSString
                stringWithFormat:@"/var/mobile/Library/WebClips/%@.webclip", value];
            if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
                gsSyncSplitClipOnce(key, value);
            }
        }
    }
}

void gsBannerPairHook(id self, SEL _cmd, id arg1, id arg2, id arg3, id arg4) {
    id item = gsForegroundBundleId();
    if (gsPrefEnabled == YES && gsPrefBannerPair == YES) {
        if (item != nil && !gsIsWebAppSplit(item) &&
            gsSplitCardBundleId == nil && (gsSplitTopBundleId == nil || gsSplitGestureArmed == YES)) {
            gsBannerPendingItem = item;
            gsSwapWatchStartedAt = CACurrentMediaTime();
            [gsBannerTimer invalidate];
            _G61912705 *target = [_G61912705 new];
            target.block = ^{
                gsCheckPendingSwap();
            };
            gsBannerTimer = [NSTimer scheduledTimerWithTimeInterval:0.15
                                                         target:target
                                                       selector:@selector(fire:)
                                                       userInfo:nil
                                                        repeats:YES];
        }
    }
    ((void (*)(id, SEL, id, id, id, id))gsOrigBannerExecute)(self, _cmd, arg1, arg2, arg3, arg4);
}
typedef struct {
    uint32_t version;
    uint32_t size;
    void *functions[25];
    NSString *name;
} GSBridgeTable;

__attribute__((visibility("default"))) int gs_b0(int operation, const char *identifier, const void *blob,
           void **outTable, size_t outSize) {
    (void)identifier;
    (void)blob;
    if (operation != 1) return -4;
    if (outTable == NULL || outSize < 0xd8) {
        return -1;
    }
    GSBridgeTable *table = (GSBridgeTable *)outTable;
    memset(table, 0, 0xd0);
    table->version = 1;
    table->size = 0xd8;
    table->functions[0] = (void *)gsOpenFloatWindow;
    table->functions[1] = (void *)gsCloseItemForBundle;
    table->functions[2] = (void *)gsRequestPanelRefresh;
    table->functions[3] = (void *)gsCloseAndRelaunch;
    table->functions[4] = (void *)gsRecentlyClosed;
    table->functions[5] = (void *)gsRestoreFloatWindow;
    table->functions[6] = (void *)gsItemsSnapshot;
    table->functions[7] = (void *)gsTouchBridgeHasBundle;
    table->functions[8] = (void *)gsTouchPidForBundle;
    table->functions[9] = (void *)gsItemInfo;
    table->functions[10] = (void *)gsOrientationForBundle;
    table->functions[11] = (void *)gsFixedBoundsForBundle;
    table->functions[12] = (void *)gsTransformForBundle;
    table->functions[13] = (void *)gsPointInFloatWindow;
    table->functions[14] = (void *)gsSnapshotFloatWindow;
    table->functions[15] = (void *)gsOpenURLInBackground;
    table->functions[16] = (void *)gsForegroundAppChanged;
    table->functions[17] = (void *)gsCurrentThreadVScreenTarget;
    table->functions[18] = (void *)gsSetVScreenTarget;
    table->functions[19] = (void *)gsSplitPairRequest;
    table->functions[20] = (void *)gsRunOnMain;
    table->functions[21] = (void *)gsRunOnMainGlobal;
    table->functions[22] = (void *)gsPingTouchBridgeAsync;
    table->functions[23] = (void *)gsSendTouchEvents;
    table->functions[24] = (void *)gsSendText;
    table->name = @"MCPVScreenUserClosed";
    return 0;
}

NSString *gsSplitPairRequest(NSString *top, NSString *bottom, BOOL isNew) {
    NSDictionary *request = @{
        @"top": top ?: @"",
        @"bottom": bottom ?: @"",
        @"new": @(isNew),
    };
    NSString *result = nil;
    if (gsHandleSplitPairRequest(request, &result) == 0 && result == nil) {
        static const uint8_t cipher[12] = {
            116, 248, 201, 203, 188, 99, 46, 14, 56, 128, 243, 131
        };
        result = gsDecodeString(cipher, 12, -0x21, 0x91);
    }
    return result;
}

void gsRunOnMain(BOOL flag) {
    gsRunOnMainSync(^{
        gsTeardownSplit(flag);
    });
}

void gsRunOnMainGlobal(void) {
    gsRunOnMainSync(^{
        gsRestoreSplitIfNeeded();
    });
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void gsInstallSpringBoardHooks(void) {
    if (![[[NSBundle mainBundle] bundleIdentifier]
            isEqualToString:@"com.apple.springboard"]) {
        return;
    }
    NSDictionary *clips =
        [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"hxsSplitClips"];
    if (clips.count != 0 && gsLocalServerOnce != -1) {
        gsStartLocalServerOnce();
    }
    gsInstallSwitcherHooks();
    static const uint8_t classCipher[10] = {
        57, 69, 237, 34, 177, 21, 78, 220, 55, 152
    };
    Class cls = NSClassFromString(gsDecodeString(classCipher, 10, -99, 0x6a));
    if (cls != Nil) {
        static const uint8_t instanceCipher[24] = {
            247, 211, 192, 209, 163, 180, 133, 133, 151, 100, 118, 118,
            90, 80, 62, 45, 5, 6, 244, 196, 238, 194, 217, 178
        };
        SEL instanceSelector =
            NSSelectorFromString(gsDecodeString(instanceCipher, 24, 13, 0x96));
        Method instanceMethod = class_getInstanceMethod(cls, instanceSelector);
        if (instanceMethod != NULL) {
            gsOrigShortcutItems = method_setImplementation(instanceMethod, (IMP)gsShortcutItemsHook);
        }
        static const uint8_t classMethodCipher[50] = {
            152, 47, 235, 155, 51, 249, 159, 91, 194, 140, 88, 248, 169, 83, 246,
            162, 19, 11, 166, 86, 29, 138, 110, 0, 165, 120, 2, 243, 105, 5, 221,
            114, 48, 202, 150, 55, 215, 194, 45, 241, 131, 13, 244, 133, 83, 198,
            138, 83, 254, 230
        };
        SEL classSelector =
            NSSelectorFromString(gsDecodeString(classMethodCipher, 50, 83, -7));
        Method classMethod = class_getClassMethod(cls, classSelector);
        if (classMethod != NULL) {
            gsOrigShortcutLaunch = method_setImplementation(classMethod, (IMP)gsShortcutLaunchHook);
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        gsRegisterIconActions();
    });
}

BOOL gsPrefBool(NSString *key, BOOL defaultValue) {
    id value = (__bridge_transfer id)CFPreferencesCopyAppValue(
        (__bridge CFStringRef)key, CFSTR("com.zer0.gracesplit"));
    if (value != nil && [value respondsToSelector:@selector(boolValue)]) {
        return [value boolValue];
    }
    return defaultValue;
}

double gsPrefDouble(NSString *key, double defaultValue, double minimum,
                    double maximum) {
    id value = (__bridge_transfer id)CFPreferencesCopyAppValue(
        (__bridge CFStringRef)key, CFSTR("com.zer0.gracesplit"));
    double result = defaultValue;
    if (value != nil && [value respondsToSelector:@selector(doubleValue)]) {
        double number = [value doubleValue];
        if (number >= minimum && number <= maximum) {
            result = number;
        }
    }
    return result;
}

void gsLoadPreferences(void) {
    CFPreferencesAppSynchronize(CFSTR("com.zer0.gracesplit"));
    unsigned char preserved[7];
    memcpy(preserved, gsPrefReserved, sizeof(preserved));
    BOOL preservedLast = gsPrefReservedLast;
    BOOL enabled = gsPrefBool(@"enabled", YES);
    BOOL cardPull = gsPrefBool(@"cardPull", YES);
    BOOL cardMenu = gsPrefBool(@"cardMenu", YES);
    BOOL iconMenu = gsPrefBool(@"iconMenu", YES);
    BOOL holdPair = gsPrefBool(@"holdPair", YES);
    BOOL bannerPair = gsPrefBool(@"bannerPair", YES);
    BOOL bannerOnTop = gsPrefBool(@"bannerOnTop", YES);
    BOOL breakOnClose = gsPrefBool(@"breakOnClose", YES);
    BOOL compactKeyboard = gsPrefBool(@"compactKeyboard", YES);
    double kbDockHeight = gsPrefDouble(@"kbDockHeight", 0.15, 0, 1);
    BOOL kbToolbar = gsPrefBool(@"kbToolbar", YES);
    BOOL kbWxGlobe = gsPrefBool(@"kbWxGlobe", YES);
    BOOL kbSpaceMic = gsPrefBool(@"kbSpaceMic", YES);
    BOOL landscapeIsland = gsPrefBool(@"landscapeIsland", NO);
    BOOL dimInactive = gsPrefBool(@"dimInactive", YES);
    BOOL throwClose = gsPrefBool(@"throwClose", YES);
    BOOL log = gsPrefBool(@"log", YES);
    gsPrefFloatScale = gsPrefDouble(@"floatScale", 0.4, 0.25, 0.7);
    gsPrefEnabled = enabled;
    gsPrefCardPull = cardPull;
    gsPrefCardMenu = cardMenu;
    gsPrefIconMenu = iconMenu;
    gsPrefHoldPair = holdPair;
    gsPrefBannerPair = bannerPair;
    gsPrefBannerOnTop = bannerOnTop;
    gsPrefBreakOnClose = breakOnClose;
    gsPrefCompactKeyboard = compactKeyboard;
    memcpy(gsPrefReserved, preserved, sizeof(preserved));
    gsPrefKbDockHeight = kbDockHeight;
    gsPrefKbToolbar = kbToolbar;
    gsPrefKbWxGlobe = kbWxGlobe;
    gsPrefKbSpaceMic = kbSpaceMic;
    gsPrefLandscapeIsland = landscapeIsland;
    gsPrefDimInactive = dimInactive;
    gsPrefThrowClose = throwClose;
    gsPrefLog = log;
    gsPrefReservedLast = preservedLast;
}


void gsPreferencesChanged(void) {
    BOOL wasEnabled = gsPrefEnabled;
    gsLoadPreferences();
    if (wasEnabled == YES && (gsPrefEnabled & 1) == 0) {
        if (gsSplitTopBundleId != nil) {
            gsTeardownSplit(NO);
        }
        for (id key in [gsItemsByBundle.allKeys copy]) {
            gsCloseItemForBundle(key);
        }
    }
    if ((gsPrefCompactKeyboard & 1) == 0) {
        gsPublishCompactKeyboardState(NO);
    }
    if (gsLandscapeIslandApplied != gsPrefLandscapeIsland) {
        for (NSInteger role = 1; role < 3; role++) {
            _G573996df *item = gsSplitItem(role);
            if ([item performSelector:@selector(scene)] != nil) {
                gsUpdateSceneSettings(item);
            }
        }
    }
}

void gsSchedulePreferencesReload(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        gsPreferencesChanged();
    });
}

void gsPublishCompactKeyboardState(BOOL active) {
    BOOL allowed = gsPrefCompactKeyboard == YES && active;
    if (gsCompactKeyboardToken < 0) {
        notify_register_check("com.zer0.gracesplit.compactkeyboard", &gsCompactKeyboardToken);
    }
    uint64_t value = 0;
    if (allowed) {
        value = (gsPrefKbWxGlobe == NO ? 0 : 4) | (gsPrefKbSpaceMic == NO ? 0 : 0x10) |
                (gsPrefKbToolbar == NO ? 9 : 0xb) |
                ((uint64_t)(long)(gsPrefKbDockHeight * 100.0) << 8);
    }
    uint32_t checksum = (((uint32_t)value & 0xffff) ^ 0x5a3c) * 0x9e37;
    uint32_t marker = 0x4753;
    value |= (uint64_t)(((checksum ^ (checksum >> 16)) & 0xfffffffe) ^ marker) << 16;
    value &= 0xffffffff;
    if (!allowed) value = 0;
    if (gsCompactKeyboardToken < 0 || gsCompactKeyboardState == value) return;
    gsCompactKeyboardState = value;
    notify_set_state(gsCompactKeyboardToken, value);
    notify_post("com.zer0.gracesplit.compactkeyboard");
}

NSString *gsPairKey(NSString *top, NSString *bottom) {
    if (top == nil || bottom == nil) return nil;
    return [NSString stringWithFormat:@"%@|%@", top, bottom];
}

void gsTeardownSplit(BOOL animated) {
    if (gsSplitTopBundleId == nil && gsSplitBottomBundleId == nil) return;
    NSString *pairKey = gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId);
    NSMutableArray *items = [NSMutableArray array];
    for (NSInteger role = 1; role < 3; role++) {
        _G573996df *item = gsSplitItem(role);
        [items addObject:item ?: [NSNull null]];
    }
    gsClearSplitOverlays();
    if (gsSplitGestureArmed == YES) {
        gsSetSplitWindowsVisible(YES);
    }
    gsClearSplitState();
    BOOL wasFlashing = gsSplitFlashing;
    NSString *currentPair = gsForegroundWebClipId();
    NSString *savedPair = gsSplitClipIdForPair(pairKey);
    BOOL samePair = [currentPair isEqualToString:savedPair ?: @""];
    gsSplitHostActive = NO;
    gsPendingSplitPairId = nil;
    gsRemoveSplitClip(pairKey, YES);
    if (samePair && wasFlashing == NO) {
        gsScheduleHomePress();
    }
    for (id object in items) {
        if (![object isKindOfClass:[_G573996df class]]) continue;
        _G573996df *item = object;
        gsSetSplitCover(item, NO);
        if (!item.splitAway) {
            item.splitRole = 0;
            gsUpdateSceneSettings(item);
            GSWindowLayout layout = gsWindowGeom(item.window);
            item.orientation = gsPickOrientation(item, layout.orientation);
            gsApplyOrientation(item);
            if (item.window != nil) {
                double scale = item.splitSavedScale <= 0 ? gsPrefFloatScale
                                                          : item.splitSavedScale;
                CGPoint spot = item.splitSavedSpot;
                if (!animated) {
                    item.spot = spot;
                    item.wantScale = scale;
                    gsLayoutFloatWindow(item);
                } else {
                    gsAnimateItem(item, scale, spot, 0, 0.3, nil);
                }
            }
        } else {
            item.splitAway = NO;
            item.splitRole = 0;
            NSString *bundleId = item.bundleId;
            dispatch_async(dispatch_get_main_queue(), ^{
                _G573996df *saved = gsItemsByBundle[bundleId];
                if (saved != nil && saved.splitRole == 0) {
                    gsCloseItem(saved, NO);
                }
            });
        }
    }
    gsUpdateWindowLevels();
}

void gsRemoveOverlayView(UIView *view) {
    UIView *associated = objc_getAssociatedObject(view, &gsOverlayShieldKey);
    [associated removeFromSuperview];
    [view removeFromSuperview];
}

void gsClearSplitOverlays(void) {
    for (id object in [gsSplitOverlays allObjects]) {
        gsRemoveOverlayView(object);
    }
    [gsSplitOverlays removeAllObjects];
}


void gsSetSplitWindowsVisible(BOOL visible) {
    if (!visible) {
        for (UIView *window in gsSplitWindows()) {
            window.hidden = YES;
        }
        gsSetSplitButtonsVisible(NO);
        gsClearVisibleItemContainers();
        dispatch_async(dispatch_get_main_queue(), ^{
            gsRecordSplitPair();
        });
        return;
    }
    gsClearSplitOverlays();
    gsLayoutSplitWindows();
    for (UIView *window in gsSplitWindows()) {
        window.transform = CGAffineTransformIdentity;
        window.alpha = 1;
        window.hidden = NO;
    }
    NSMutableArray *menus = [NSMutableArray array];
    if (gsBar.window != nil) {
        [menus addObject:gsBar.window];
    }
    for (NSInteger role = 1; role < 3; role++) {
        UIView *menu = gsSplitItem(role).splitMenu;
        if (menu != nil) {
            [menus addObject:menu];
        }
    }
    for (UIView *menu in menus) {
        menu.alpha = 0;
    }
    [UIView animateWithDuration:0.25
                          delay:0
                        options:6
                     animations:^{
        for (UIView *menu in menus) {
            menu.alpha = 1;
        }
    } completion:nil];
}

void gsClearSplitState(void) {
    gsSplitGestureArmed = NO;
    gsSplitBottomBundleId = nil;
    gsSplitTopBundleId = nil;
    gsSplitMiniRole = 0;
    gsSplitEnabled = nil;
    gsFocusedSplitRole = 0;
    gsSplitLift = 0;
    gsSplitAwaySince[0] = 0;
    gsSplitAwaySince[1] = 0;
    gsSplitAwaySince[2] = 0;
    gsPublishCompactKeyboardState(NO);
    gsPublishKeyboardOrientation();
    gsPublishKeyboardRadius(NO);
    gsHideKbModeList();
    gsKeyboardWindow.hidden = YES;
    gsKeyboardWindow.alpha = 0;
    if (gsBar != nil) {
        gsBar.back.hidden = YES;
        gsBar.window.hidden = YES;
        gsBar = nil;
    }
    UIView *matchView = gsSplitHostView;
    if (matchView != nil) {
        gsSplitHostView = nil;
        gsSplitHostRequest = nil;
        gsSplitHostSourceLayer = nil;
        [matchView.layer removeAnimationForKey:@"hxsMatchOpacity"];
        [matchView removeFromSuperview];
        matchView.transform = CGAffineTransformIdentity;
        matchView.alpha = 1;
        matchView.hidden = NO;
        @try {
            id host = gsStatusBarHost();
            static const uint8_t cipher[17] = {
                220, 62, 107, 204, 1, 99, 217, 58, 98, 162, 4, 104, 185, 53, 69, 163, 68
            };
            SEL selector = NSSelectorFromString(gsDecodeString(cipher, 17, -0x53, 0xae));
            if ([host respondsToSelector:selector]) {
                ((void (*)(id, SEL, id))objc_msgSend)(host, selector, matchView);
            }
        } @catch (NSException *exception) {
        }
    }
}


void gsSetSplitCover(_G573996df *item, BOOL covered) {
    if (item.clip == nil) return;
    if (!covered) {
        UIView *cover = item.splitCover;
        if (cover == nil) {
            item.sceneView.hidden = NO;
        } else {
            item.splitCover = nil;
            item.sceneView.hidden = NO;
            [UIView animateWithDuration:0.2
                             animations:^{
                gsCoverAlphaBlock(cover);
            } completion:^(BOOL finished) {
                gsCoverRemoveBlock(cover, finished);
            }];
        }
        return;
    }
    if (item.splitCover == nil) {
        UIView *cover = [UIView new];
        cover.userInteractionEnabled = NO;
        cover.backgroundColor = [UIColor clearColor];
        cover.clipsToBounds = YES;
        gsToneGradientLayer(cover);
        UIImageView *icon = [[UIImageView alloc] initWithImage:item.iconImage];
        icon.bounds = CGRectMake(0, 0, 40, 40);
        icon.layer.cornerRadius = 9;
        icon.layer.cornerCurve = kCACornerCurveContinuous;
        icon.clipsToBounds = YES;
        [cover addSubview:icon];
        item.splitCover = cover;
    }
    [item.splitCover.layer removeAllAnimations];
    item.splitCover.alpha = 1;
    UIUserInterfaceStyle style =
        [UIScreen mainScreen].traitCollection.userInterfaceStyle;
    UIImage *topIcon = gsSplitItem(1).iconImage;
    if (topIcon == nil) topIcon = gsAppIcon(gsSplitTopBundleId);
    UIImage *bottomIcon = gsSplitItem(2).iconImage;
    if (bottomIcon == nil) bottomIcon = gsAppIcon(gsSplitBottomBundleId);
    id colors = gsToneColors(topIcon, bottomIcon, style == UIUserInterfaceStyleDark);
    [gsToneGradientLayer(item.splitCover) setColors:colors];
    [item.clip addSubview:item.splitCover];
    item.sceneView.hidden = YES;
    gsLayoutSplitItem(item);
}


void gsUpdateSceneSettings(_G573996df *item) {
    id scene = [item performSelector:@selector(scene)];
    NSString *identifier = [scene performSelector:@selector(identifier)];
    if (identifier == nil) return;
    UIEdgeInsets safeInsets = UIEdgeInsetsZero;
    UIEdgeInsets peripheryInsets = UIEdgeInsetsZero;
    double statusBarHeight = 0;
    if (!gsScreenInsets(&safeInsets, &statusBarHeight, &peripheryInsets)) {
        id settings = [scene performSelector:@selector(settings)];
        if ([settings respondsToSelector:@selector(safeAreaInsetsPortrait)]) {
            safeInsets = ((UIEdgeInsets (*)(id, SEL))objc_msgSend)(
                settings, @selector(safeAreaInsetsPortrait));
        }
        statusBarHeight = 0;
        if ([settings respondsToSelector:
                          @selector(defaultStatusBarHeightForOrientation:)]) {
            statusBarHeight = ((double (*)(id, SEL, NSInteger))objc_msgSend)(
                settings, @selector(defaultStatusBarHeightForOrientation:), 1);
        }
        if ([settings respondsToSelector:@selector(peripheryInsets)]) {
            peripheryInsets = ((UIEdgeInsets (*)(id, SEL))objc_msgSend)(
                settings, @selector(peripheryInsets));
        }
    }
    CGSize screenSize = gsFixedSize();
    double width = screenSize.width;
    double height = screenSize.height;
    if (item.splitRole != 0) {
        NSInteger desiredOrientation = gsSplitOrientationForItem(item);
        if (desiredOrientation != item.orientation) {
            item.orientation = desiredOrientation;
            gsApplyOrientation(item);
        }
        CGRect rect = gsSplitRectForRole(gsSplitRatioCurrent, item.splitRole);
        NSInteger savedMini = gsSplitMiniRole;
        if (savedMini == item.splitRole) {
            gsSplitMiniRole = 0;
            rect = gsSplitRectForRole(gsSplitRatioCurrent, item.splitRole);
        }
        gsSplitMiniRole = savedMini;
        width = rect.size.width;
        height = rect.size.height;
        if ((NSUInteger)(item.orientation - 3) < 2) {
            double swap = width;
            width = height;
            height = swap;
        }
        if ((NSUInteger)(gsOrientation - 3) < 2) {
            gsLandscapeIslandApplied = gsPrefLandscapeIsland;
            CGAffineTransform transform = gsOrientationTransform(gsOrientation);
            NSInteger islandRole = round(-transform.b) == -1 ? 1 : 2;
            double inset = (item.splitRole == islandRole && gsPrefLandscapeIsland)
                               ? safeInsets.top : 0;
            double left = item.splitRole == 1 ? inset : 0;
            double right = item.splitRole == 2 ? inset : 0;
            safeInsets = UIEdgeInsetsMake(0, left, 21, right);
            statusBarHeight = 0;
            peripheryInsets = UIEdgeInsetsZero;
        } else if (item.splitRole == 1) {
            safeInsets.bottom = 0;
        } else {
            safeInsets.top = 0;
            statusBarHeight = 0;
            peripheryInsets.top = 0;
        }
    }
    NSMutableArray *values = [@[
        [NSValue valueWithCGRect:CGRectMake(0, 0, width, height)],
        [NSValue valueWithUIEdgeInsets:safeInsets],
        @0,
        @(statusBarHeight),
        [NSValue valueWithUIEdgeInsets:peripheryInsets],
    ] mutableCopy];
    if (item.splitRole != 0 && (NSUInteger)(item.orientation - 3) < 2) {
        CGAffineTransform transform = gsOrientationTransform(item.orientation);
        CGAffineTransform inverse = CGAffineTransformInvert(transform);
        double oldInsets[4] = {safeInsets.top, safeInsets.left,
                               safeInsets.bottom, safeInsets.right};
        double directions[4][2] = {{0, -1}, {-1, 0}, {0, 1}, {1, 0}};
        double rotated[4] = {0, 0, 0, 0};
        for (NSInteger i = 0; i < 4; i++) {
            double x = directions[i][0];
            double y = directions[i][1];
            double vertical = round(y * inverse.d + x * inverse.b);
            double horizontal = round(y * inverse.c + x * inverse.a);
            if (vertical >= 0) {
                if (horizontal >= 0) {
                    if (vertical <= 0) {
                        rotated[3] = oldInsets[i];
                    } else {
                        rotated[2] = oldInsets[i];
                    }
                } else {
                    rotated[1] = oldInsets[i];
                }
            } else {
                rotated[0] = oldInsets[i];
            }
        }
        values[1] = [NSValue valueWithUIEdgeInsets:
                                 UIEdgeInsetsMake(rotated[0], rotated[1],
                                                  rotated[2], rotated[3])];
    }
    if (gsSceneSettingsValues == nil) {
        gsSceneSettingsValues = [NSMutableDictionary dictionary];
    }
    if (item.splitRole == 0) {
        [gsSceneSettingsValues removeObjectForKey:identifier];
    } else {
        gsSceneSettingsValues[identifier] = values;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(
        scene, @selector(updateSettingsWithBlock:), ^(id settings) {
            gsApplySceneSettingsBlock(values, settings);
        });
}

void gsAnimateItem(_G573996df *item, double scale, CGPoint spot, double lift,
                   double duration, void (^completion)(void)) {
    gsStopThrowing(item, NO);
    double fromScale = item.scale;
    double fromLift = item.lift;
    CGPoint fromSpot = item.spot;
    CGPoint bump = item.bump;
    NSUInteger sequence = item.animSeq + 1;
    item.animSeq = sequence;
    double startTime = CACurrentMediaTime();
    _G61912705 *target = [_G61912705 new];
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:target
                                                       selector:@selector(fire:)];
    __weak _G573996df *weakItem = item;
    __weak CADisplayLink *weakLink = link;
    target.block = ^{
        gsAnimateItemBlock(completion, weakItem, weakLink, sequence, startTime, duration,
                  fromScale, scale, fromSpot, spot, fromLift, lift, bump, NO);
    };
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

void gsLayoutSplitWindows(void) {
    gsLayoutSplitDivider();
    for (NSInteger role = 1; role < 3; role++) {
        _G573996df *item = gsSplitItem(role);
        if (item.window != nil) {
            gsLayoutSplitItem(item);
        }
    }
    if (gsSplitOverlayWindow != nil && !gsSplitOverlayWindow.hidden) {
        for (NSInteger tag = 0x385; tag < 0x387; tag++) {
            UIView *view = [gsSplitOverlayWindow viewWithTag:tag];
            if (view != nil) {
                CGRect frame = gsSplitRectForRole(gsSplitRatioCurrent, tag - 900);
                if (!CGRectEqualToRect(view.frame, frame)) {
                    view.frame = frame;
                }
            }
        }
    }
}

NSMutableArray *gsSplitWindows(void) {
    NSMutableArray *windows = [NSMutableArray array];
    for (NSInteger role = 1; role < 3; role++) {
        UIWindow *window = gsSplitItem(role).window;
        if (window != nil) {
            [windows addObject:window];
        }
    }
    if (gsBar.window != nil) {
        [windows addObject:gsBar.window];
    }
    if (gsBar.back != nil) {
        [windows addObject:gsBar.back];
    }
    return windows;
}

void gsSetSplitButtonsVisible(BOOL visible) {
    _G91a3b30d *divider = gsBar;
    if (divider == nil) return;
    NSUInteger sequence = divider.buttonsSeq + 1;
    divider.buttonsSeq = sequence;
    if (divider.buttons.hidden != visible) {
        if (divider.buttons.alpha <= 0.5 && !visible) return;
    }
    double duration = 0.15;
    double damping = 1;
    if (visible) {
        divider.buttons.hidden = NO;
        gsLayoutSplitDivider();
        divider.buttons.transform = CGAffineTransformMakeScale(0.6, 0.6);
        duration = 0.32;
        damping = 0.72;
    }
    [UIView animateWithDuration:duration
                          delay:0
         usingSpringWithDamping:damping
          initialSpringVelocity:0
                        options:2
                     animations:^{
        gsBarButtonsAlphaBlock(divider, visible);
    } completion:^(BOOL finished) {
        gsBarButtonsHideBlock(divider, sequence, visible, finished);
    }];
    if (visible) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3000000000),
                       dispatch_get_main_queue(), ^{
            gsBarButtonsTimeoutBlock(divider, sequence);
        });
    }
}

void gsClearVisibleItemContainers(void) {
    id containers = gsValueForKeySafe(gsSwitcherController, @"visibleItemContainers");
    if (![containers isKindOfClass:[NSDictionary class]]) return;
    for (id container in [containers allValues]) {
        if ([container isKindOfClass:[UIView class]]) {
            @try {
                gsSyncSplitHost(container);
            } @catch (NSException *exception) {
            }
        }
    }
}

UIImage *gsSnapshotItem(_G573996df *item) {
    id scene = [item performSelector:@selector(scene)];
    if (![scene respondsToSelector:@selector(createSnapshot)]) return nil;
    @try {
        id snapshot = [scene performSelector:@selector(createSnapshot)];
        BOOL captured = ![snapshot respondsToSelector:@selector(capture)] ||
                        ((BOOL (*)(id, SEL))objc_msgSend)(snapshot, @selector(capture));
        if (!captured || ![snapshot respondsToSelector:@selector(CGImage)]) {
            return nil;
        }
        CGImageRef image = ((CGImageRef (*)(id, SEL))objc_msgSend)(snapshot, @selector(CGImage));
        if (image == NULL) return nil;
        return [UIImage imageWithCGImage:image
                                   scale:[UIScreen mainScreen].scale
                             orientation:UIImageOrientationUp];
    } @catch (NSException *exception) {
        return nil;
    }
}


void gsRecordSplitPair(void) {
    for (NSInteger role = 1; role < 3; role++) {
        _G573996df *item = gsSplitItem(role);
        if (item != nil && !item.splitAway && gsSplitGestureArmed == YES) {
            UIImage *shot = gsSnapshotItem(item);
            item.splitShot = shot ?: item.splitShot;
        }
    }
    if (gsSplitTopBundleId == nil || gsSplitBottomBundleId == nil) return;
    NSString *pairKey = [NSString stringWithFormat:@"%@|%@", gsSplitTopBundleId, gsSplitBottomBundleId];
    if (![pairKey isEqualToString:gsRecordedPairKey] ||
        CACurrentMediaTime() - gsRecordedPairAt >= 10) {
        gsRecordedPairKey = pairKey;
        gsRecordedPairAt = CACurrentMediaTime();
        _G1027eee4 *pair = [_G1027eee4 new];
        pair.top = gsSplitTopBundleId;
        pair.bottom = gsSplitBottomBundleId;
        pair.ratio = gsSplitRatioCurrent;
        pair.mini = gsSplitMiniRole;
        pair.topShot = gsSplitItem(1).splitShot;
        pair.bottomShot = gsSplitItem(2).splitShot;
        pair.topName = [[gsSplitItem(1) performSelector:@selector(app)]
            performSelector:@selector(displayName)];
        pair.bottomName = [[gsSplitItem(2) performSelector:@selector(app)]
            performSelector:@selector(displayName)];
        gsSaveSplitPair(pair);
    }
}

void gsSaveSplitPair(_G1027eee4 *pair) {
    if (pair.top == nil || pair.bottom == nil) return;
    id key = gsSplitGroupBasePath(pair.top, pair.bottom);
    NSDictionary *info = @{
        @"top": pair.top,
        @"bottom": pair.bottom,
        @"ratio": @(pair.ratio),
        @"mini": @(pair.mini),
        @"topName": pair.topName ?: @"",
        @"bottomName": pair.bottomName ?: @"",
    };
    UIImage *topShot = pair.topShot;
    UIImage *bottomShot = pair.bottomShot;
    dispatch_async(dispatch_get_global_queue(0x11, 0), ^{
        gsSaveSplitGroupBlock(topShot, bottomShot, key, info);
    });
}


void gsLayoutSplitDivider(void) {
    _G91a3b30d *divider = gsBar;
    if (divider == nil) return;
    CGSize screenSize = gsFixedSize();
    BOOL landscape = (NSUInteger)(gsOrientation - 3) < 2;
    double ratio = gsEffectiveSplitRatio(gsSplitRatioCurrent, gsSplitMiniRole, landscape);
    double split = round(ratio * screenSize.height) - (landscape ? 0 : gsSplitLift);
    double pillLength = landscape ? (divider.buttons.hidden ? 32 : 56) : 32;
    double barLength = divider.buttons.hidden ? 120 : 240;
    double x, y, viewWidth, viewHeight;
    if (landscape) {
        viewWidth = pillLength;
        viewHeight = barLength;
        x = split - pillLength * 0.5;
        y = screenSize.width * 0.5 - barLength * 0.5;
    } else {
        viewWidth = barLength;
        viewHeight = 32;
        x = screenSize.width * 0.5 - barLength * 0.5;
        y = split - 16;
    }
    CGRect frame = CGRectApplyAffineTransform(
        CGRectMake(x, y, viewWidth, viewHeight), gsOrientationTransform(gsOrientation));
    frame = gsConvertRectToWindow(frame, divider.window);
    divider.window.bounds = CGRectMake(0, 0, frame.size.width, frame.size.height);
    divider.window.center =
        CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    divider.root.transform = CGAffineTransformIdentity;
    divider.root.bounds = CGRectMake(0, 0, viewWidth, viewHeight);
    divider.root.center =
        CGPointMake(frame.size.width * 0.5, frame.size.height * 0.5);
    CGAffineTransform transform = gsOrientationTransform(gsOrientation);
    divider.root.transform = CGAffineTransformMake(
        round(transform.a), round(transform.b), round(transform.c),
        round(transform.d), 0, 0);
    double pillWidth = landscape ? 5 : 56;
    double pillHeight = landscape ? 56 : 5;
    double lineX = landscape ? (pillLength - 8) * 0.5 : 0;
    double lineY = landscape ? 0 : 12;
    double lineWidth = landscape ? 8 : viewWidth;
    double lineHeight = landscape ? viewHeight : 8;
    divider.line.frame = CGRectMake(lineX, lineY, lineWidth, lineHeight);
    divider.pill.transform = CGAffineTransformIdentity;
    divider.pill.bounds = CGRectMake(0, 0, pillWidth, pillHeight);
    divider.pill.center = CGPointMake(viewWidth * 0.5, viewHeight * 0.5);
    if (!divider.pressed) {
        divider.pill.transform = CGAffineTransformIdentity;
    } else if (landscape) {
        divider.pill.transform = CGAffineTransformMakeScale(1.3, 1.25);
    } else {
        divider.pill.transform = CGAffineTransformMakeScale(1.25, 1.3);
    }
    if ([divider.buttons isKindOfClass:[UIStackView class]]) {
        UIStackView *buttons = (UIStackView *)divider.buttons;
        buttons.axis = landscape ? UILayoutConstraintAxisVertical
                                 : UILayoutConstraintAxisHorizontal;
        UIButton *swapButton = buttons.arrangedSubviews[1];
        // 0.8.8：这里以前每次布局都给中间那颗塞一个双箭头图标，结果变成「图标 + 中文」并存；
        // 分隔条现在全部走文字（关闭 / 换位），这里只同步标题，不再设图。
        [swapButton setTitle:@"换位" forState:UIControlStateNormal];
        swapButton.accessibilityLabel = landscape ? @"左右互换" : @"上下互换";
    }
}

CGRect gsConvertRectToWindow(CGRect rect, UIWindow *window) {
    id fixedSpace = [[UIScreen mainScreen] performSelector:@selector(fixedCoordinateSpace)];
    id scene = [window performSelector:@selector(windowScene)];
    id space = scene == nil ? fixedSpace
                            : [scene performSelector:@selector(coordinateSpace)];
    return ((CGRect (*)(id, SEL, CGRect, id))objc_msgSend)(
        space, @selector(convertRect:fromCoordinateSpace:), rect, fixedSpace);
}


double gsEffectiveSplitRatio(double ratio, NSInteger mini, BOOL landscape) {
    if (mini == 0) return ratio;
    double length = gsFixedSize().height;
    double reserve = gsIslandSide(landscape) == mini ? 130 : 76;
    double split = mini == 1 ? reserve + 4 : length - reserve - 4;
    return split / length;
}

NSInteger gsIslandSide(BOOL landscape) {
    if (!landscape) return 1;
    if ((NSUInteger)(gsOrientation - 3) < 2) {
        gsIslandSideValue = gsComputeIslandSide(gsOrientation);
        return gsIslandSideValue;
    }
    NSInteger orientation = gsCurrentGeometry().orientation;
    if ((NSUInteger)(orientation - 3) < 2) {
        gsIslandSideValue = gsComputeIslandSide(orientation);
        return gsIslandSideValue;
    }
    return gsIslandSideValue;
}

NSInteger gsComputeIslandSide(NSInteger orientation) {
    if ((NSUInteger)(orientation - 3) > 1) return 1;
    CGSize screenSize = gsFixedSize();
    CGAffineTransform transform = gsOrientationTransform(orientation);
    double value = transform.ty + transform.d * screenSize.width * 0.5 +
                   transform.b * 0;
    return value < screenSize.height * 0.5 ? 1 : 2;
}

UIImage *gsSwapIcon(double size, BOOL landscape) {
    if (gsIconImageCache == nil) {
        gsIconImageCache = [NSMutableDictionary dictionary];
    }
    double roundedSize = MAX(6, round(size + size) * 0.5);
    NSString *key = [NSString stringWithFormat:@"%d-%.1f", landscape, roundedSize];
    UIImage *image = gsIconImageCache[key];
    if (image == nil) {
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc]
                initWithSize:CGSizeMake(roundedSize, roundedSize)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGContextScaleCTM(context.CGContext, roundedSize / 20, roundedSize / 20);
            UIBezierPath *path = [UIBezierPath bezierPath];
            [path moveToPoint:CGPointMake(7, 17)];
            [path addLineToPoint:CGPointMake(7, 3)];
            [path addLineToPoint:CGPointMake(2.5, 7.5)];
            [path moveToPoint:CGPointMake(13, 3)];
            [path addLineToPoint:CGPointMake(13, 17)];
            [path addLineToPoint:CGPointMake(17.5, 12.5)];
            if (landscape) {
                CGAffineTransform transform = CGAffineTransformConcat(
                    CGAffineTransformConcat(
                        CGAffineTransformMakeTranslation(-roundedSize * 0.5,
                                                         -roundedSize * 0.5),
                        CGAffineTransformMakeRotation(-M_PI_2)),
                    CGAffineTransformMakeTranslation(roundedSize * 0.5,
                                                     roundedSize * 0.5));
                [path applyTransform:transform];
            }
            path.lineWidth = 2.2;
            path.lineCapStyle = kCGLineCapRound;
            path.lineJoinStyle = kCGLineJoinRound;
            [[UIColor blackColor] setStroke];
            [path stroke];
        }];
        image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        gsIconImageCache[key] = image;
    }
    return gsIconImageCache[key];
}

CGRect gsSplitRectForRole(double ratio, NSInteger role) {
    BOOL landscape = (NSUInteger)(gsOrientation - 3) < 2;
    ratio = gsEffectiveSplitRatio(ratio, gsSplitMiniRole, landscape);
    CGSize screenSize = gsFixedSize();
    double width = landscape ? screenSize.height : screenSize.width;
    double height = landscape ? screenSize.width : screenSize.height;
    if (landscape) {
        double split = round(ratio * width);
        if (role == 1) {
            return CGRectMake(0, 0, split - 4, height);
        }
        return CGRectMake(split + 4, 0, width - split - 4, height);
    }
    double split = round(ratio * height);
    if (role == 1) {
        return CGRectMake(0, 0, width, split - 4);
    }
    return CGRectMake(0, split + 4, width, height - split - 4);
}

double gsDisplayCornerRadius(void) {
    if (gsCornerRadius <= 0) {
        id value = nil;
        @try {
            value = [[UIScreen mainScreen] valueForKey:@"_displayCornerRadius"];
        } @catch (NSException *exception) {
            value = nil;
        }
        double radius = [value doubleValue];
        gsCornerRadius = radius <= 0 ? 40 : radius;
    }
    return gsCornerRadius;
}

UIBezierPath *gsRoundedRectPath(CGRect rect, double topLeft, double topRight,
                                double bottomRight, double bottomLeft) {
    double limit = MIN(rect.size.width, rect.size.height) * 0.5;
    topLeft = MIN(topLeft, limit);
    topRight = MIN(topRight, limit);
    bottomRight = MIN(bottomRight, limit);
    bottomLeft = MIN(bottomLeft, limit);
    double minX = CGRectGetMinX(rect);
    double maxX = CGRectGetMaxX(rect);
    double minY = CGRectGetMinY(rect);
    double maxY = CGRectGetMaxY(rect);
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(minX + topLeft, minY)];
    [path addLineToPoint:CGPointMake(maxX - topRight, minY)];
    [path addArcWithCenter:CGPointMake(maxX - topRight, minY + topRight)
                    radius:topRight
                startAngle:-M_PI_2
                  endAngle:0
                 clockwise:YES];
    [path addLineToPoint:CGPointMake(maxX, maxY - bottomRight)];
    [path addArcWithCenter:CGPointMake(maxX - bottomRight, maxY - bottomRight)
                    radius:bottomRight
                startAngle:0
                  endAngle:M_PI_2
                 clockwise:YES];
    [path addLineToPoint:CGPointMake(minX + bottomLeft, maxY)];
    [path addArcWithCenter:CGPointMake(minX + bottomLeft, maxY - bottomLeft)
                    radius:bottomLeft
                startAngle:M_PI_2
                  endAngle:M_PI
                 clockwise:YES];
    [path addLineToPoint:CGPointMake(minX, minY + topLeft)];
    [path addArcWithCenter:CGPointMake(minX + topLeft, minY + topLeft)
                    radius:topLeft
                startAngle:M_PI
                  endAngle:M_PI * 1.5
                 clockwise:YES];
    [path closePath];
    return path;
}

void gsClearSceneBackground(_G573996df *item) {
    if (item.sceneView == nil) return;
    if (gsSceneBackgroundClass == Nil) {
        static const uint8_t cipher[30] = {
            82, 53, 250, 85, 58, 201, 145, 55, 233, 153, 50, 251, 131, 12, 248,
            153, 73, 211, 140, 88, 253, 189, 70, 236, 176, 90, 45, 167, 68, 3
        };
        gsSceneBackgroundClass = NSClassFromString(gsDecodeString(cipher, 30, 83, 13));
    }
    if (gsAppSceneBackgroundClass == Nil) {
        char buffer[33] = "SBApplicationSceneBackgroundView";
        gsAppSceneBackgroundClass = NSClassFromString([NSString stringWithUTF8String:buffer]);
        memset(buffer, 0, sizeof(buffer));
    }
    NSMutableArray *views = [NSMutableArray arrayWithObject:item.sceneView];
    for (NSUInteger index = 0; index < views.count; index++) {
        UIView *view = views[index];
        if (view.backgroundColor != nil &&
            ![view.backgroundColor isEqual:[UIColor clearColor]]) {
            view.backgroundColor = [UIColor clearColor];
        }
        if (gsSceneBackgroundClass == Nil || [view class] != gsSceneBackgroundClass) {
            [views addObjectsFromArray:view.subviews];
        } else {
            for (UIView *subview in view.subviews) {
                if (gsAppSceneBackgroundClass != Nil && [subview class] == gsAppSceneBackgroundClass &&
                    !subview.hidden) {
                    subview.hidden = YES;
                }
            }
        }
    }
}

UIColor *gsSplitCapColor(void) {
    if (gsDynamicBackgroundColor == nil) {
        gsDynamicBackgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
            return gsBarColor(traits);
        }];
    }
    return gsDynamicBackgroundColor;
}

void gsLayoutSplitItem(_G573996df *item) {
    if (item == gsHandOffItem) {
        return;
    }
    BOOL detached = NO;
    if (gsSplitGestureArmed == YES && item.sceneView.window != nil &&
        item.sceneView.superview != item.clip) {
        detached = YES;
    }
    if (!detached) {
        if (item.clip != nil && item.sceneView != nil &&
            item.sceneView.superview != item.clip) {
            [item.clip insertSubview:item.sceneView atIndex:0];
        }
    }
    CGRect rect = gsSplitRectForRole(gsSplitRatioCurrent, item.splitRole);
    if (gsSplitLift > 0 && (NSUInteger)(gsOrientation - 3) > 1) {
        rect.origin.y -= gsSplitLift;
    }
    CGRect windowFrame = CGRectApplyAffineTransform(rect, gsOrientationTransform(gsOrientation));
    windowFrame = gsConvertRectToWindow(windowFrame, item.window);
    item.scale = 1;
    item.look = 1;
    item.lift = 0;
    item.bump = CGPointZero;
    CGRect contentFrame = CGRectInset(windowFrame, -28, -28);
    item.window.bounds =
        CGRectMake(0, 0, contentFrame.size.width, contentFrame.size.height);
    item.window.center =
        CGPointMake(CGRectGetMidX(contentFrame), CGRectGetMidY(contentFrame));
    item.window.layer.shadowOpacity = 0;
    item.content.transform = CGAffineTransformIdentity;
    item.content.bounds = CGRectMake(0, 0, rect.size.width, rect.size.height);
    item.content.center =
        CGPointMake(windowFrame.size.width * 0.5 + 28,
                    windowFrame.size.height * 0.5 + 28);
    CGAffineTransform transform = gsOrientationTransform(gsOrientation);
    item.content.transform = CGAffineTransformMake(
        round(transform.a), round(transform.b), round(transform.c),
        round(transform.d), 0, 0);
    UIView *clipHost = detached ? item.clip : item.sceneView.superview;
    clipHost.frame = item.content.bounds;
    double cornerRadius = gsDisplayCornerRadius();
    BOOL landscape = (NSUInteger)(gsOrientation - 3) < 2;
    double firstRadius = item.splitRole == 1 ? cornerRadius : 26;
    double secondRadius = item.splitRole == 1 ? 26 : cornerRadius;
    UIBezierPath *clipPath = gsRoundedRectPath(
        item.clip.bounds, firstRadius,
        landscape ? secondRadius : firstRadius, secondRadius,
        landscape ? firstRadius : secondRadius);
    item.clip.layer.mask = nil;
    item.clip.layer.cornerRadius = 0;
    item.clip.clipsToBounds = NO;
    item.clip.backgroundColor = [UIColor clearColor];
    if (!detached) {
        CGSize screenSize = gsFixedSize();
        double sceneWidth = screenSize.width;
        double sceneHeight = screenSize.height;
        if ((NSUInteger)(item.orientation - 3) < 2) {
            sceneWidth = screenSize.height;
            sceneHeight = screenSize.width;
        }
        sceneWidth = MAX(rect.size.width, sceneWidth);
        sceneHeight = MAX(rect.size.height, sceneHeight);
        item.sceneView.transform = CGAffineTransformIdentity;
        item.sceneView.bounds = CGRectMake(0, 0, sceneWidth, sceneHeight);
        item.sceneView.center =
            CGPointMake(sceneWidth * 0.5, sceneHeight * 0.5);
    }
    gsClearSceneBackground(item);
    gsLayoutKeyboardHost(item);
    if (item.splitCaps == nil) {
        NSMutableArray *caps = [NSMutableArray array];
        for (NSInteger i = 0; i < 2; i++) {
            UIView *cap = [UIView new];
            cap.userInteractionEnabled = NO;
            cap.backgroundColor = gsSplitCapColor();
            [caps addObject:cap];
        }
        item.splitCaps = caps;
    }
    for (NSInteger index = 0; index < 2; index++) {
        UIView *cap = item.splitCaps[index];
        if (cap.superview != item.clip) {
            [item.clip addSubview:cap];
        }
        CGRect bounds = item.clip.bounds;
        BOOL first = index == 0;
        BOOL alignX = landscape ? item.splitRole == 1 : !first;
        BOOL alignY = landscape ? !first : item.splitRole == 1;
        double x = alignX ? bounds.size.width - 26 : 0;
        double y = alignY ? bounds.size.height - 26 : 0;
        cap.frame = CGRectMake(x, y, 26, 26);
        UIBezierPath *path =
            [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 26, 26)];
        [path appendPath:[UIBezierPath
                             bezierPathWithArcCenter:CGPointMake(alignX ? 0 : 26,
                                                                  alignY ? 0 : 26)
                                              radius:26
                                          startAngle:0
                                            endAngle:M_PI * 2
                                           clockwise:YES]];
        path.usesEvenOddFillRule = YES;
        CAShapeLayer *mask = [cap.layer.mask isKindOfClass:[CAShapeLayer class]]
                                 ? (CAShapeLayer *)cap.layer.mask
                                 : [CAShapeLayer layer];
        mask.frame = cap.bounds;
        mask.path = path.CGPath;
        mask.fillRule = kCAFillRuleEvenOdd;
        cap.layer.mask = mask;
        [item.clip bringSubviewToFront:cap];
    }
    for (UIView *chrome in item.chrome) {
        chrome.hidden = YES;
    }
    item.cover.hidden = YES;
    if (!item.controls.hidden) {
        gsSetControlsVisible(item, NO);
    }
    gsLayoutSplitMenu(item, rect.size.width, rect.size.height);
    if (item.splitCover != nil) {
        item.splitCover.frame = item.clip.bounds;
        CAShapeLayer *mask =
            [item.splitCover.layer.mask isKindOfClass:[CAShapeLayer class]]
                ? (CAShapeLayer *)item.splitCover.layer.mask
                : [CAShapeLayer layer];
        mask.frame = item.splitCover.bounds;
        mask.path = clipPath.CGPath;
        item.splitCover.layer.mask = mask;
        CGPoint center = gsSplitMenuCenter(item.splitCover.bounds.size.width,
                                   item.splitCover.bounds.size.height,
                                   item.splitRole, landscape);
        item.splitCover.subviews.firstObject.center = center;
        [item.clip bringSubviewToFront:item.splitCover];
        UIUserInterfaceStyle style =
            [UIScreen mainScreen].traitCollection.userInterfaceStyle;
        gsUpdateWashLayer(item.splitCover, item.splitCover.bounds, style == UIUserInterfaceStyleDark);
    }
    BOOL effect = gsIsSplitBundle(item);
    gsUpdateRing(item, rect.size, effect, effect);
    [item.content layoutIfNeeded];
    if (item.splitRole == 1 && (gsSplitGestureArmed & 1) == 0) {
        UIEdgeInsets insets = UIEdgeInsetsZero;
        double statusBarHeight = 0;
        UIEdgeInsets periphery = UIEdgeInsetsZero;
        BOOL cached = gsScreenInsets(&insets, &statusBarHeight, &periphery);
        double height = cached && statusBarHeight > 0 ? statusBarHeight : 54;
        gsMatchOpacity(CGRectMake(0, 0, rect.size.width, height), item.clip, nil);
    }
}

static char gsSplitMenuLayoutKey;

static void gsRefreshSplitMenuDots(_G573996df *item) {
    UIView *menu = item.splitMenu;
    NSInteger focusedRole = MAX(gsFocusedSplitRole, 1);
    CGColorRef grayColor = [UIColor systemGrayColor].CGColor;
    UIView *dotsButton = [menu viewWithTag:1];
    for (CALayer *layer in dotsButton.layer.sublayers) {
        if ([layer isKindOfClass:[CAShapeLayer class]]) {
            CAShapeLayer *dot = (CAShapeLayer *)layer;
            dot.fillColor = item.splitRole == focusedRole
                                ? grayColor
                                : [UIColor clearColor].CGColor;
            dot.strokeColor = grayColor;
        }
    }
}

void gsLayoutSplitMenu(_G573996df *item, double width, double height) {
    NSString *layoutSignature = nil;
    if (item.splitMenu) {
        layoutSignature = [NSString stringWithFormat:
            @"%@|%.3f|%.3f|%ld|%ld|%ld|%ld|%d|%ld", item.bundleId ?: @"",
            width, height, (long)item.splitRole, (long)gsFocusedSplitRole,
            (long)gsSplitMiniRole, (long)gsOrientation,
            gsIsLandscapeOnly(item) ? 1 : 0,
            (long)item.splitMenu.traitCollection.userInterfaceStyle];
        if (item.splitMenu.superview == item.content &&
            [objc_getAssociatedObject(item.splitMenu, &gsSplitMenuLayoutKey)
                isEqual:layoutSignature]) {
            item.splitMenu.hidden = NO;
            gsRefreshSplitMenuDots(item);
            return;
        }
    }
    if (item.splitMenu == nil) {
        UIView *menu = [_G6151d131 new];
        __weak _G573996df *weakItem = item;
        NSString *bundleId = item.bundleId;
        NSMutableArray *targets = [NSMutableArray array];
        id (^makeTarget)(id) = ^id(id block) {
            return gsMakeTarget(targets, weakItem, block);
        };
        UIButton *dotsButton = [UIButton buttonWithType:UIButtonTypeCustom];
        dotsButton.tag = 1;
        dotsButton.backgroundColor = [UIColor colorWithWhite:0 alpha:0.00392156862745098];
        dotsButton.bounds = CGRectMake(0, 0, 64, 26);
        dotsButton.layer.cornerRadius = 13;
        dotsButton.layer.cornerCurve = kCACornerCurveContinuous;
        [dotsButton addTarget:makeTarget(^(_G573996df *menuItem) {
            gsSplitMenuButtonHighlight(menuItem);
        }) action:@selector(fire:) forControlEvents:0x1f1];
        for (NSInteger i = -1; i < 2; i++) {
            CAShapeLayer *dot = [CAShapeLayer layer];
            dot.frame = CGRectMake(10.8 * i + 32 - 3.3, 9.7, 6.6, 6.6);
            dot.path = [UIBezierPath bezierPathWithOvalInRect:
                                         CGRectInset(dot.bounds, 0.75, 0.75)].CGPath;
            dot.lineWidth = 1.5;
            [dotsButton.layer addSublayer:dot];
        }
        [dotsButton addTarget:makeTarget(^(_G573996df *menuItem) {
            gsSplitMenuToggle(menuItem);
        }) action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
        _G61912705 *longPressTarget = [_G61912705 new];
        longPressTarget.block = (void (^)(void))^(UILongPressGestureRecognizer *gesture) {
            gsSplitItemDrag(weakItem, CGRectMake(0, 0, width, height), gesture);
        };
        [targets addObject:longPressTarget];
        UILongPressGestureRecognizer *longPress =
            [[UILongPressGestureRecognizer alloc] initWithTarget:longPressTarget
                                                          action:@selector(fire:)];
        longPress.minimumPressDuration = 0.35;
        [dotsButton addGestureRecognizer:longPress];
        [menu addSubview:dotsButton];

        UIView *toolbar = [UIView new];
        toolbar.tag = 2;
        toolbar.hidden = YES;
        toolbar.backgroundColor =
            [UIColor colorWithWhite:0 alpha:0.00392156862745098];
        toolbar.clipsToBounds = YES;
        UIVisualEffectView *toolbarBlur =
            [[UIVisualEffectView alloc]
                initWithEffect:[UIBlurEffect effectWithStyle:(UIBlurEffectStyle)9]];
        toolbarBlur.userInteractionEnabled = NO;
        toolbarBlur.tag = 99;
        UIView *toolbarTint = [UIView new];
        toolbarTint.userInteractionEnabled = NO;
        toolbarTint.backgroundColor =
            [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
                return gsSplitTrackColor(traits);
            }];
        toolbarTint.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [toolbarBlur.contentView addSubview:toolbarTint];
        [toolbar addSubview:toolbarBlur];
        UIButton *closeButton = gsSplitMenuButton(nil, @"关闭", makeTarget(^{
            // 0.8.11：这颗「关闭」跟分隔条那颗统一——上下分屏整体关掉（两半都收，回桌面），
            // 不再是“换别的应用”。
            if (gsSplitTopBundleId == nil || gsSplitBottomBundleId == nil ||
                gsSplitGestureArmed) return;
            NSString *topId = gsSplitTopBundleId;
            NSString *bottomId = gsSplitBottomBundleId;
            gsAnimateSplitClose(topId, ^{
                gsSplitFlashing = YES;
                gsTeardownSplit(NO);
                gsSplitFlashing = NO;
                gsCloseItemForBundle(topId);
                gsCloseItemForBundle(bottomId);
            });
        }));
        closeButton.tintColor =
            [UIColor colorWithRed:1 green:0.37 blue:0.34 alpha:1];
        [toolbar addSubview:closeButton];
        UIButton *fullscreenButton = gsSplitMenuButton(nil, @"全屏", makeTarget(^{
            // 0.8.38：交还系统前台开全屏
            gsOpenNativeFullscreen(bundleId);
        }));
        fullscreenButton.tintColor =
            [UIColor colorWithRed:0.16 green:0.79 blue:0.25 alpha:1];
        [toolbar addSubview:fullscreenButton];
        [toolbar addSubview:gsSplitMenuButton(nil, @"悬浮", makeTarget(^(_G573996df *menuItem) {
            gsSplitMenuSwap(menuItem);
        }))];
        UIButton *zoomButton = gsSplitMenuButton(nil, @"居中", makeTarget(^(_G573996df *menuItem) {
            gsSplitMenuFocus(menuItem);
        }));
        zoomButton.tag = 0x14;
        [toolbar addSubview:zoomButton];
        UIButton *rotateButton =
            gsSplitMenuButton(nil, @"横屏", makeTarget(^(_G573996df *menuItem) {
                gsSplitMenuOrientation(menuItem);
            }));
        rotateButton.tag = 0x15;
        [toolbar addSubview:rotateButton];
        [toolbar addSubview:gsSplitMenuButton(nil, @"菜单", makeTarget(^(_G573996df *menuItem) {
            gsSplitMenuRename(menuItem, menuItem.splitMenu.bounds.size);
        }))];
        [menu addSubview:toolbar];

        UIView *picker = [UIView new];
        picker.tag = 3;
        picker.hidden = YES;
        picker.clipsToBounds = YES;
        picker.layer.cornerRadius = 24;
        picker.layer.cornerCurve = kCACornerCurveContinuous;
        UIVisualEffectView *pickerBlur =
            [[UIVisualEffectView alloc]
                initWithEffect:[UIBlurEffect effectWithStyle:(UIBlurEffectStyle)9]];
        pickerBlur.tag = 99;
        [picker addSubview:pickerBlur];
        UILabel *title = [UILabel new];
        title.tag = 0x1e;
        title.text = @"替换 App";
        title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        title.textAlignment = NSTextAlignmentCenter;
        [picker addSubview:title];
        UIButton *cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
        cancelButton.tag = 0x1f;
        [cancelButton setTitle:@"取消" forState:UIControlStateNormal];
        cancelButton.titleLabel.font = [UIFont systemFontOfSize:16];
        [cancelButton addTarget:makeTarget(^(_G573996df *menuItem) {
            gsForwardTouchBlock(menuItem);
        }) action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
        [picker addSubview:cancelButton];
        if (gsKeyboardObserversOnce != -1) {
            gsRegisterKeyboardObserversOnce();
        }
        UISearchTextField *searchField = [UISearchTextField new];
        searchField.tag = 0x20;
        searchField.placeholder = @"搜索 App";
        searchField.returnKeyType = UIReturnKeySearch;
        searchField.autocorrectionType = UITextAutocorrectionTypeNo;
        searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
        [searchField addTarget:makeTarget(^(_G573996df *menuItem) {
            gsResignSplitMenuFieldBlock(menuItem);
        }) action:@selector(fire:) forControlEvents:UIControlEventEditingDidEndOnExit];
        [picker addSubview:searchField];
        UIScrollView *scrollView = [UIScrollView new];
        scrollView.tag = 0x21;
        scrollView.alwaysBounceVertical = YES;
        scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
        [picker addSubview:scrollView];
        [menu addSubview:picker];
        item.splitMenuTargets = targets;
        item.splitMenu = menu;
    }
    UIView *menu = item.splitMenu;
    if (menu.superview != item.content) {
        [item.content addSubview:menu];
    }
    [item.content bringSubviewToFront:menu];
    menu.frame = CGRectMake(0, 0, width, height);
    double top = item.splitRole == 1 && (NSUInteger)(gsOrientation - 3) > 1 ? 56 : 6;
    double centerX = gsSplitMiniRole == item.splitRole
                         ? gsSplitMenuCenter(width, height, item.splitRole,
                                     (NSUInteger)(gsOrientation - 3) < 2).x
                         : width * 0.5;
    [menu viewWithTag:1].center = CGPointMake(centerX, top + 13);
    UIView *toolbar = [menu viewWithTag:2];
    CGAffineTransform toolbarTransform = toolbar.transform;
    toolbar.transform = CGAffineTransformIdentity;
    NSMutableArray *toolbarButtons = [NSMutableArray array];
    for (UIView *subview in toolbar.subviews) {
        if (subview.tag != 99) {
            [toolbarButtons addObject:subview];
        }
    }
    double toolbarWidth = toolbarButtons.count * 38 + 16 +
                          (toolbarButtons.count == 0
                               ? 0
                               : (toolbarButtons.count - 1) * 4);
    toolbar.bounds = CGRectMake(0, 0, toolbarWidth, 38);
    toolbar.layer.cornerRadius = 19;
    [toolbar viewWithTag:99].frame = toolbar.bounds;
    UIView *toolbarTint =
        [toolbar viewWithTag:99].subviews.firstObject.subviews.firstObject;
    toolbarTint.frame = toolbar.bounds;
    for (NSUInteger i = 0; i < toolbarButtons.count; i++) {
        ((UIView *)toolbarButtons[i]).frame =
            CGRectMake(i * 42 + 8, 2, 38, 34);
    }
    toolbar.center = CGPointMake(centerX, top + (toolbarButtons.count ? 17 : 19));
    toolbar.transform = toolbarTransform;
    UIView *picker = [menu viewWithTag:3];
    if (picker != nil) {
        CGAffineTransform pickerTransform = picker.transform;
        picker.transform = CGAffineTransformIdentity;
        double pickerY = MAX(8, top - 4);
        double pickerWidth = MAX(100, width - 16);
        double pickerHeight = MAX(120, height - pickerY - 8);
        picker.frame = CGRectMake(8, pickerY, pickerWidth, pickerHeight);
        [picker viewWithTag:99].frame = picker.bounds;
        [picker viewWithTag:0x1e].frame =
            CGRectMake(70, 0, pickerWidth - 140, 48);
        [picker viewWithTag:0x1f].frame =
            CGRectMake(pickerWidth - 70, 0, 60, 48);
        double searchWidth = pickerWidth - 28;
        [picker viewWithTag:0x20].frame = CGRectMake(14, 48, searchWidth, 36);
        double oldScrollWidth = [picker viewWithTag:0x21].bounds.size.width;
        [picker viewWithTag:0x21].frame =
            CGRectMake(0, 92, pickerWidth, pickerHeight - 92);
        picker.transform = pickerTransform;
        if (!picker.hidden && fabs(oldScrollWidth - pickerWidth) > 1) {
            gsLayoutSplitMenuApps(item);
        }
    }
    menu.hidden = NO;
    gsRefreshSplitMenuDots(item);
    gsRefreshSplitMenuIcons(item);
    [menu viewWithTag:0x14].accessibilityLabel =
        gsSplitMiniRole != 0 ? @"还原" : @"放大";
    UIButton *rotateButton = (UIButton *)[menu viewWithTag:0x15];
    BOOL portrait = gsIsLandscapeOnly(item) != 0;
    // 0.8.2：这里以前每帧给横屏按钮补一个图标，结果就成了「图标 + 中文」两个同时出现。
    // 菜单条现在全部走文字，这里只同步标题，不再设图。
    [rotateButton setTitle:(portrait ? @"竖屏" : @"横屏") forState:UIControlStateNormal];
    rotateButton.accessibilityLabel = portrait ? @"切到竖屏" : @"切到横屏";
    if (!layoutSignature) {
        layoutSignature = [NSString stringWithFormat:
            @"%@|%.3f|%.3f|%ld|%ld|%ld|%ld|%d|%ld", item.bundleId ?: @"",
            width, height, (long)item.splitRole, (long)gsFocusedSplitRole,
            (long)gsSplitMiniRole, (long)gsOrientation,
            gsIsLandscapeOnly(item) ? 1 : 0,
            (long)menu.traitCollection.userInterfaceStyle];
    }
    objc_setAssociatedObject(menu, &gsSplitMenuLayoutKey, layoutSignature,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
}

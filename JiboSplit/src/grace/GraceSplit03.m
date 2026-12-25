#import "GraceSplit.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>


@interface NSObject (GSPrivate)
- (id)processState;
- (int)pid;
- (BOOL)isRunning;
- (void)updateSettingsWithBlock:(void (^)(id settings))block;
- (void)setForeground:(BOOL)foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
+ (id)defaultWorkspace;
- (BOOL)openApplicationWithBundleID:(NSString *)bundleId;
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (void)activateApplication:(id)app;
- (NSString *)identifier;
- (id)settings;
- (NSInteger)taskState;
- (NSInteger)visibility;
- (BOOL)isForeground;
- (UIEdgeInsets)safeAreaInsetsPortrait;
- (double)statusBarHeight;
- (double)defaultStatusBarHeightForOrientation:(NSInteger)orientation;
- (CGRect)frame;
- (UIEdgeInsets)peripheryInsets;
- (void)fire:(id)sender;
@end






static void gsShowKbModeList(NSInteger selected);

void gsReapDeadItems(void) {
    for (_G573996df *item in [gsItemsByBundle allValues]) {
        if (gsItemsByBundle[item.bundleId] != item) {
            continue;
        }
        id processState = [item.app processState];
        int pid = (int)[processState pid];
        if (pid > 0 && gsTouchBridgeHasBundle(item.bundleId) && pid != gsTouchPidForBundle(item.bundleId)) {
            gsRecordFloatPid(item.bundleId, pid);
        }
        if (![processState isRunning]) {
            if (item.splitRole == 0 || !gsSplitTopBundleId || !gsSplitBottomBundleId) {
                gsCloseItem(item, NO);
            } else if (gsSplitHostActive && !gsSplitGestureArmed) {
                BOOL alive = gsIsSwitcherVisible();
                NSString *key = gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId);
                if (!alive) {
                    gsSaveAndTeardownSplit();
                    id saved = gsSavedSplitGroup(key);
                    if (saved) {
                        gsOpenSplitPair(saved);
                    }
                } else {
                    gsLastSplitPairKey = key;
                    gsSaveAndTeardownSplit();
                }
            } else {
                gsLastSplitPairKey = [NSString stringWithFormat:@"%@|%@", gsSplitTopBundleId, gsSplitBottomBundleId];
                gsSaveAndTeardownSplit();
            }
        } else if (item.splitRole == 0 && gsAppIsForeground(item.bundleId)) {
            gsCloseItem(item, NO);
        }
    }
}

void gsSplitTick(void) {
    UIUserInterfaceStyle style = UIScreen.mainScreen.traitCollection.userInterfaceStyle;
    NSInteger styleValue = style == UIUserInterfaceStyleDark ? 2 : 1;
    if (styleValue != gsKeyboardStyleValue) {
        BOOL hadStyle = gsKeyboardStyleValue >= 0;
        gsKeyboardStyleValue = styleValue;
        if (hadStyle) {
            NSMutableArray *scenes = [NSMutableArray array];
            for (_G573996df *item in [gsItemsByBundle allValues]) {
                if (item.scene) {
                    [scenes addObject:item.scene];
                }
            }
            for (NSInteger role = 1; role < 3; role++) {
                _G573996df *item = gsSplitItem(role);
                if (item.splitCover) {
                    gsSetSplitCover(item, YES);
                }
            }
            for (id scene in scenes) {
                if ([scene respondsToSelector:@selector(updateSettingsWithBlock:)]) {
                    @try {
                        [scene updateSettingsWithBlock:^(id settings) {
                            gsApplyInterfaceStyle(settings);
                        }];
                    } @catch (NSException *exception) {
                    }
                }
            }
        }
    }
    double now = CACurrentMediaTime();
    if (now - gsSplitTickAt < 0.04) {
        goto layoutItems;
    }
    gsSplitTickAt = now;
    gsHandleLayoutState(nil);
    if (!gsSplitTopBundleId) {
        goto layoutItems;
    }
    {
        NSString *key = gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId);
        NSString *saved = gsSplitClipIdForPair(key);
        BOOL splitAlive = NO;
        if (!saved) {
            // 0.8.2：不再创建主屏幕「A | B」webclip 之后，这一支以前会把 gsSplitHostActive
            // 强行置 NO，于是下面「1.5 秒没宿主就收掉」的逻辑会在一两秒后把分屏自动拆掉
            //（表现：上下分屏过一会儿自己退出了）。没有剪辑时直接跳过这套判断，
            // 保持 gsSyncSplitWebClip 里标好的“已同步/存活”。
        } else if ([gsForegroundWebClipId() isEqualToString:saved]) {
            splitAlive = YES;
            if (!gsSplitHostActive) {
                gsSplitHostSynced = YES;
                gsSplitHostActive = YES;
                gsPendingSplitPairId = nil;
                gsHostRecoveryEstablished();
            }
        } else if (gsSplitHostActive) {
            gsSplitHostActive = NO;
        }
        gsUpdateStatusBarVisibility(NO);
        BOOL flagA = gsSwitcherTransitioning();
        BOOL flagB = gsIsSwitcherVisible();
        BOOL flagC = gsRetrySplitHostLaunch() || gsPendingSplitPair();
        BOOL anyAway = NO;
        for (NSInteger role = 1; role < 3; role++) {
            _G573996df *item = gsSplitItem(role);
            if (!item) {
                continue;
            }
            if (![[item.app processState] isRunning]) {
                continue;
            }
            BOOL known = gsAppIsForeground(item.bundleId);
            if (!known) {
                if (gsSplitAwaySince[role] == 0) {
                    gsSplitAwaySince[role] = now;
                }
            } else {
                gsSplitAwaySince[role] = 0;
                if (!item.splitAway && !flagC) {
                    if (!gsSplitGestureArmed && gsSplitTopBundleId) {
                        gsSplitGestureArmed = YES;
                        gsSetSplitWindowsVisible(NO);
                    }
                    gsShelveSplitItem(item);
                    goto nextRole;
                }
            }
            if ((!known && item.splitAway) && !flagA && now - gsSplitAwaySince[role] > 0.5 &&
                now - gsDeletedItemAt > 1.0) {
                item.splitAway = NO;
                gsRecordFloatPid(item.bundleId, (int)[[item.app processState] pid]);
                item.orientation = 1;
                gsApplyOrientation(item);
                gsUpdateSceneSettings(item);
                item.sceneView = gsMakeSceneView(item);
                if (item.clip && item.sceneView) {
                    [item.clip insertSubview:item.sceneView atIndex:0];
                }
                if (item.splitCover) {
                    item.sceneView.hidden = YES;
                }
                if (item.clip && item.splitShot && !item.splitCover) {
                    UIImageView *shot = [[UIImageView alloc] initWithImage:item.splitShot];
                    shot.userInteractionEnabled = NO;
                    shot.frame = CGRectMake(0, 0, item.splitShot.size.width, item.splitShot.size.height);
                    [item.clip insertSubview:shot aboveSubview:item.sceneView];
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400000000), dispatch_get_main_queue(), ^{
                        [UIView animateWithDuration:0.2 animations:^{
                            shot.alpha = 0;
                        } completion:^(BOOL finished) {
                            [shot removeFromSuperview];
                        }];
                    });
                }
                if (gsSplitGestureArmed) {
                    gsClearVisibleItemContainers();
                } else {
                    gsLayoutSplitItem(item);
                }
            }
        nextRole:
            anyAway = anyAway || item.splitAway;
            if (!gsSplitGestureArmed && !item.splitAway) {
                gsClearSceneBackground(item);
            }
        }
if (!gsSplitHostActive && !anyAway && !flagA) {
            if (flagC || gsOpeningSplitPair || flagB || gsSplitCardBundleId) {
                gsSplitAwayAt = 0;
            } else if (gsSplitAwayAt == 0) {
                gsSplitAwayAt = now;
            } else if (now - gsSplitAwayAt > 1.5) {
                gsSplitAwayAt = 0;
                gsSaveAndTeardownSplit();
                goto layoutItems;
            }
        } else {
            gsSplitAwayAt = 0;
        }
        {
            Class keyboardClass = NSClassFromString(gsRemoteKeyboardsClassName());
            id keyboards = nil;
            if ([keyboardClass respondsToSelector:@selector(sharedRemoteKeyboards)]) {
                keyboards = [keyboardClass performSelector:@selector(sharedRemoteKeyboards)];
            }
            NSString *focused = nil;
            @try {
                focused = [[keyboards valueForKey:@"focusedSceneIdentityStringOrIdentifier"] description];
            } @catch (NSException *exception) {
                focused = nil;
            }
            for (NSInteger role = 1; role < 3; role++) {
                _G573996df *item = gsSplitItem(role);
                NSString *identifier = [item.scene identifier];
                if (focused.length && identifier.length && [focused containsString:identifier] &&
                    gsFocusedSplitRole != role) {
                    if (gsFocusedSplitRole >= 1 && gsFocusedSplitRole == gsKeyboardClaimRole &&
                        role != gsKeyboardClaimRole) {
                        UIView *claimHost = gsFindSceneHost(gsSplitItem(gsKeyboardClaimRole).sceneView);
                        BOOL claimLive = claimHost && claimHost.window && !claimHost.hidden &&
                                         claimHost.bounds.size.width > 1.0 &&
                                         claimHost.bounds.size.height > 1.0;
                        BOOL kbVisible = gsKeyboardHeight(NULL);
                        if (claimLive && kbVisible) {
                            gsKeyboardClaimAt = now;
                        }
                        if (now - gsKeyboardClaimAt < 2.0 && (claimLive || kbVisible)) {
                            continue;
                        }
                    }
                    gsKeyboardLayoutDirty = YES;
                    gsFocusedSplitRole = role;
                    gsUpdateWindowLevels();
                    for (NSInteger other = 1; other < 3; other++) {
                        _G573996df *otherItem = gsSplitItem(other);
                        if (otherItem.splitMenu) {
                            gsLayoutSplitMenu(otherItem, otherItem.splitMenu.bounds.size.width, otherItem.splitMenu.bounds.size.height);
                        }
                    }
                }
            }
        }
        gsPublishKeyboardOrientation();
        if (gsSplitGestureArmed) {
            gsPublishKeyboardRadius(0);
        }
        gsPublishCompactKeyboardState(YES);
        double kbHeight = 0;
        BOOL kbShown = NO;
        if (!gsSplitGestureArmed) {
            UIView *focusedHost = gsFocusedSplitRole >= 1
                ? gsFindSceneHost(gsSplitItem(gsFocusedSplitRole).sceneView) : nil;
            BOOL focusedLive = focusedHost && focusedHost.window && !focusedHost.hidden &&
                               focusedHost.bounds.size.width > 1.0 &&
                               focusedHost.bounds.size.height > 1.0;
            if (!focusedLive) {
                for (NSInteger role = 1; role < 3; role++) {
                    if (role == gsFocusedSplitRole) {
                        continue;
                    }
                    _G573996df *item = gsSplitItem(role);
                    UIView *host = item.sceneView ? gsFindSceneHost(item.sceneView) : nil;
                    if (host && host.window && !host.hidden &&
                        host.bounds.size.width > 1.0 && host.bounds.size.height > 1.0 &&
                        gsKeyboardHeight(NULL)) {
                        gsFocusedSplitRole = role;
                        gsKeyboardClaimRole = role;
                        gsKeyboardClaimAt = now;
                        gsKeyboardLayoutDirty = YES;
                        gsUpdateWindowLevels();
                        break;
                    }
                }
            }
        }
        if (!gsSplitGestureArmed && gsFocusedSplitRole >= 1 && gsKeyboardHeight(&kbHeight)) {
            _G573996df *item = gsSplitItem(gsFocusedSplitRole);
            UIView *host = gsFindSceneHost(item.sceneView);
            BOOL present = host != nil;
            if (gsSplitEnabled != present) {
                gsSplitEnabled = present;
                gsKeyboardLayoutDirty = present;
                if (present) {
                    gsEnsureKeyboardWindow();
                    kbShown = YES;
                } else {
                    gsHideKbModeList();
                    gsKeyboardWindow.hidden = YES;
                    kbShown = NO;
                }
                gsKeyboardWindow.alpha = 0;
                gsUpdateWindowLevels();
            } else {
                kbShown = present;
            }
        } else if (gsSplitEnabled) {
            gsSplitEnabled = NO;
            gsKeyboardLayoutDirty = NO;
            gsHideKbModeList();
            gsKeyboardWindow.hidden = YES;
            gsKeyboardWindow.alpha = 0;
            gsUpdateWindowLevels();
        }
        uint64_t pidState = 0;
        if (gsSplitTopBundleId && !gsSplitGestureArmed) {
            int pid1 = (int)[[gsSplitItem(1).app processState] pid];
            int pid2 = (int)[[gsSplitItem(2).app processState] pid];
            pidState = ((uint64_t)(uint32_t)MAX(pid1, 0) << 32) | (uint32_t)MAX(pid2, 0);
        }
        if (gsKbNoAvoidToken < 0) {
            notify_register_check("com.zer0.gracesplit.kbnoavoid", &gsKbNoAvoidToken);
        }
        if (gsKbNoAvoidToken >= 0 && pidState != gsKbNoAvoidState) {
            gsKbNoAvoidState = pidState;
            notify_set_state(gsKbNoAvoidToken, pidState);
            notify_post("com.zer0.gracesplit.kbnoavoid");
        }
        double lift = 0;
        if (kbShown && gsFocusedSplitRole == 2 && (NSUInteger)(gsOrientation - 3) > 1) {
            NSInteger index = gsSplitSlotIndex(2);
            CGRect rect = gsSplitSavedFrames[index];
            UIView *host = gsFindSceneHost(gsSplitItem(2).sceneView);
            if (host) {
                CGAffineTransform transform = gsNormalizedTransform(host);
                CGRect frame = gsKeyboardHostFrame(kbHeight, host, transform);
                if (frame.size.width > 1.0) {
                    CGSize screen = gsFixedSize();
                    double dimension = (NSUInteger)(gsOrientation - 3) < 2 ? screen.height : screen.width;
                    kbHeight = frame.size.height * MIN(1.0, dimension / frame.size.width);
                }
            }
            if (CGRectIsNull(rect) || gsSplitDocked[gsSplitSlotIndex(2)]) {
                kbHeight -= 20.0;
                if (kbHeight >= 0) {
                    lift = kbHeight;
                    if (lift > 0) {
                        lift = MIN(lift, gsSplitRectForRole(gsSplitRatioCurrent, 2).origin.y);
                    }
                }
            }
        }
        if (fabs(lift - gsSplitLift) > 0.5) {
            gsSplitLift = lift;
            [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                gsLayoutSplitWindows();
            } completion:nil];
        }
        if (gsSplitTopBundleId && !gsSplitGestureArmed) {
            for (NSInteger role = 1; role < 3; role++) {
                _G573996df *item = gsSplitItem(role);
                if (!item.scene || role == gsSplitMiniRole) {
                    continue;
                }
                if (gsSplitOrientationForItem(item) == item.orientation) {
                    NSString *identifier = [item.scene identifier];
                    NSInteger asked = gsDeviceOrientationForItem(item);
                    if (identifier && [gsSceneDeviceOrientations[identifier] integerValue] != asked) {
                        gsApplyOrientation(item);
                    }
                } else {
                    gsSetSplitCover(item, YES);
                    gsUpdateSceneSettings(item);
                    gsLayoutSplitItem(item);
                    __weak _G573996df *weakItem = item;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500000000), dispatch_get_main_queue(), ^{
                        _G573996df *strongItem = weakItem;
                        if (strongItem.splitRole != 0 && strongItem.splitRole != gsSplitMiniRole) {
                            gsSetSplitCover(strongItem, NO);
                        }
                    });
                }
            }
        }
        for (NSInteger role = 1; role < 3; role++) {
            gsLayoutKeyboardHost(gsSplitItem(role));
        }
        if (!gsSplitHostSynced) {
            if (now - gsSplitHostSyncAt > 5.0 && !gsSplitGestureArmed && now - gsSplitSyncAt > 30.0) {
                gsSplitSyncAt = now;
            }
        } else {
            if (splitAlive || (!flagB && !flagA)) {
                GSHostLayout host = gsCurrentGeometry();
                if (host.orientation != 0 && host.orientation != gsOrientation) {
                    if (!gsSplitGestureArmed && gsSplitTopBundleId) {
                        gsSplitGestureArmed = YES;
                        gsSetSplitWindowsVisible(NO);
                    }
                    gsOrientation = host.orientation;
                    gsSplitHostCheckAt = now;
                    for (NSInteger role = 1; role < 3; role++) {
                        _G573996df *item = gsSplitItem(role);
                        if (item && !item.splitAway) {
                            gsUpdateSceneSettings(item);
                        }
                    }
                    gsClearVisibleItemContainers();
                }
            }
            BOOL stale = NO;
            if (splitAlive && !anyAway && !flagB && now - gsSplitGestureTime > 0.7 &&
                now - gsSplitHostCheckAt > 0.6 && !flagA) {
                stale = YES;
                gsSplitHostSyncPending = YES;
            }
            if (!gsSplitHostSyncPending && !gsSplitGestureArmed && !flagB && now - gsSplitGestureTime > 0.7) {
                goto layoutItems;
            }
            BOOL visible = NO;
            if (stale) {
                id containers = gsValueForKeySafe(gsSwitcherController, @"visibleItemContainers");
                UIView *pageView = nil;
                if ([containers isKindOfClass:[NSDictionary class]]) {
                    NSString *key = gsSplitClipIdForPair(gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId)) ?: @"";
                    UIView *found = nil;
                    for (id value in [containers allValues]) {
                        if ([value isKindOfClass:[UIView class]] && [value window]) {
                            NSString *name = gsWebClipIdFromLayout(gsValueForKeySafe(value, @"appLayout"));
                            if ([name isEqualToString:key]) {
                                found = value;
                                break;
                            }
                        }
                    }
                    if (found) {
                        pageView = gsValueForKeySafe(found, @"_pageView");
                    }
                }
                if (![pageView isKindOfClass:[UIView class]] || !pageView.window) {
                    visible = YES;
                } else {
                    CGRect rect = [pageView convertRect:pageView.bounds toView:nil];
                    CGSize screen = gsFixedSize();
                    visible = screen.width * screen.height * 0.9 <= rect.size.width * rect.size.height;
                }
            }
            if (gsSplitTopBundleId && gsSplitGestureArmed != !visible) {
                gsSplitGestureArmed = !visible;
                gsSetSplitWindowsVisible(visible);
            }
        }
    }
layoutItems:
    for (_G573996df *item in [gsItemsByBundle allValues]) {
        if (!item.splitAway && item.window) {
            GSWindowLayout layout = gsWindowGeom(item.window);
            NSInteger hostSeen = item.hostSeen;
            NSInteger orientation = gsPickOrientation(item, layout.orientation);
            if (orientation != item.orientation || layout.orientation != hostSeen) {
                BOOL changed = orientation != item.orientation;
                item.orientation = orientation;
                if (changed) {
                    gsApplyOrientation(item);
                }
                [UIView animateWithDuration:0.35 delay:0 options:0 animations:^{
                    gsLayoutFloatWindow(item);
                    if (item.minimized) {
                        gsLayoutSidebar(YES);
                    }
                } completion:nil];
            }
        }
    }
    if (gsPanel.window && !gsPanel.window.hidden) {
        GSHostLayout host = gsCurrentGeometry();
        if (host.orientation != gsPanel.hostSeen) {
            [UIView animateWithDuration:0.35 delay:0 options:0 animations:^{
                gsLayoutSidebar(YES);
            } completion:nil];
        }
    }
}

void gsSetMinimized(NSString *bundleId, BOOL minimized, NSNumber *right, NSNumber *y) {
    _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
    UIWindow *window = item.window;
    if (!window || item.minimized == minimized) {
        return;
    }
    if (minimized) {
        if (item.splitRole != 0) {
            gsTeardownSplit(NO);
        }
        if (gsItemIsLocked(item) && gsBridgeState(bundleId) != 1) {
            dispatch_async(dispatch_get_global_queue(25, 0), ^{
                BOOL ok = gsPingTouchBridge(bundleId, NO);
                dispatch_async(dispatch_get_main_queue(), ^{
                    _G573996df *current = gsItemsByBundle[bundleId];
                    if (ok && current && !gsItemIsLocked(current)) {
                        gsSetMinimized(bundleId, YES, right, y);
                    } else if (current) {
                        gsShowUnsupportedItem(current);
                    }
                });
            });
            return;
        }
        if (gsItemIsLocked(item)) {
            gsShowUnsupportedItem(item);
            return;
        }
    }
    if (!item.controls.hidden) {
        gsSetControlsVisible(item, NO);
    }
    __weak _G573996df *weakItem = item;
    if (!minimized) {
        double size = 0;
        CGPoint point = gsPanelAnchorPoint(item, &size);
        item.minimized = NO;
        [window.layer removeAllAnimations];
        window.transform = CGAffineTransformIdentity;
        window.alpha = 1;
        gsLayoutFloatWindow(item);
        window.hidden = NO;
        gsRaiseItem(item);
        gsRefreshPanelCells();
        gsSetPanelExpanded(NO);
        CGPoint center = window.center;
        double scale = 0.06;
        if (size > 0 && item.content.bounds.size.width > 0) {
            scale = size / item.content.bounds.size.width;
        }
        window.transform = CGAffineTransformScale(
            CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y), scale, scale);
        window.alpha = size > 0 ? 1 : 0;
        [UIView animateWithDuration:0.34 delay:0 usingSpringWithDamping:0.88
            initialSpringVelocity:0 options:0 animations:^{
            window.transform = CGAffineTransformIdentity;
            window.alpha = 1;
        } completion:nil];
    } else {
        NSUInteger count = gsMinimizedItems().count;
        _G554d6b94 *bar = gsSidebar();
        if (!right) {
            if (count == 0) {
                bar.right = item.spot.x >= 0.5;
            }
        } else {
            bar.right = right.boolValue;
            bar.y = y.doubleValue;
        }
        item.minimized = YES;
        item.shelvedAt = ++gsShelveCounter;
        gsRefreshPanelCells();
        CGPoint point = gsPanelAnchorPoint(item, NULL);
        CGPoint center = window.center;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
            window.transform = CGAffineTransformScale(
                CGAffineTransformMakeTranslation(point.x - center.x, point.y - center.y), 0.06, 0.06);
            window.alpha = 0;
        } completion:^(BOOL finished) {
            _G573996df *strongItem = weakItem;
            if (strongItem.minimized && strongItem.window == window) {
                window.hidden = YES;
                window.transform = CGAffineTransformIdentity;
                window.alpha = 1;
                gsRefreshPanelCells();
                gsHaptic(NO);
                if (!gsPanel.expanded) {
                    [UIView animateWithDuration:0.12 animations:^{
                        gsSidebarFlashBar(gsPanel);
                    }];
                }
            }
        }];
    }
}

void gsCloseItemForBundle(NSString *bundleId) {
    _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
    if (item) {
        gsCloseItem(item, YES);
    }
}

void gsCloseItem(_G573996df *item, BOOL background) {
    gsCloseItemEx(item, background, YES);
}

// 0.8.40：全屏切系统前台时不能在这里截图（整屏 renderInContext 要一两百毫秒，
// 正好卡在用户点下去那一下）。saveShot=NO 就跳过截图。
void gsCloseItemEx(_G573996df *item, BOOL background, BOOL saveShot) {
    // 0.8.23：关之前先留一张截图，下次「全屏打开」这张直接铺满整屏，看起来就像已经开着
    if (saveShot && item.window && item.bundleId.length && !item.minimized) {
        @try {
            UIImage *shot = gsSnapshotItem(item);
            if (shot) gsSaveAppShot(item.bundleId, shot);
        } @catch (NSException *e) {
        }
    }
    if (item.bundleId.length && gsFullscreenBundle &&
        [gsFullscreenBundle isEqualToString:item.bundleId]) {
        gsFullscreenBundle = nil;
        if (gsHandOffItem == item) {
            gsHandOffItem = nil;
        }
    }
    if (item.splitRole != 0) {
        gsTeardownSplit(!gsSplitGestureArmed);
    }
    [gsItemsByBundle removeObjectForKey:item.bundleId];
    NSString *identifier = [item.scene identifier];
    if (identifier) {
        [gsSceneOrientations removeObjectForKey:identifier];
        [gsSceneSettingsValues removeObjectForKey:identifier];
    }
    gsRecordFloatPid(item.bundleId, 0);
    if ([item.underLock respondsToSelector:@selector(invalidate)]) {
        [item.underLock invalidate];
    }
    item.underLock = nil;
    gsInvalidateSceneView(item.sceneView);
    UIWindow *window = item.window;
    [UIView animateWithDuration:0.2 animations:^{
        window.alpha = 0;
        window.transform = CGAffineTransformMakeScale(0.85, 0.85);
    } completion:^(BOOL finished) {
        window.hidden = YES;
    }];
    if (background && item.scene && !gsAppIsForeground(item.bundleId)) {
        [item.scene updateSettingsWithBlock:^(id settings) {
            [settings setForeground:NO];
            if ([settings respondsToSelector:@selector(setBackgrounded:)]) {
                [settings setBackgrounded:YES];
            }
        }];
    }
    gsRefreshPanelCells();
    if (gsItemsByBundle.count == 0) {
        [gsReapTimer invalidate];
        gsReapTimer = nil;
        [gsSplitTickTimer invalidate];
        gsSplitTickTimer = nil;
    }
}

BOOL gsRecentlyClosed(NSString *bundleId) {
    if (!bundleId.length) {
        return NO;
    }
    @synchronized ([_G67543cb4 class]) {
        NSDate *date = gsClosedDates[bundleId];
        return date && date.timeIntervalSinceNow > -4.0;
    }
}

// 0.8.39：App 进程还在后台时，别再走 LaunchServices 整条启动链（LS→FB→起场景），
// 直接让 SpringBoard 把已有进程切到前台，省掉几百毫秒。
static BOOL gsActivateRunningApplication(NSString *bundleId) {
    if (!bundleId.length) return NO;
    @try {
        id controller = [NSClassFromString(gsApplicationControllerClassName()) sharedInstance];
        if (!controller) return NO;
        id app = [controller applicationWithBundleIdentifier:bundleId];
        if (!app) return NO;
        id ps = [app respondsToSelector:@selector(processState)] ? [app processState] : nil;
        int pid = (ps && [ps respondsToSelector:@selector(pid)]) ? (int)[ps pid] : 0;
        if (pid <= 1) return NO;
        char name2[15];
        const unsigned char bytes2[] = {0x36, 0x6e, 0xa6, 0xf3, 0xc2, 0x27, 0x61,
                                        0xa2, 0xef, 0x0b, 0x47, 0x9e, 0xdc, 0xf2};
        for (NSInteger i = 0; i < 14; i++) {
            name2[i] = (char)(bytes2[i] ^ (i * -0x39 + 0x65));
        }
        name2[14] = 0;
        NSString *className2 = [NSString stringWithUTF8String:name2];
        memset(name2, 0, 15);
        id manager = [NSClassFromString(className2) sharedInstance];
        if (manager && [manager respondsToSelector:@selector(activateApplication:)]) {
            [manager activateApplication:app];
            return YES;
        }
    } @catch (NSException *e) {
    }
    return NO;
}

// 0.8.41：只发 LS 请求、不做任何等待的打开方式。
// 真机日志实测：主线程上调 openApplicationWithBundleID: 会同步等 XPC，
// 点了「全屏」能堵 10 秒（0.8.38 10010ms、0.8.39 10008ms 都是它），
// 表现就是整屏卡住不动。这个函数必须在后台线程调用。
BOOL gsOpenApplicationQuick(NSString *bundleId) {
    if (!bundleId.length) return NO;
    char name[23];
    const unsigned char bytes[] = {0x5e, 0x8e, 0xe9, 0x03, 0x4e, 0x65, 0xbd, 0xfc, 0x0b, 0x41,
                                   0x69, 0xa4, 0xf8, 0x36, 0x43, 0x85, 0xa9, 0xfe, 0x28, 0x42,
                                   0x8d, 0xdc};
    for (NSInteger i = 0; i < 22; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x35 + 0x12));
    }
    name[22] = 0;
    BOOL opened = NO;
    @try {
        NSString *className = [NSString stringWithUTF8String:name];
        memset(name, 0, 23);
        id workspace = [NSClassFromString(className) defaultWorkspace];
        opened = [workspace respondsToSelector:@selector(openApplicationWithBundleID:)] &&
                 [workspace openApplicationWithBundleID:bundleId];
    } @catch (NSException *exception) {
    }
    return opened;
}

void gsOpenApplication(NSString *bundleId) {
    if (!bundleId.length) {
        return;
    }
    if (gsActivateRunningApplication(bundleId)) {
        gsLog(@"前台切换 %@（进程已在后台，直接激活）", bundleId);
        return;
    }
    char name[23];
    const unsigned char bytes[] = {0x5e, 0x8e, 0xe9, 0x03, 0x4e, 0x65, 0xbd, 0xfc, 0x0b, 0x41,
                                   0x69, 0xa4, 0xf8, 0x36, 0x43, 0x85, 0xa9, 0xfe, 0x28, 0x42,
                                   0x8d, 0xdc};
    for (NSInteger i = 0; i < 22; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x35 + 0x12));
    }
    name[22] = 0;
    BOOL opened = NO;
    @try {
        NSString *className = [NSString stringWithUTF8String:name];
        memset(name, 0, 23);
        id workspace = [NSClassFromString(className) defaultWorkspace];
        opened = [workspace respondsToSelector:@selector(openApplicationWithBundleID:)] &&
                 [workspace openApplicationWithBundleID:bundleId];
    } @catch (NSException *exception) {
    }
    if (!opened) {
        dispatch_async(dispatch_get_main_queue(), ^{
            id controller = [NSClassFromString(gsApplicationControllerClassName()) sharedInstance];
            id app = [controller applicationWithBundleIdentifier:bundleId];
            char name2[15];
            const unsigned char bytes2[] = {0x36, 0x6e, 0xa6, 0xf3, 0xc2, 0x27, 0x61,
                                            0xa2, 0xef, 0x0b, 0x47, 0x9e, 0xdc, 0xf2};
            for (NSInteger i = 0; i < 14; i++) {
                name2[i] = (char)(bytes2[i] ^ (i * -0x39 + 0x65));
            }
            name2[14] = 0;
            NSString *className2 = [NSString stringWithUTF8String:name2];
            memset(name2, 0, 15);
            id manager = [NSClassFromString(className2) sharedInstance];
            if (app && [manager respondsToSelector:@selector(activateApplication:)]) {
                [manager activateApplication:app];
            }
        });
    }
}

void gsCloseAndRelaunch(NSString *bundleId) {
    _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
    if (!item) {
        return;
    }
    @synchronized ([_G67543cb4 class]) {
        if (!gsClosedDates) {
            gsClosedDates = [NSMutableDictionary dictionary];
        }
        gsClosedDates[bundleId] = [NSDate date];
    }
    gsCloseItem(item, NO);
    // 别再排到后台队列（QOS 25）去等，直接在主线程下一轮就拉起，切全屏才不“卡一会”
    dispatch_async(dispatch_get_main_queue(), ^{
        gsOpenApplication(bundleId);
    });
}

static NSMutableDictionary *gsItemState(_G573996df *item) {
    id processState = [item.app processState];
    id settings = [item.scene settings];
    NSMutableDictionary *state = [NSMutableDictionary dictionary];
    state[@"task_state"] = @([processState taskState]);
    state[@"visibility"] = @([processState visibility]);
    state[@"process_foreground"] = @([processState isForeground]);
    state[@"scene_foreground"] = @([settings isForeground]);
    char name[10];
    const unsigned char bytes[] = {0xdd, 0x31, 0x72, 0xa8, 0xf6, 0x77, 0x9d, 0xca, 0x0b};
    for (NSInteger i = 0; i < 9; i++) {
        name[i] = (char)(bytes[i] ^ (i * -0x49 + 0xa8));
    }
    name[9] = 0;
    NSString *selectorName = [NSString stringWithUTF8String:name];
    memset(name, 0, 10);
    SEL selector = NSSelectorFromString(selectorName);
    if ([settings respondsToSelector:selector]) {
        state[@"under_lock"] = @(((BOOL (*)(id, SEL))objc_msgSend)(settings, selector));
    }
    state[@"ignore_lock"] = @(item.underLock != nil);
    state[@"bridge"] = @(gsBridgeState(item.bundleId));
    if ([settings respondsToSelector:@selector(safeAreaInsetsPortrait)]) {
        state[@"safe_portrait"] = NSStringFromUIEdgeInsets([settings safeAreaInsetsPortrait]);
    }
    if ([settings respondsToSelector:@selector(statusBarHeight)]) {
        state[@"status_bar"] = @([settings statusBarHeight]);
    }
    if ([settings respondsToSelector:@selector(defaultStatusBarHeightForOrientation:)]) {
        state[@"default_bar"] = @([settings defaultStatusBarHeightForOrientation:1]);
    }
    if ([settings respondsToSelector:@selector(frame)]) {
        state[@"scene_frame"] = NSStringFromCGRect([settings frame]);
    }
    if (gsFullInsetsFrom) {
        state[@"full_insets_from"] = gsFullInsetsFrom;
    }
    if ([settings respondsToSelector:@selector(peripheryInsets)]) {
        state[@"periphery"] = NSStringFromUIEdgeInsets([settings peripheryInsets]);
    }
    return state;
}

int gsItemInfo(NSString *bundleId, NSDictionary **info) {
    __block NSDictionary *result = nil;
    __block int pid = 0;
    int storedPid = gsTouchPidForBundle(bundleId);
    void (^block)(void) = ^{
        _G573996df *item = bundleId ? gsItemsByBundle[bundleId] : nil;
        if (!item) {
            result = @{@"window": @NO};
        } else {
            pid = (int)[[item.app processState] pid];
            result = @{
                @"window": [NSNumber numberWithInt:(item.window != nil)],
                @"live_pid": @(pid),
                @"minimized": @(item.minimized),
                @"scene": item.scene ? @YES : @NO,
                @"state": gsItemState(item),
            };
            if (pid > 0 && storedPid > 0 && pid != storedPid) {
                gsRecordFloatPid(bundleId, pid);
            }
        }
    };
    if ([NSThread isMainThread]) {
        block();
    } else {
        dispatch_sync(dispatch_get_main_queue(), block);
    }
    if (info) {
        NSMutableDictionary *copy = [result mutableCopy];
        copy[@"stored_pid"] = @(storedPid);
        *info = copy;
    }
    return pid;
}

NSArray *gsItemsSnapshot(void) {
    NSMutableArray *items = [NSMutableArray array];
    for (_G573996df *item in [gsItemsByBundle allValues]) {
        if (!item.window) {
            continue;
        }
        CGRect bounds = item.window.bounds;
        CGPoint center = item.window.center;
        CGRect frame = CGRectInset(CGRectMake(center.x - bounds.size.width * 0.5,
                                              center.y - bounds.size.height * 0.5,
                                              bounds.size.width, bounds.size.height), 28, 28);
        NSString *orientation = @"unknown";
        if (item.orientation >= 1 && item.orientation <= 4) {
            static NSString *const names[] = {@"portrait", @"portrait_upside_down",
                                              @"landscape_right", @"landscape_left"};
            orientation = names[item.orientation - 1];
        }
        NSString *split = item.splitRole == 1 ? @"top" : item.splitRole == 2 ? @"bottom" : @"";
        [items addObject:@{
            @"bundle_id": item.bundleId,
            @"pid": @((int)[[item.app processState] pid]),
            @"frame": @{
                @"x": @(frame.origin.x),
                @"y": @(center.y - bounds.size.height * 0.5),
                @"width": @(bounds.size.width),
                @"height": @(bounds.size.height),
            },
            @"scale": @(item.scale),
            @"orientation": orientation,
            @"minimized": @(item.minimized),
            @"split": split,
            @"state": gsItemState(item),
        }];
    }
    return items;
}

NSString *gsKeyboardHostClassName(void) {
    char name[25];
    const unsigned char bytes[] = {0x79, 0x78, 0x7d, 0x70, 0x27, 0x30, 0x32, 0x38, 0x3f, 0x17,
                                   0x08, 0x3f, 0x1b, 0xf8, 0xed, 0xfd, 0xde, 0xf2, 0xd7, 0xdf,
                                   0xe4, 0xd0, 0xa5, 0xb0};
    for (NSInteger i = 0; i < 24; i++) {
        name[i] = (char)(bytes[i] ^ (i * 7 + 0x26));
    }
    name[24] = 0;
    NSString *result = [NSString stringWithUTF8String:name];
    memset(name, 0, 25);
    return result;
}

static void gsKeyboardHostDidMoveToWindow(id self, SEL _cmd) {
    ((void (*)(id, SEL))gsOrigDidMoveToWindow)(self, _cmd);
    gsTrackSceneHost(self);
}

static void gsKeyboardHostLayoutSubviews(id self, SEL _cmd) {
    ((void (*)(id, SEL))gsOrigLayoutSubviews)(self, _cmd);
    gsTrackSceneHost(self);
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void gsInstallKeyboardHostHooks(void) {
    if (![[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        return;
    }
    Class cls = NSClassFromString(gsKeyboardHostClassName());
    if (!cls) {
        return;
    }
    struct {
        SEL selector;
        IMP implementation;
        IMP *original;
    } hooks[] = {
        {@selector(didMoveToWindow), (IMP)gsKeyboardHostDidMoveToWindow, &gsOrigDidMoveToWindow},
        {@selector(layoutSubviews), (IMP)gsKeyboardHostLayoutSubviews, &gsOrigLayoutSubviews},
    };
    for (NSInteger i = 0; i < 2; i++) {
        Method method = class_getInstanceMethod(cls, hooks[i].selector);
        Method superMethod = class_getInstanceMethod(class_getSuperclass(cls), hooks[i].selector);
        if (method == superMethod) {
            *hooks[i].original = method_getImplementation(superMethod);
            class_addMethod(cls, hooks[i].selector, hooks[i].implementation,
                            method_getTypeEncoding(superMethod));
        } else {
            *hooks[i].original = method_setImplementation(method, hooks[i].implementation);
        }
    }
}

_G573996df *gsSplitItem(NSInteger role) {
    NSString *bundleId = role == 1 ? gsSplitTopBundleId : role == 2 ? gsSplitBottomBundleId : nil;
    return bundleId ? gsItemsByBundle[bundleId] : nil;
}

void gsUpdateWindowLevels(void) {
    NSArray *items = [[gsItemsByBundle allValues] sortedArrayUsingComparator:^NSComparisonResult(
        _G573996df *a, _G573996df *b) {
        BOOL aShelved = gsItemIsLocked(a);
        BOOL bShelved = gsItemIsLocked(b);
        if (aShelved == bShelved) {
            if (a.raisedAt < b.raisedAt) {
                return NSOrderedAscending;
            }
            return a.raisedAt > b.raisedAt ? NSOrderedDescending : NSOrderedSame;
        }
        return aShelved ? NSOrderedDescending : NSOrderedAscending;
    }];
    NSUInteger index = 0;
    for (_G573996df *item in items) {
        if (!item.window) {
            continue;
        }
        double level;
        // 0.8.30：直接全屏的那扇窗要压到状态栏下面一层——
        // 压在上面会把系统状态栏整条盖掉（时间/电量看不见），
        // 顺带把短柄（层 1003）也盖住，人就没有出口了。
        if (item.splitRole == 0 && gsFullscreenBundle.length &&
            [item.bundleId isEqualToString:gsFullscreenBundle]) {
            if (item.window.windowLevel != UIWindowLevelStatusBar - 1.0)
                item.window.windowLevel = UIWindowLevelStatusBar - 1.0;
            index++;
            continue;
        }
        if (item.splitRole == 0) {
            level = UIWindowLevelStatusBar + 20.0 + 0.01 * index++;
        } else {
            double offset = gsSplitEnabled ? 1.5 : 0.1;
            if (item.splitRole != gsFocusedSplitRole) {
                offset = 0;
            }
            level = UIWindowLevelStatusBar - 2.0 + offset;
        }
        if (item.window.windowLevel != level) {
            item.window.windowLevel = level;
        }
    }
}

void gsLayoutKeyboardHost(_G573996df *item) {
    if (!item.sceneView) {
        return;
    }
    UIView *host = gsCachedSceneHost(item.sceneView);
    if (!host) {
        if (!gsKeyboardHeight(NULL)) {
            return;
        }
        host = gsFindSceneHost(item.sceneView);
        if (!host) {
            return;
        }
    }
    CGAffineTransform base = gsNormalizedTransform(host);
    CGAffineTransform transform = base;
    double kbHeight = 0;
    BOOL transformed = NO;
    BOOL kbFresh = NO;
    BOOL maskPath = YES;
    if (item.splitRole == gsFocusedSplitRole && !gsSplitGestureArmed && gsKeyboardHeight(&kbHeight)) {
        double stored = [gsKeyboardHeights[item.bundleId] doubleValue];
        BOOL recent = gsKeyboardLayoutDirty ||
                      (gsKeyboardLayoutAt <= gsKeyboardShownAt && CACurrentMediaTime() - gsKeyboardShownAt < 0.8);
        if (stored > 100.0 && recent) {
            kbHeight = stored;
            kbFresh = YES;
        }
        CGRect frame = gsKeyboardHostFrame(kbHeight, host, base);
        double width = frame.size.width;
        double height = frame.size.height;
        if (gsKeyboardHostWidth > 1.0 && height > 1.0 && gsKeyboardHostHeight > 1.0) {
            width = gsKeyboardHostWidth;
            height = gsKeyboardHostHeight;
        }
        if (width > 1.0 && height > 1.0) {
            gsKeyboardHostWidth = width;
            gsKeyboardHostHeight = height;
            gsSplitFrameStamp = width;
            CGRect rect = gsSplitFrameRect(width, height, item.splitRole);
            double scale = rect.size.width / width;
            UIView *superview = host.superview;
            CGPoint center = host.center;
            CGAffineTransform orient = gsOrientationTransform(gsOrientation);
            CGPoint point = CGPointApplyAffineTransform(
                CGPointMake(rect.origin.x, rect.size.width), orient);
            point = [superview convertPoint:point
                        fromCoordinateSpace:UIScreen.mainScreen.fixedCoordinateSpace];
            transform = CGAffineTransformConcat(
                CGAffineTransformConcat(base, CGAffineTransformMakeScale(scale, scale)),
                CGAffineTransformMakeTranslation(
                    point.x - center.x - (frame.origin.x - center.x) * scale,
                    point.y - center.y - (frame.origin.y - center.y) * scale));
            gsKeyboardToolbar = width > 600.0;
            gsKeyboardScale = scale;
            gsLayoutKeyboardWindow(rect);
            if (host.layer.mask) {
                host.layer.mask = nil;
            }
            gsPublishKeyboardRadius(14.0 / MAX(scale, 0.1));
            transformed = YES;
        }
        maskPath = NO;
    }
    if (maskPath) {
        if (host.layer.mask) {
            host.layer.mask = nil;
        }
        kbFresh = NO;
    }
    if (!CGAffineTransformEqualToTransform(host.transform, transform)) {
        host.transform = transform;
    }
    NSInteger role = item.splitRole;
    double now = CACurrentMediaTime();
    BOOL needsHide = kbFresh || !transformed || role != gsFocusedSplitRole;
    if (!needsHide && !gsKeyboardLayoutDirty) {
        gsKeyboardHeightValue = kbHeight;
        goto alphaByRole;
    }
    {
        BOOL flag = needsHide && !gsKeyboardLayoutDirty;
        if (role != gsFocusedSplitRole) {
            flag = YES;
        }
        if (transformed && !flag) {
            if (gsKeyboardHeightChangedAt == 0 || now - gsKeyboardHeightChangedAt > 2.0) {
                gsKeyboardHeightChangedAt = now;
            }
            if (host.alpha < 1.0) {
                host.alpha = 1;
            }
            if (fabs(kbHeight - gsKeyboardHeightSeen) > 0.5) {
                gsKeyboardHeightSeen = kbHeight;
                gsKeyboardHeightSeenAt = now;
            }
            if ((gsKeyboardHeightChangedAt - 0.5 < gsKeyboardLayoutAt && gsKeyboardShownAt < gsKeyboardLayoutAt &&
                 now - gsKeyboardHeightSeenAt >= 0.12) ||
                now - gsKeyboardHeightChangedAt >= 0.8) {
                gsKeyboardLayoutDirty = NO;
                gsKeyboardHeightChangedAt = 0;
                [UIView animateWithDuration:0.12 delay:0 options:2 animations:^{
                    gsKeyboardWindow.alpha = 1;
                } completion:nil];
            } else {
                if (gsKeyboardWindow.alpha > 0) {
                    gsKeyboardWindow.alpha = 0;
                }
                __weak _G573996df *weakItem = item;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30000000),
                               dispatch_get_main_queue(), ^{
                    _G573996df *strongItem = weakItem;
                    if (strongItem) {
                        gsLayoutKeyboardHost(strongItem);
                    }
                });
            }
            goto clips;
        }
        if (!flag) {
            if (role == gsFocusedSplitRole && gsKeyboardHeight(NULL)) {
                gsKeyboardLayoutDirty = NO;
                goto alphaByRole;
            }
            if (host.alpha > 0) {
                host.alpha = 0;
            }
            if (gsKeyboardWindow.alpha > 0) {
                gsKeyboardWindow.alpha = 0;
            }
            goto clips;
        }
    }
alphaByRole:
    if (role == gsFocusedSplitRole) {
        if (host.alpha < 1.0 && ![host.layer animationForKey:@"opacity"] &&
            now - gsKeyboardHeightSavedAt > 0.8) {
            host.alpha = 1;
        }
    } else if (host.alpha > 0) {
        host.alpha = 0;
    }
clips:
    if (!CGAffineTransformEqualToTransform(transform, base)) {
        for (UIView *view = host.superview; view && view != item.window; view = view.superview) {
            if (view.clipsToBounds) {
                view.clipsToBounds = NO;
            }
            if (view.layer.masksToBounds) {
                view.layer.masksToBounds = NO;
            }
        }
    }
}

static BOOL gsIsSpringBoard(void) {
    return [[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"];
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void gsRegisterKbWillShow(void) {
    if (!gsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbwillshow", &gsKbWillShowToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!gsSplitTopBundleId || gsSplitGestureArmed) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        for (NSInteger role = 1; role < 3; role++) {
            _G573996df *item = gsSplitItem(role);
            if (item && (int)[[item.app processState] pid] == (int)(state >> 16)) {
                if (gsFocusedSplitRole != role) {
                    gsFocusedSplitRole = role;
                    gsUpdateWindowLevels();
                }
                gsKeyboardShownAt = CACurrentMediaTime();
                gsKeyboardClaimRole = role;
                gsKeyboardClaimAt = gsKeyboardShownAt;
                gsKeyboardLayoutDirty = YES;
                gsKbRadiusState = -1;
                gsLayoutKeyboardHost(item);
                break;
            }
        }
    });
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void gsLoadKbHeights(void) {
    if (!gsIsSpringBoard()) {
        return;
    }
    id heights = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"HXSSplitKbHeights"];
    if ([heights isKindOfClass:[NSDictionary class]]) {
        gsKeyboardHeights = [heights mutableCopy];
    }
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void gsRegisterKbWillHide(void) {
    if (!gsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbwillhide", &gsKbWillHideToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!gsSplitTopBundleId || gsSplitGestureArmed) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        _G573996df *item = gsSplitItem(gsFocusedSplitRole);
        if (!item || (int)[[item.app processState] pid] != (int)(state >> 16)) {
            return;
        }
        if (gsKeyboardHeightValue > 100.0 && item.bundleId) {
            if (!gsKeyboardHeights) {
                gsKeyboardHeights = [NSMutableDictionary dictionary];
            }
            gsKeyboardHeights[item.bundleId] = @(gsKeyboardHeightValue);
            [[NSUserDefaults standardUserDefaults] setObject:gsKeyboardHeights
                                                      forKey:@"HXSSplitKbHeights"];
        }
        gsKeyboardHeightSavedAt = CACurrentMediaTime();
        [UIView animateWithDuration:0.1 delay:0 options:4 animations:^{
            gsKeyboardWindow.alpha = 0;
        } completion:nil];
    });
}

void gsHideKbModeList(void) {
    [[gsKeyboardRoot viewWithTag:30] removeFromSuperview];
}

static void gsShowKbModeList(NSInteger selected) {
    gsHideKbModeList();
    UIView *anchor = [gsKeyboardRoot viewWithTag:20];
    if (!anchor || anchor.hidden) {
        anchor = [gsKeyboardRoot viewWithTag:25];
    }
    char name[30];
    const unsigned char bytes[] = {0xac, 0x6f, 0x18, 0xe5, 0xd4, 0xb8, 0x68, 0x55, 0x13, 0xea,
                                   0xf2, 0x86, 0x65, 0x1b, 0xd1, 0xa6, 0x92, 0x46, 0x13, 0x12,
                                   0xc4, 0xa3, 0x76, 0x5e, 0x32, 0xe7, 0xdd, 0x97, 0x45};
    for (NSInteger i = 0; i < 29; i++) {
        name[i] = (char)(bytes[i] ^ (i * 0x2d - 7));
    }
    name[29] = 0;
    NSString *className = [NSString stringWithUTF8String:name];
    memset(name, 0, 30);
    Class controllerClass = NSClassFromString(className);
    char name2[26];
    const unsigned char bytes2[] = {0x45, 0x9b, 0xd1, 0x1f, 0x4f, 0x83, 0xed, 0x0f, 0x6e,
                                    0xae, 0xec, 0x18, 0x7d, 0xab, 0xe9, 0x0a, 0x69, 0xad,
                                    0xf4, 0x4f, 0x95, 0xdb, 0x18, 0x54, 0x9c};
    for (NSInteger i = 0; i < 25; i++) {
        name2[i] = (char)(bytes2[i] ^ (i * -0x43 + 0x36));
    }
    name2[25] = 0;
    NSString *selectorName = [NSString stringWithUTF8String:name2];
    memset(name2, 0, 26);
    id controller = nil;
    @try {
        if ([controllerClass respondsToSelector:NSSelectorFromString(selectorName)]) {
            controller = [controllerClass valueForKey:@"sharedInputModeController"];
        }
    } @catch (NSException *exception) {
        controller = nil;
    }
    id keyboards = (__bridge_transfer id)CFPreferencesCopyValue(
        CFSTR("AppleKeyboards"), kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
        kCFPreferencesAnyHost);
    if (![keyboards isKindOfClass:[NSArray class]]) {
        keyboards = nil;
    }
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *identifier in keyboards) {
        char name3[25];
        const unsigned char bytes3[] = {0xa1, 0x0b, 0xea, 0x68, 0xf3, 0x77, 0x19, 0x94,
                                        0x48, 0xea, 0x72, 0x0b, 0xba, 0x1b, 0x5e, 0x86,
                                        0x37, 0x71, 0x99, 0x44, 0x8e, 0xa7, 0x20, 0xba};
        for (NSInteger i = 0; i < 24; i++) {
            name3[i] = (char)(bytes3[i] ^ (i * -99 - 0x38));
        }
        name3[24] = 0;
        NSString *modeSelectorName = [NSString stringWithUTF8String:name3];
        memset(name3, 0, 25);
        SEL modeSelector = NSSelectorFromString(modeSelectorName);
        id mode = nil;
        if ([controller respondsToSelector:modeSelector]) {
            mode = ((id (*)(id, SEL, id))objc_msgSend)(controller, modeSelector, identifier);
        }
        NSString *displayName = nil;
        for (NSString *key in @[@"extendedDisplayName", @"displayName", @"identifier"]) {
            @try {
                id value = [mode valueForKey:key];
                if ([value isKindOfClass:[NSString class]] && [value length]) {
                    displayName = value;
                    break;
                }
            } @catch (NSException *exception) {
            }
        }
        if (!displayName.length || [displayName isEqualToString:identifier]) {
            NSString *base = [identifier stringByDeletingPathExtension];
            SEL selector = NSSelectorFromString(gsApplicationProxySelectorName());
            Class cls = NSClassFromString(gsLSApplicationProxyClassName());
            id info = nil;
            if ([cls respondsToSelector:selector]) {
                info = ((id (*)(id, SEL, id))objc_msgSend)(cls, selector, base);
            }
            NSString *localized = nil;
            @try {
                localized = [info valueForKey:@"localizedName"];
            } @catch (NSException *exception) {
                localized = nil;
            }
            displayName = localized.length ? localized : identifier;
        }
        [names addObject:displayName];
        if (names.count > 47) {
            break;
        }
    }
    if (!names.count) {
        return;
    }
    NSArray *titles = [@[@"键盘设置…"] arrayByAddingObjectsFromArray:names];
    UIVisualEffectView *panel = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    panel.tag = 30;
    panel.contentView.backgroundColor =
        [UIColor.secondarySystemBackgroundColor colorWithAlphaComponent:0.92];
    panel.layer.cornerRadius = 12;
    panel.clipsToBounds = YES;
    CGFloat x;
    CGFloat y;
    if (!anchor || anchor.hidden) {
        CGFloat margin = gsKeyboardToolbar ? 34 : 14;
        y = gsSplitFrame.size.height + margin - gsKeyboardScale * 52.0 - titles.count * 42.0;
        if (y <= margin) {
            y = margin;
        }
        x = 20;
    } else {
        x = CGRectGetMinX(anchor.frame) + 4;
        y = CGRectGetMaxY(anchor.frame) + 4;
    }
    panel.frame = CGRectMake(x, y, 210, titles.count * 42.0);
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.frame = CGRectMake(0, i * 42.0, 210, 42);
        button.backgroundColor = [UIColor colorWithWhite:0 alpha:1.0 / 255.0];
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        button.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
        BOOL current = i != 0 && (NSInteger)i - 1 == selected;
        [button setTitle:titles[i] forState:UIControlStateNormal];
        [button setTitleColor:current ? UIColor.whiteColor : UIColor.labelColor
                     forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:16
                                                   weight:current ? UIFontWeightSemibold
                                                                  : UIFontWeightRegular];
        if (current) {
            UIView *background = [[UIView alloc] initWithFrame:button.bounds];
            background.backgroundColor = UIColor.systemBlueColor;
            background.userInteractionEnabled = NO;
            [button insertSubview:background atIndex:0];
        }
        _G61912705 *action = [_G61912705 new];
        int index = (int)i + 15;
        BOOL first = i == 0;
        action.block = ^{
            gsKeyboardButtonAction(index, first, current);
        };
        objc_setAssociatedObject(button, &gsKeyboardTargetKey, action,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button addTarget:action action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
        [panel.contentView addSubview:button];
        if (i != 0) {
            UIView *separator = [[UIView alloc] initWithFrame:CGRectMake(
                16, i * 42.0, 194, 1.0 / UIScreen.mainScreen.scale)];
            separator.backgroundColor = UIColor.separatorColor;
            [panel.contentView addSubview:separator];
        }
    }
    [gsKeyboardRoot addSubview:panel];
    __weak UIVisualEffectView *weakPanel = panel;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8000000000), dispatch_get_main_queue(), ^{
        [weakPanel removeFromSuperview];
    });
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void gsRegisterKbModeList(void) {
    if (!gsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbmodelist", &gsKbModeListToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!gsSplitTopBundleId || gsSplitGestureArmed || !gsSplitEnabled) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        _G573996df *item = gsSplitItem(gsFocusedSplitRole);
        if (!item || (int)[[item.app processState] pid] != (int)(state >> 8)) {
            return;
        }
        if ([gsKeyboardRoot viewWithTag:30]) {
            gsHideKbModeList();
        } else if (CACurrentMediaTime() - gsSplitKeyboardDismissedAt > 0.5) {
            gsShowKbModeList((NSInteger)(state & 0xff) - 1);
        }
    });
}

// [整合] 停用参考实现的自安装入口，只保留引擎函数，避免加载期与他自己的手势/侧栏抢入口
__attribute__((unused)) static void gsRegisterKbDidShow(void) {
    if (!gsIsSpringBoard()) {
        return;
    }
    notify_register_dispatch("com.zer0.gracesplit.kbdidshow", &gsKbDidShowToken,
                             dispatch_get_main_queue(), ^(int token) {
        if (!gsSplitTopBundleId || gsSplitGestureArmed) {
            return;
        }
        uint64_t state = 0;
        notify_get_state(token, &state);
        _G573996df *item = gsSplitItem(gsFocusedSplitRole);
        if (!item || (int)[[item.app processState] pid] != (int)state) {
            return;
        }
        gsKeyboardLayoutAt = CACurrentMediaTime();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40000000), dispatch_get_main_queue(), ^{
            gsLayoutKeyboardHost(item);
        });
    });
}

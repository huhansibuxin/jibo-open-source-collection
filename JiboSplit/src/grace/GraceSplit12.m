#import "GraceSplit.h"
#import <arpa/inet.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <netinet/in.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <string.h>
#import <sys/socket.h>
#import <sys/utsname.h>
#import <time.h>
#import <unistd.h>




typedef BOOL (^GSIconActionHandler)(NSDictionary *context);




static NSString *gsDecodeString12(const unsigned char *cipher, NSUInteger length, int multiplier, int offset) {
    char buffer[64];
    for (NSUInteger i = 0; i < length; i++) {
        buffer[i] = (char)(((int)i * multiplier + offset) ^ cipher[i]);
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}

void gsRevealFloatWindow(double x, double y, NSString *bundleId, NSInteger retries) {
    if (retries < 1 || !gsAppIsForeground(bundleId)) {
        _G573996df *item = gsItemsByBundle[bundleId];
        if (!item) {
            BOOL hadCover = gsSnapshotSource != nil;
            if (hadCover) {
                if (!gsSplitLaunching) {
                    gsSplitLaunching = [NSMutableSet set];
                }
                [gsSplitLaunching addObject:bundleId];
            }
            NSUInteger token = gsSnapshotSeq;
            gsOpenFloatWindow(CGPointMake(x, y), bundleId, ^(id error) {
                [gsSplitLaunching removeObject:bundleId];
                _G573996df *revealed = gsItemsByBundle[bundleId];
                if (error) {
                    gsDismissSnapshot(YES);
                    gsShowToast(error, 0, 2);
                } else if (!revealed.window) {
                    gsDismissSnapshot(YES);
                } else {
                    UIWindow *coverWindow = gsSnapshotWindow;
                    UIView *shadow = [coverWindow viewWithTag:1];
                    if (hadCover && token == gsSnapshotSeq && shadow && !coverWindow.hidden) {
                        gsLayoutFloatWindow(revealed);
                        CGRect rect = [revealed.content convertRect:revealed.content.bounds toCoordinateSpace:coverWindow];
                        [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
                            shadow.frame = rect;
                        } completion:^(BOOL finished) {
                            revealed.window.transform = CGAffineTransformIdentity;
                            revealed.window.alpha = 1.0;
                            revealed.window.hidden = NO;
                            gsRaiseItem(revealed);
                            [shadow.layer removeAnimationForKey:@"hxsShadowIn"];
                            [CATransaction begin];
                            [CATransaction setDisableActions:YES];
                            shadow.layer.shadowOpacity = 0;
                            [CATransaction commit];
                            NSArray *chrome = revealed.chrome;
                            if (!revealed.dots) {
                                chrome = [chrome arrayByAddingObjectsFromArray:@[]];
                            } else {
                                chrome = [chrome arrayByAddingObjectsFromArray:@[revealed.dots]];
                            }
                            for (UIView *view in chrome) {
                                view.alpha = 0;
                            }
                            if (revealed.dots) {
                                NSUInteger seq = [objc_getAssociatedObject(revealed.dots, &gsDotsSeqKey) unsignedIntegerValue] + 1;
                                objc_setAssociatedObject(revealed.dots, &gsDotsSeqKey, @(seq), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                objc_setAssociatedObject(revealed.dots, &gsDotsOutKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                                [revealed.dots.layer removeAnimationForKey:@"hxsDotsOut"];
                                [revealed.dots.layer removeAnimationForKey:@"hxsDotsIn"];
                            }
                            CFTimeInterval start = CACurrentMediaTime();
                            NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.03 repeats:YES block:^(NSTimer *timer) {
                                id sceneView = revealed.sceneView;
                                SEL selectorA = NSSelectorFromString(gsDisplayModeName());
                                NSInteger valueA = -1;
                                if ([sceneView respondsToSelector:selectorA]) {
                                    valueA = ((NSInteger (*)(id, SEL))objc_msgSend)(sceneView, selectorA);
                                }
                                NSInteger valueB = valueA;
                                SEL selectorB = NSSelectorFromString(gsEffectiveDisplayModeName());
                                if ([sceneView respondsToSelector:selectorB]) {
                                    valueB = ((NSInteger (*)(id, SEL))objc_msgSend)(sceneView, selectorB);
                                }
                                CFTimeInterval elapsed = CACurrentMediaTime() - start;
                                if ((elapsed >= 0.12 && valueB == valueA) || elapsed >= 0.8) {
                                    [timer invalidate];
                                    [UIView animateWithDuration:0.15 animations:^{
                                        shadow.alpha = 0;
                                    } completion:^(BOOL finished) {
                                        gsDismissSnapshot(NO);
                                    }];
                                    [UIView animateWithDuration:0.25 delay:0.05 options:0 animations:^{
                                        for (UIView *view in chrome) {
                                            view.alpha = 1.0;
                                        }
                                    } completion:nil];
                                }
                            }];
                            [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
                        }];
                    } else {
                        revealed.window.hidden = NO;
                        revealed.window.alpha = 1.0;
                        gsDismissSnapshot(YES);
                    }
                }
            });
        } else {
            gsDismissSnapshot(YES);
        }
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            gsRevealFloatWindow(x, y, bundleId, retries - 1);
        });
    }
}

static id gsAdjustedTitleItems(id header, id items) {
    NSString *title = objc_getAssociatedObject(header, &gsHeaderTitleKey);
    NSString *expected = objc_getAssociatedObject(header, &gsHeaderClipIdKey);
    if (title.length && expected && [items isKindOfClass:[NSArray class]] && [items count]) {
        for (UIView *view = header; view; view = view.superview) {
            if ([view isKindOfClass:NSClassFromString(gsSwitcherContainerClassName())]) {
                NSString *bundleId = gsWebClipIdFromLayout(gsValueForKeySafe(view, @"appLayout"));
                if (![bundleId isEqualToString:expected]) {
                    break;
                }
                id first = [items firstObject];
                if (![first respondsToSelector:@selector(titleText)] || ![first respondsToSelector:@selector(copyWithZone:)]) {
                    break;
                }
                if ([items count] == 1 && [[first valueForKey:@"titleText"] isEqual:title]) {
                    break;
                }
                id copy = [first copy];
                [copy setValue:title forKey:@"titleText"];
                return @[copy];
            }
        }
    }
    return items;
}

void gsSetTitleItemsHook(id self, SEL _cmd, id items) {
    ((void (*)(id, SEL, id))gsOrigSetTitleItems)(self, _cmd, gsAdjustedTitleItems(self, items));
}

void gsSetTitleItemsAnimatedHook(id self, SEL _cmd, id items, BOOL animated) {
    ((void (*)(id, SEL, id, BOOL))gsOrigSetTitleItemsAnimated)(self, _cmd, gsAdjustedTitleItems(self, items), animated);
}

void gsDeletedDisplayItemHook(id self, SEL _cmd, id arg1, id arg2, id arg3, NSInteger arg4) {
    NSString *bundleId = gsWebClipIdFromLayout(arg3);
    NSString *key = gsSplitPairKeyForClipId(bundleId);
    ((void (*)(id, SEL, id, id, id, NSInteger))gsOrigDeletedDisplayItem)(self, _cmd, arg1, arg2, arg3, arg4);
    if (key) {
        _G1027eee4 *group = gsSavedSplitGroup(key);
        if (!group) {
            NSString *splitKey = gsPairKey(gsSplitTopBundleId, gsSplitBottomBundleId) ?: @"";
            if ([key isEqualToString:splitKey]) {
                gsCloseSplitPair();
            }
        } else {
            [gsSplitGroups removeObject:group];
            gsDeleteSplitPairFiles(group.top, group.bottom);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            gsRemoveSplitClip(key, 0);
        });
    }
}

id gsAnimationControllerHook(id self, SEL _cmd, id argument) {
    id context = gsValueForKeySafe(argument, @"applicationContext");
    id layoutState = gsValueForKeySafe(context, @"layoutState");
    gsHandleLayoutState(layoutState);
    @try {
        if (layoutState && gsSplitTopBundleId && gsSplitBottomBundleId && !gsOpeningSplitPair && !gsPendingSplitPair() && !gsExtractWebClipId(layoutState)) {
            BOOL shelveCandidate = NO;
            for (NSInteger role = 1; role < 3; role++) {
                _G573996df *item = gsSplitItem(role);
                id processState = item.app ? ((id (*)(id, SEL))objc_msgSend)(item.app, @selector(processState)) : nil;
                BOOL running = processState && ((BOOL (*)(id, SEL))objc_msgSend)(processState, @selector(isRunning));
                if (item && !item.splitAway && running && gsStringContainsWord(layoutState, item.bundleId)) {
                    shelveCandidate = YES;
                }
            }
            if (shelveCandidate && !gsHostRecoveryProtects()) {
            for (NSInteger role = 1; role < 3; role++) {
                _G573996df *item = gsSplitItem(role);
                id processState = item.app ? ((id (*)(id, SEL))objc_msgSend)(item.app, @selector(processState)) : nil;
                BOOL running = processState && ((BOOL (*)(id, SEL))objc_msgSend)(processState, @selector(isRunning));
                if (item && !item.splitAway && running && gsStringContainsWord(layoutState, item.bundleId)) {
                    if (!gsSplitGestureArmed && gsSplitTopBundleId) {
                        gsSplitGestureArmed = YES;
                        gsSetSplitWindowsVisible(NO);
                    }
                    gsDeletedItemAt = CACurrentMediaTime();
                    gsShelveSplitItem(item);
                }
            }
            }
        }
        if (gsSplitCardBundleId) {
            id elements = nil;
            if ([layoutState respondsToSelector:@selector(elements)]) {
                elements = ((id (*)(id, SEL))objc_msgSend)(layoutState, @selector(elements));
            }
            if ([elements isKindOfClass:[NSSet class]]) {
                elements = [elements allObjects];
            } else if (![elements isKindOfClass:[NSArray class]]) {
                elements = nil;
            }
            NSString *bundleId = nil;
            if ([elements count] == 1) {
                id uniqueIdentifier = nil;
                @try {
                    uniqueIdentifier = [[elements firstObject] valueForKey:@"uniqueIdentifier"];
                } @catch (NSException *exception) {
                    uniqueIdentifier = nil;
                }
                if ([uniqueIdentifier isKindOfClass:[NSString class]]) {
                    NSString *candidate = uniqueIdentifier;
                    if ([candidate hasPrefix:@"sceneID:"]) {
                        candidate = [candidate substringFromIndex:8];
                    }
                    id appController = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(gsApplicationControllerClassName()), @selector(sharedInstance));
                    while (candidate.length) {
                        id application = ((id (*)(id, SEL, id))objc_msgSend)(appController, @selector(applicationWithBundleIdentifier:), candidate);
                        if (application) {
                            bundleId = [candidate isEqualToString:@"com.apple.webapp"] ? nil : candidate;
                            break;
                        }
                        NSRange range = [candidate rangeOfString:@"-" options:NSBackwardsSearch];
                        if (range.location == NSNotFound) {
                            bundleId = nil;
                            break;
                        }
                        candidate = [candidate substringToIndex:range.location];
                    }
                }
            }
            if (bundleId && ![bundleId isEqualToString:gsSplitCardBundleId] && !gsIsWebAppSplit(bundleId) && !gsSplitCardSwitching && gsSplitCardShown == YES) {
                GSWindowLayout layout = gsWindowGeom(gsSplitCardWindow);
                if (layout.fields[0] < layout.fields[1]) {
                    gsSwitchSplitCardAnimated(gsSplitCardBundleId, bundleId);
                }
            }
        }
    } @catch (NSException *exception) {
    }
    return ((id (*)(id, SEL, id))gsOrigAnimationController)(self, _cmd, argument);
}

BOOL gsExecuteTransitionHook(id self, SEL _cmd, id arg1, __unsafe_unretained id arg2, id arg3) {
    id context = gsValueForKeySafe(arg1, @"applicationContext");
    @try {
        if (gsSplitSwapPendingId && CACurrentMediaTime() - gsSplitSwapTime < 3.0 && gsSplitSwapPendingId) {
            static const unsigned char entitiesCipher[] = {0x91, 0x43, 0x06, 0xd5, 0x95, 0x5c, 0xe3, 0xb1, 0x61, 0x24, 0xe0, 0x82, 0x77, 0x32, 0xf4, 0xb8, 0x65, 0x0d, 0xd2, 0x80, 0x58, 0x06, 0xd7, 0x86};
            SEL entitiesSelector = NSSelectorFromString(gsDecodeString12(entitiesCipher, 24, 0x43, -0x10));
            if ([context respondsToSelector:entitiesSelector]) {
                id entities = gsValueForKeySafe(context, @"applicationSceneEntities");
                if ([entities conformsToProtocol:@protocol(NSFastEnumeration)]) {
                    for (id entity in entities) {
                        static const unsigned char applicationCipher[] = {0xf7, 0x53, 0xc0, 0x51, 0xa3, 0x34, 0x85, 0x05, 0x97, 0xe4, 0x76};
                        SEL applicationSelector = NSSelectorFromString(gsDecodeString12(applicationCipher, 11, -0x73, 0x96));
                        id application = [entity respondsToSelector:applicationSelector] ? gsValueForKeySafe(entity, @"application") : nil;
                        NSString *bundleId = [application respondsToSelector:@selector(bundleIdentifier)] ? gsValueForKeySafe(application, @"bundleIdentifier") : nil;
                        if ([bundleId isEqual:gsSplitSwapPendingId]) {
                            static const unsigned char disabledCipher[] = {0x74, 0x53, 0x11, 0xd5, 0xad, 0x9b, 0x4c, 0x31, 0x0b, 0xc7, 0xb2, 0x62, 0x7f, 0x03, 0xea, 0xa9, 0x95, 0x4a, 0x30, 0xe0, 0x89};
                            SEL disabledSelector = NSSelectorFromString(gsDecodeString12(disabledCipher, 21, 0x2f, 7));
                            if ([context respondsToSelector:disabledSelector]) {
                                ((void (*)(id, SEL, BOOL))objc_msgSend)(context, disabledSelector, YES);
                            }
                            gsSplitSwapPendingId = nil;
                            break;
                        }
                    }
                }
            }
        }
    } @catch (NSException *exception) {
    }
    return ((BOOL (*)(id, SEL, id, __unsafe_unretained id, id))gsOrigExecuteTransition)(self, _cmd, arg1, arg2, arg3);
}

BOOL gsShouldAddBreadcrumbHook(id self, SEL _cmd, id arg1, id arg2, id arg3) {
    NSString *clipId = nil;
    @try {
        clipId = gsForegroundWebClipId();
    } @catch (NSException *exception) {
    }
    if (!clipId) {
        return ((BOOL (*)(id, SEL, id, id, id))gsOrigShouldAddBreadcrumb)(self, _cmd, arg1, arg2, arg3);
    }
    return NO;
}

BOOL gsIconModelHook(id self, SEL _cmd, id argument) {
    SEL selector = NSSelectorFromString(gsWebClipKeyName());
    @try {
        id webClip = [argument respondsToSelector:selector] ? gsValueForKeySafe(argument, @"webClip") : nil;
        id pageURL = webClip ? [webClip valueForKey:@"pageURL"] : nil;
        if ([pageURL isKindOfClass:[NSURL class]] && [[pageURL path] isEqualToString:@"/hxssplit"] && [[pageURL host] isEqualToString:@"127.0.0.1"]) {
            id identifier = [webClip valueForKey:@"identifier"];
            if (!gsSplitClipIsShown(identifier)) {
                return NO;
            }
        }
    } @catch (NSException *exception) {
    }
    return ((BOOL (*)(id, SEL, id))gsOrigIconModelMethod)(self, _cmd, argument);
}

void gsStartSplitClipTimer(void) {
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        if (gsPrefEnabled == YES) {
            NSDictionary *clips = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"hxsSplitClips"];
            if (clips.count) {
                @try {
                    gsHandleLayoutState(nil);
                } @catch (NSException *exception) {
                }
            }
        }
    }];
    timer.tolerance = 0.5;
}

void gsCleanStaleSplitClips(void) {
    @try {
        for (id clip in gsSwitcherAppLayouts()) {
            NSString *bundleId = gsWebClipIdFromLayout(clip);
            if (bundleId && ![gsForegroundWebClipId() isEqualToString:bundleId]) {
                NSString *path = [NSString stringWithFormat:@"/var/mobile/Library/WebClips/%@.webclip", bundleId];
                if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
                    gsDeleteAppLayout(clip);
                }
            }
        }
    } @catch (NSException *exception) {
    }
}

void gsCheckPendingSwap(void) {
    NSString *pending = gsBannerPendingItem;
    if (!pending || CACurrentMediaTime() - gsSwapWatchStartedAt > 5.0) {
        gsBannerPendingItem = nil;
        [gsBannerTimer invalidate];
        gsBannerTimer = nil;
    } else if (!gsIsSwitcherVisible() && !gsSwitcherTransitioning()) {
        NSString *current = gsForegroundBundleId();
        if (current && ![current isEqualToString:pending] && !gsIsWebAppSplit(current)) {
            gsBannerPendingItem = nil;
            [gsBannerTimer invalidate];
            gsBannerTimer = nil;
            BOOL flag = !gsPrefBannerOnTop;
            void (^swap)(void) = ^{
                gsSwitchSplitTo(pending, current, flag, 0);
            };
            _G573996df *item = gsItemsByBundle[pending];
            if (!item.window) {
                gsLaunchSplitPartner(pending, ^(id error) {
                    if (!error) {
                        swap();
                    }
                });
            } else {
                swap();
            }
        }
    }
}

void gsRestoreSplitIfNeeded(void) {
    if (!gsSplitTopBundleId || gsSplitGestureArmed) {
        return;
    }
    gsSwapSplitRoles(YES);
}

static void gsStartLocalServer(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return;
    }
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in address = {0};
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_port = htons(18094);
    address.sin_addr.s_addr = htonl(0x7f000001);
    if (bind(fd, (struct sockaddr *)&address, sizeof(address)) != 0 || listen(fd, 16) != 0) {
        close(fd);
        return;
    }
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    dispatch_queue_t queue = dispatch_get_global_queue(17, 0);
    gsLocalServerSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, queue);
    dispatch_source_set_event_handler(gsLocalServerSource, ^{
        int client;
        while ((client = accept(fd, NULL, NULL)) >= 0) {
            dispatch_async(dispatch_get_global_queue(17, 0), ^{
                fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK);
                struct timeval timeout = {2, 0};
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
                int one = 1;
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
                char buffer[4096];
                ssize_t received = recv(client, buffer, sizeof(buffer) - 1, 0);
                if (received >= 1) {
                    buffer[received] = 0;
                    NSData *body = [@"<!doctype html><meta name=viewport content=\"width=device-width,viewport-fit=cover\"><meta name=color-scheme content=\"light dark\"><style>html{background:#f2f2f7}@media(prefers-color-scheme:dark){html{background:#1c1c1e}}</style>" dataUsingEncoding:NSUTF8StringEncoding];
                    NSString *header = [NSString stringWithFormat:@"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %lu\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n", (unsigned long)body.length];
                    NSMutableData *response = [[header dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
                    [response appendData:body];
                    const char *bytes = response.bytes;
                    NSUInteger remaining = response.length;
                    while (remaining > 0) {
                        ssize_t sent = send(client, bytes, remaining, 0);
                        if (sent <= 0) {
                            break;
                        }
                        bytes += sent;
                        remaining -= sent;
                    }
                }
                close(client);
            });
        }
    });
    dispatch_resume(gsLocalServerSource);
    gsLocalServerStarted = YES;
}

static NSString *gsSetTypeSelectorName(void) {
    char name[9];
    memcpy(name, "setType:", 9);
    NSString *result = [NSString stringWithUTF8String:name];
    memset(name, 0, sizeof(name));
    return result;
}

static NSString *gsSetBundleIdentifierToLaunchSelectorName(void) {
    static const unsigned char cipher[] = {0x93, 0x48, 0x0e, 0x85, 0x61, 0x0f, 0xca, 0x97, 0x2d, 0xdc, 0x86, 0x4a, 0x12, 0xbd, 0x7f, 0x05, 0xd9, 0x98, 0x38, 0xc3, 0x8b, 0x7d, 0x1f, 0xbe, 0x76, 0x06, 0xda, 0xc5};
    return gsDecodeString12(cipher, 28, 'M', -0x20);
}

static NSString *gsInitWithSystemImageNameSelectorName(void) {
    static const unsigned char cipher[] = {0x59, 0x31, 0xe7, 0xc9, 0xbb, 0x72, 0x3e, 0x11, 0xfb, 0xae, 0x75, 0x41, 0x01, 0xfe, 0x8b, 0x9c, 0x41, 0x28, 0x1b, 0xe3, 0xbd, 0x66, 0x5f, 0x53};
    return gsDecodeString12(cipher, 24, '/', 0x30);
}

static NSString *gsSetIconSelectorName(void) {
    char name[9];
    memcpy(name, "setIcon:", 9);
    NSString *result = [NSString stringWithUTF8String:name];
    memset(name, 0, sizeof(name));
    return result;
}

static NSString *gsTypeSelectorName(void) {
    char name[5];
    memcpy(name, "type", 5);
    NSString *result = [NSString stringWithUTF8String:name];
    memset(name, 0, sizeof(name));
    return result;
}

id gsShortcutItemsHook(id self, SEL _cmd) {
    id result = ((id (*)(id, SEL))gsOrigShortcutItems)(self, _cmd);
    if (gsPrefEnabled != YES || gsPrefIconMenu != YES) {
        return result;
    }
    char iconName[5];
    memcpy(iconName, "icon", 5);
    SEL iconSelector = NSSelectorFromString([NSString stringWithUTF8String:iconName]);
    memset(iconName, 0, sizeof(iconName));
    id icon = [self respondsToSelector:iconSelector] ? ((id (*)(id, SEL))objc_msgSend)(self, iconSelector) : nil;
    static const unsigned char bundleCipher[] = {0x90, 0x42, 0x03, 0xd8, 0x9c, 0x55, 0x16, 0xcc, 0x90, 0x55, 0x15, 0xfe, 0x88, 0x50, 0x1b, 0xac, 0x64, 0x0b, 0xc7};
    SEL bundleSelector = NSSelectorFromString(gsDecodeString12(bundleCipher, 19, 'A', -0x0f));
    id bundleId = [icon respondsToSelector:bundleSelector] ? ((id (*)(id, SEL))objc_msgSend)(icon, bundleSelector) : nil;
    if (![bundleId isKindOfClass:[NSString class]] || ![bundleId length]) {
        return result;
    }
    static const unsigned char itemClassCipher[] = {0xa8, 0x98, 0xea, 0xd9, 0x07, 0x26, 0x59, 0x7d, 0x90, 0xb3, 0xc5, 0xf9, 0x00, 0x20, 0x7e, 0x64, 0x84, 0xb8, 0xdd, 0xeb, 0x12, 0x32, 0x6c, 0x70, 0x86, 0xaf};
    Class itemClass = NSClassFromString(gsDecodeString12(itemClassCipher, 26, -0x21, -5));
    static const unsigned char iconClassCipher[] = {0xc6, 0x46, 0x20, 0xa3, 0x21, 0xb0, 0x43, 0xf7, 0x6e, 0x1d, 0x9f, 0x33, 0xa6, 0x56, 0xf4, 0x7e, 0xea, 0x86, 0x17, 0xb1, 0x34, 0xc4, 0x4c, 0xf7, 0x8e, 0x18, 0xbe, 0x27, 0xe9, 0x5a, 0xfe, 0x70, 0x14, 0x90, 0x36, 0x8b, 0x52, 0xcf, 0x61};
    Class iconClass = NSClassFromString(gsDecodeString12(iconClassCipher, 39, 'o', 0x95));
    if (!itemClass) {
        return result;
    }
    NSMutableArray *items = [result isKindOfClass:[NSArray class]] ? [result mutableCopy] : [NSMutableArray array];
    NSArray *definitions = [NSArray arrayWithObjects:(id[]){
        [NSArray arrayWithObjects:(id[]){@"com.zer0.gracesplit.icon.float", @"浮窗打开", @"pip"} count:3],
        [NSArray arrayWithObjects:(id[]){@"com.zer0.gracesplit.icon.split", @"分屏打开", @"rectangle.split.2x1"} count:3],
    } count:2];
    for (NSArray *definition in definitions) {
        id item = [itemClass new];
        SEL setTypeSelector = NSSelectorFromString(gsSetTypeSelectorName());
        if ([item respondsToSelector:setTypeSelector]) {
            ((void (*)(id, SEL, id))objc_msgSend)(item, setTypeSelector, definition[0]);
            static const unsigned char titleCipher[] = {0x2d, 0xd0, 0x78, 0x2f, 0xd5, 0x72, 0x09, 0xd3, 0x7f, 0x17, 0xa1, 0x7f, 0x26, 0xa0, 0x54, 0x1b, 0xab, 0x1f};
            SEL setTitleSelector = NSSelectorFromString(gsDecodeString12(titleCipher, 18, 'W', 0x5e));
            ((void (*)(id, SEL, id))objc_msgSend)(item, setTitleSelector, definition[1]);
            SEL setBundleSelector = NSSelectorFromString(gsSetBundleIdentifierToLaunchSelectorName());
            if ([item respondsToSelector:setBundleSelector]) {
                ((void (*)(id, SEL, id))objc_msgSend)(item, setBundleSelector, bundleId);
            }
            SEL initIconSelector = NSSelectorFromString(gsInitWithSystemImageNameSelectorName());
            if ([iconClass instancesRespondToSelector:initIconSelector]) {
                id shortcutIcon = ((id (*)(id, SEL, id))objc_msgSend)([iconClass alloc], initIconSelector, definition[2]);
                if (shortcutIcon) {
                    SEL setIconSelector = NSSelectorFromString(gsSetIconSelectorName());
                    if ([item respondsToSelector:setIconSelector]) {
                        ((void (*)(id, SEL, id))objc_msgSend)(item, setIconSelector, shortcutIcon);
                    }
                }
            }
            [items addObject:item];
        }
    }
    return items;
}

static void gsHandleIconActionAtPoint(double x, double y, NSString *bundleId, NSInteger mode) {
    if (bundleId.length) {
        gsOpenAppAtPoint(CGPointMake(x, y), bundleId, 20, mode == 2, mode == 1);
    }
}

void gsShortcutLaunchHook(id self, SEL _cmd, id item, id bundleId, UIView *view) {
    SEL typeSelector = NSSelectorFromString(gsTypeSelectorName());
    id type = [item respondsToSelector:typeSelector] ? ((id (*)(id, SEL))objc_msgSend)(item, typeSelector) : nil;
    BOOL isFloat = [type isEqual:@"com.zer0.gracesplit.icon.float"];
    BOOL isSplit = [type isEqual:@"com.zer0.gracesplit.icon.split"];
    if (!isFloat && !isSplit) {
        ((void (*)(id, SEL, id, id, id))gsOrigShortcutLaunch)(self, _cmd, item, bundleId, view);
        return;
    }
    CGRect screenBounds = [UIScreen mainScreen].bounds;
    CGPoint point = CGPointMake(screenBounds.size.width * 0.5, screenBounds.size.height * 0.5);
    if ([view isKindOfClass:[UIView class]] && view.window) {
        CGPoint center = CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds));
        point = [view convertPoint:center toCoordinateSpace:view.window.screen.coordinateSpace];
    }
    if (![bundleId isKindOfClass:[NSString class]]) {
        bundleId = nil;
    }
    NSInteger mode = isSplit ? 1 : 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gsHandleIconActionAtPoint(point.x, point.y, bundleId, mode);
    });
}

static void gsDismissIconAskWindow(void) {
    GSIconAskWindow *window = gsIconAskWindow;
    if (!window) {
        return;
    }
    gsIconAskWindow = nil;
    [UIView animateWithDuration:0.15 animations:^{
        window.bubble.alpha = 0;
        window.bubble.transform = CGAffineTransformMakeScale(0.9, 0.9);
    } completion:^(BOOL finished) {
        window.hidden = YES;
    }];
}

static GSIconActionHandler gsIconActionHandler(NSInteger mode) {
    return ^BOOL(NSDictionary *context) {
        id bundleValue = context[@"bundleId"];
        NSString *bundleId = [bundleValue isKindOfClass:[NSString class]] ? bundleValue : nil;
        if (gsPrefEnabled != YES || !bundleId.length) {
            return NO;
        }
        CGRect screenBounds = [UIScreen mainScreen].bounds;
        CGPoint point = CGPointMake(screenBounds.size.width * 0.5, screenBounds.size.height * 0.5);
        id pointValue = context[@"point"];
        if ([pointValue isKindOfClass:[NSValue class]]) {
            point = [pointValue CGPointValue];
        }
        if (mode >= 0) {
            gsHandleIconActionAtPoint(point.x, point.y, bundleId, mode);
            return YES;
        }
        gsDismissIconAskWindow();
        id windowScene = ((id (*)(id, SEL))objc_msgSend)(gsSceneManager(), @selector(windowScene));
        GSIconAskWindow *window = gsWindowWithScene([GSIconAskWindow class], windowScene);
        window.frame = screenBounds;
        window.windowLevel = UIWindowLevelAlert + 20;
        window.backgroundColor = [UIColor clearColor];
        _G61912705 *tapTarget = [_G61912705 new];
        tapTarget.block = ^{
            gsDismissIconAskWindow();
        };
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:tapTarget action:@selector(fire:)];
        [window addGestureRecognizer:tap];
        objc_setAssociatedObject(window, @"com.zer0.gracesplit.icon.float", tapTarget, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSMutableArray *targets = [NSMutableArray array];
        NSArray *definitions = @[
            @[[UIColor colorWithRed:1.0 green:0.74 blue:0.18 alpha:1.0], @"minus", @"收起", @2],
            @[[UIColor colorWithRed:0.78 green:0.78 blue:0.8 alpha:1.0], @"pip", @"浮窗", @0],
            @[[UIColor colorWithRed:0.25 green:0.56 blue:1.0 alpha:1.0], @"rectangle.split.2x1", @"分屏", @1],
        ];
        UIStackView *stack = [UIStackView new];
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.spacing = 13;
        for (NSArray *definition in definitions) {
            _G61912705 *actionTarget = [_G61912705 new];
            NSInteger actionMode = [definition[3] integerValue];
            actionTarget.block = ^{
                gsDismissIconAskWindow();
                gsHandleIconActionAtPoint(point.x, point.y, bundleId, actionMode);
            };
            [targets addObject:actionTarget];
            UIView *button = gsCardMenuButton(40, definition[0], definition[1], definition[2], actionTarget);
            [button.widthAnchor constraintEqualToConstant:58].active = YES;
            [button.heightAnchor constraintEqualToConstant:58].active = YES;
            [stack addArrangedSubview:button];
        }
        objc_setAssociatedObject(stack, @"com.zer0.gracesplit.icon.split", targets, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIVisualEffectView *bubble = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:(UIBlurEffectStyle)8]];
        bubble.layer.cornerRadius = 35;
        bubble.clipsToBounds = YES;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [bubble.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.centerXAnchor constraintEqualToAnchor:bubble.contentView.centerXAnchor],
            [stack.centerYAnchor constraintEqualToAnchor:bubble.contentView.centerYAnchor],
        ]];
        CGFloat bubbleX = 12;
        if (12 <= point.x - 108) {
            bubbleX = point.x - 108;
        }
        CGFloat maxX = screenBounds.size.width - 216 - 12;
        if (maxX <= bubbleX) {
            bubbleX = maxX;
        }
        CGFloat bubbleY = point.y + 52;
        if (point.y - 122 >= 60) {
            bubbleY = point.y - 122;
        }
        bubble.frame = CGRectMake(bubbleX, bubbleY, 216, 70);
        bubble.alpha = 0;
        bubble.transform = CGAffineTransformMakeScale(0.9, 0.9);
        [window addSubview:bubble];
        window.bubble = bubble;
        window.hidden = NO;
        gsIconAskWindow = window;
        [UIView animateWithDuration:0.2 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0 options:0 animations:^{
            bubble.alpha = 1;
            bubble.transform = CGAffineTransformIdentity;
        } completion:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gsIconAskWindow == window) {
                gsDismissIconAskWindow();
            }
        });
        return YES;
    };
}

void gsRegisterIconActions(void) {
    void (*registerAction)(NSString *, NSString *, NSString *, NSString *, GSIconActionHandler) = dlsym(RTLD_DEFAULT, "GTRegisterAction");
    if (!registerAction) {
        return;
    }
    registerAction(@"com.zer0.gracesplit.float", @"浮窗打开", @"优雅分屏", @"pip", gsIconActionHandler(0));
    registerAction(@"com.zer0.gracesplit.split", @"分屏打开", @"优雅分屏", @"rectangle.split.2x1", gsIconActionHandler(1));
    registerAction(@"com.zer0.gracesplit.ask", @"浮窗或分屏（询问）", @"优雅分屏", @"questionmark.circle", gsIconActionHandler(-1));
}

void gsDetectBridgeOnce(void) {
    dispatch_once(&gsBridgeDetectOnce, ^{
        gsCheckBridgeSymbolBlock();
    });
}

void gsBuildGammaTableOnce(void) {
    dispatch_once(&gsGammaTableOnce, ^{
        gsBuildGammaTable();
    });
}

void gsStartLocalServerOnce(void) {
    dispatch_once(&gsLocalServerOnce, ^{
        gsStartLocalServer();
    });
}

void gsRegisterKeyboardObserversOnce(void) {
    dispatch_once(&gsKeyboardObserversOnce, ^{
        gsInstallKeyboardObservers();
    });
}

void gsEnsureLocalServerStarted(void) {
    dispatch_once(&gsLocalServerOnce, ^{
        gsStartLocalServer();
    });
}

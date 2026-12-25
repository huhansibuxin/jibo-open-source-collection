#import "GraceSplit.h"
// 0.8.43：这里要用到几个私有方法，声明一下让编译器放行（实现在系统里）。
@interface NSObject (JBHandoffPrivate)
+ (id)serviceWithDefaultShellEndpoint;
- (id)optionsWithDictionary:(id)dictionary;
- (void)openApplication:(id)application withOptions:(id)options completion:(id)completion;
- (void)updateSettingsWithBlock:(void (^)(id settings))block;
- (void)setForeground:(BOOL)foreground;
- (void)setBackgrounded:(BOOL)backgrounded;
+ (id)defaultWorkspace;
- (id)applicationProxyForIdentifier:(id)identifier;
- (id)infoDictionary;
@end

#import <Foundation/Foundation.h>
#import <stdarg.h>
#import <CoreFoundation/CoreFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>
#import <strings.h>


@interface NSObject (GSPrivate10)
- (void)setInterfaceOrientation:(NSInteger)orientation;
- (void)setDeviceOrientation:(NSInteger)orientation;
+ (id)optionsWithDictionary:(NSDictionary *)dictionary;
- (id)sceneIfExists;
- (id)newSceneViewWithReferenceSize:(CGSize)size
                 contentOrientation:(NSInteger)contentOrientation
               containerOrientation:(NSInteger)containerOrientation
                      hostRequester:(id)hostRequester;
- (id)newSceneViewWithReferenceSize:(CGSize)size
                        orientation:(NSInteger)orientation
                      hostRequester:(id)hostRequester;
- (void)setDisplayMode:(NSInteger)mode animationFactory:(id)factory completion:(id)completion;
+ (id)sharedInstance;
- (id)applicationWithBundleIdentifier:(NSString *)bundleId;
- (id)processState;
- (BOOL)isRunning;
@end

static NSString *gsDecodeString10(const uint8_t *bytes, NSUInteger length, int mul, int add) {
    char buffer[128];
    for (NSUInteger i = 0; i < length; i++) {
        buffer[i] = (char)(bytes[i] ^ (uint8_t)((int)i * mul + add));
    }
    buffer[length] = 0;
    NSString *result = [NSString stringWithUTF8String:buffer];
    memset(buffer, 0, length + 1);
    return result;
}

void gsApplySceneOrientation(id settings, NSInteger interfaceOrientation, NSInteger deviceOrientation) {
    if (interfaceOrientation != 0) {
        if ([settings respondsToSelector:@selector(setInterfaceOrientation:)]) {
            [settings setInterfaceOrientation:interfaceOrientation];
        }
        if ([settings respondsToSelector:@selector(setDeviceOrientation:)]) {
            [settings setDeviceOrientation:deviceOrientation ?: interfaceOrientation];
        }
    }
}

void gsSceneInterceptUpdate(id self, SEL _cmd, id scene, id settings) {
    ((void (*)(id, SEL, id, id))gsOrigSceneSettingsUpdate)(self, _cmd, scene, settings);
    NSString *identifier = [scene identifier] ?: @"";
    id value = gsSceneOrientations[identifier];
    if (value) {
        gsForegroundScene(settings);
        NSInteger interfaceOrientation = [value integerValue];
        identifier = [scene identifier] ?: @"";
        NSInteger deviceOrientation = [gsSceneDeviceOrientations[identifier] integerValue];
        gsApplySceneOrientation(settings, interfaceOrientation, deviceOrientation);
        identifier = [scene identifier] ?: @"";
        gsApplySceneValues(settings, gsSceneSettingsValues[identifier]);
    }
}

void gsSystemServiceHandleOpen(id self, SEL _cmd, id service, id request,
                               void (^completion)(id)) {
    NSString *bundleId = gsValueForKeySafe(request, @"bundleIdentifier");
    id clientProcess = gsValueForKeySafe(request, @"clientProcess");
    NSString *clientBundleId = gsValueForKeySafe(clientProcess, @"bundleIdentifier");
    _G573996df *item = clientBundleId.length ? gsItemsByBundle[clientBundleId] : nil;
    if (!item || !item.window || !bundleId.length ||
        [bundleId isEqualToString:clientBundleId] ||
        [bundleId containsString:@"ViewService"]) {
        ((void (*)(id, SEL, id, id, void (^)(id)))gsOrigSystemServiceHandleOpen)(self, _cmd, service, request, completion);
        return;
    }
    static const uint8_t trustedBytes[] = {138, 103, 127, 64, 111, 83, 92, 76, 36, 46, 105};
    SEL trustedSelector = NSSelectorFromString(gsDecodeString10(trustedBytes, 11, '\t', -7));
    if ([request respondsToSelector:trustedSelector]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(request, trustedSelector, YES);
    }
    BOOL suspended = ![bundleId isEqualToString:@"com.apple.springboard"] && !gsAppIsForeground(bundleId);
    id options = gsValueForKeySafe(request, @"options");
    id dictionary = gsValueForKeySafe(options, @"dictionary");
    id payload = dictionary[@"__PayloadURL"];
    NSString *payloadString = nil;
    if ([payload isKindOfClass:[NSURL class]]) {
        payloadString = [payload absoluteString];
    } else if ([payload isKindOfClass:[NSString class]]) {
        payloadString = payload;
    }
    (void)payloadString;
    if (!suspended) {
        ((void (*)(id, SEL, id, id, void (^)(id)))gsOrigSystemServiceHandleOpen)(self, _cmd, service, request, completion);
        return;
    }
    NSMutableDictionary *mutableDictionary =
        [dictionary isKindOfClass:[NSDictionary class]] ? [dictionary mutableCopy]
                                                         : [NSMutableDictionary dictionary];
    mutableDictionary[@"__ActivateSuspended"] = @YES;
    Class optionsClass = NSClassFromString(gsShellOptionsClassName());
    id newOptions = [optionsClass optionsWithDictionary:mutableDictionary];
    static const uint8_t optionsBytes[] = {172, 125, 37, 197, 179, 136, 92, 1, 201, 147, 35};
    SEL optionsSelector = NSSelectorFromString(gsDecodeString10(optionsBytes, 11, '9', -0x21));
    if (newOptions && [request respondsToSelector:optionsSelector]) {
        ((void (*)(id, SEL, id))objc_msgSend)(request, optionsSelector, newOptions);
    }
    BOOL record = gsIsSplitBundle(item) && gsItemsByBundle[bundleId] == nil;
    void (^recordBlock)(NSString *) = ^(NSString *error) {
        if (!error && record && gsItemsByBundle[bundleId]) {
            if (!gsSceneRecords) {
                gsSceneRecords = [NSMutableDictionary dictionary];
            }
            gsSceneRecords[bundleId] = @{@"from": clientBundleId, @"at": [NSDate date]};
        }
    };
    CGRect frame = item.window.frame;
    CGRect bounds = [UIScreen mainScreen].bounds;
    CGPoint spot = CGPointMake(CGRectGetMidX(frame) - bounds.size.width * 0.25,
                               CGRectGetMidY(frame) + 40.0);
    spot.x = MIN(MAX(spot.x, bounds.size.width * 0.3), bounds.size.width * 0.7);
    spot.y = MIN(MAX(spot.y, bounds.size.height * 0.3), bounds.size.height * 0.7);
    void (^wrappedCompletion)(id) = nil;
    if (completion) {
        wrappedCompletion = ^(id result) {
            if (completion) {
                completion(result);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                gsOpenFloatWindow(spot, bundleId, ^(NSString *error) {
                    recordBlock(error);
                });
            });
        };
    }
    ((void (*)(id, SEL, id, id, void (^)(id)))gsOrigSystemServiceHandleOpen)(self, _cmd, service, request,
                                                          wrappedCompletion);
    if (!completion) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1000000000), dispatch_get_main_queue(), ^{
            gsOpenFloatWindow(spot, bundleId, recordBlock);
        });
    }
}

BOOL gsStringContainsWord(id object, NSString *word) {
    if (!word.length) {
        return NO;
    }
    NSString *string = gsLayoutStateDescription(object);
    if (!gsBundleIdCharacterSet) {
        gsBundleIdCharacterSet = [NSCharacterSet characterSetWithCharactersInString:
                                        @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._"];
    }
    NSUInteger length = string.length;
    if (!length) {
        return NO;
    }
    NSUInteger location = 0;
    while (YES) {
        NSRange range = [string rangeOfString:word
                                      options:0
                                        range:NSMakeRange(location, length - location)];
        if (range.location == NSNotFound) {
            return NO;
        }
        location = range.location + range.length;
        if (string.length <= location) {
            return YES;
        }
        if (![gsBundleIdCharacterSet characterIsMember:[string characterAtIndex:location]]) {
            return YES;
        }
        length = string.length;
        if (length - location == 0) {
            return NO;
        }
    }
}

void gsWaitForScene(_G573996df *item, NSInteger retries, void (^done)(NSString *error)) {
    id scene = [item.handle sceneIfExists];
    if (scene) {
        item.scene = scene;
        done(nil);
        return;
    }
    if (item.launchError) {
        NSString *name = [item.app displayName] ?: item.bundleId;
        done([NSString stringWithFormat:@"%@ 打不开，系统拒绝启动（可能已不再可用或证书失效），先在主屏幕点开看看", name]);
        return;
    }
    if (retries > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250000000), dispatch_get_main_queue(), ^{
            gsWaitForScene(item, retries - 1, done);
        });
        return;
    }
    NSString *name = [item.app displayName] ?: item.bundleId;
    done([NSString stringWithFormat:@"%@ 暂时打不开，请先正常打开一次再试", name]);
}

void gsRecordLaunchError(_G573996df *item, id result, NSError *error) {
    (void)result;
    if (error) {
        NSString *message = error.localizedDescription ?: @"failed";
        __weak _G573996df *weakItem = item;
        dispatch_async(dispatch_get_main_queue(), ^{
            weakItem.launchError = message;
        });
    }
}

BOOL gsOrientationInMask(NSInteger orientation, NSUInteger mask) {
    if (orientation == 0) {
        return NO;
    }
    return (mask & (NSUInteger)(1 << (orientation & 0x1f))) != 0;
}


NSInteger gsDeviceOrientationForItem(_G573996df *item) {
    if (item.splitRole == 0) {
        return 0;
    }
    NSInteger orientation = gsOrientation;
    if ((NSUInteger)(orientation - 3) > 1) {
        orientation = 3;
    }
    if (!gsIsLandscapeOnly(item)) {
        orientation = 1;
    }
    return orientation;
}

void gsUpdateSceneOrientation(NSInteger orientation, NSInteger deviceOrientation, id settings) {
    gsForegroundScene(settings);
    gsApplySceneOrientation(settings, orientation, deviceOrientation);
}


UIView *gsMakeSceneView(_G573996df *item) {
    if (!gsSceneHostRequester) {
        gsSceneHostRequester = [_Gb1c15099 new];
    }
    id handle = item.handle;
    UIView *sceneView = nil;
    if ([handle respondsToSelector:@selector(newSceneViewWithReferenceSize:contentOrientation:containerOrientation:hostRequester:)]) {
        sceneView = [handle newSceneViewWithReferenceSize:gsFixedSize()
                                      contentOrientation:1
                                    containerOrientation:1
                                           hostRequester:gsSceneHostRequester];
    } else if ([handle respondsToSelector:@selector(newSceneViewWithReferenceSize:orientation:hostRequester:)]) {
        sceneView = [item.handle newSceneViewWithReferenceSize:gsFixedSize()
                                                   orientation:1
                                                 hostRequester:gsSceneHostRequester];
    }
    if (![sceneView respondsToSelector:@selector(setDisplayMode:animationFactory:completion:)]) {
        return nil;
    }
    [sceneView setDisplayMode:4 animationFactory:nil completion:nil];
    return sceneView;
}


void gsTouchDownItem(_G573996df *item) {
    if (item) {
        gsRaiseItem(item);
    }
}

void gsFocusBundle(NSString *bundleId) {
    gsCloseAndRelaunch(bundleId);
}

void gsCloseBundle(NSString *bundleId) {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MCPVScreenUserClosed"
                                                        object:bundleId];
    gsCloseItemForBundle(bundleId);
}

// 0.8.16：这里原来直接调 JBLog，那是 JiboPanel.m 里的 static 函数，别的文件用不了
// （隐式声明能编过，但链接期找不到符号，真机可能直接崩）。改成自带的小日志，
// 写同一个 trace.log，格式跟桌面侧一致。
void gsLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!msg.length) return;
    NSString *line = [NSString stringWithFormat:@"UI %@\n", msg];
    NSString *path = @"/var/mobile/Library/JiboSplit/trace.log";
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) {
            [fm createDirectoryAtPath:@"/var/mobile/Library/JiboSplit"
          withIntermediateDirectories:YES attributes:nil error:NULL];
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            return;
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) return;
        unsigned long long size = [fh seekToEndOfFile];
        if (size > 512 * 1024) {
            [fh closeFile];
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            return;
        }
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    } @catch (NSException *e) {
    }
}

// 0.8.17 核心：点「全屏」的这一刻，先把我们手上这块窗口一帧铺满整屏。
// 里面跑的就是那个 App 的真实画面（场景本来就是整屏尺寸，只是被缩到 0.4 显示），
// 所以铺满就是“瞬间全屏”，用户不会再看到小窗干等着、然后黑一下再等 App 弹出。
static void gsFillItemToScreen(_G573996df *item) {
    if (!item || !item.window || !item.sceneView) return;
    CGSize screen = gsFixedSize();
    BOOL landscape = (NSUInteger)(item.orientation - 3) < 2;
    CGSize sceneSize = landscape ? CGSizeMake(screen.height, screen.width) : screen;
    CGRect rect = CGRectMake(0, 0, screen.width, screen.height);
    CGRect windowFrame = CGRectApplyAffineTransform(rect, gsOrientationTransform(gsOrientation));
    windowFrame = gsConvertRectToWindow(windowFrame, item.window);
    item.scale = 1;
    item.look = 1;
    item.lift = 0;
    item.bump = CGPointZero;
    CGRect contentFrame = CGRectInset(windowFrame, -28, -28);
    item.window.bounds = CGRectMake(0, 0, contentFrame.size.width, contentFrame.size.height);
    item.window.center = CGPointMake(CGRectGetMidX(contentFrame), CGRectGetMidY(contentFrame));
    item.window.layer.shadowOpacity = 0;
    item.window.hidden = NO;
    item.window.alpha = 1;
    item.content.transform = CGAffineTransformIdentity;
    item.content.bounds = CGRectMake(0, 0, rect.size.width, rect.size.height);
    item.content.center = CGPointMake(windowFrame.size.width * 0.5 + 28,
                                      windowFrame.size.height * 0.5 + 28);
    CGAffineTransform transform = gsOrientationTransform(gsOrientation);
    item.content.transform = CGAffineTransformMake(round(transform.a), round(transform.b),
                                                   round(transform.c), round(transform.d), 0, 0);
    item.clip.frame = item.content.bounds;
    item.clip.layer.mask = nil;
    item.clip.layer.cornerRadius = 0;
    item.clip.clipsToBounds = NO;
    item.clip.backgroundColor = [UIColor clearColor];
    if (item.sceneView.superview != item.clip) {
        [item.clip insertSubview:item.sceneView atIndex:0];
    }
    item.sceneView.transform = CGAffineTransformIdentity;
    item.sceneView.bounds = CGRectMake(0, 0, sceneSize.width, sceneSize.height);
    item.sceneView.center = CGPointMake(sceneSize.width * 0.5, sceneSize.height * 0.5);
    for (UIView *chrome in item.chrome) {
        chrome.hidden = YES;
    }
    item.cover.hidden = YES;
    if (!item.controls.hidden) {
        gsSetControlsVisible(item, NO);
    }
    if (item.splitCaps) {
        for (UIView *cap in item.splitCaps) {
            [cap removeFromSuperview];
        }
        item.splitCaps = nil;
    }
    [item.splitMenu removeFromSuperview];
    item.splitMenu = nil;
    gsClearSceneBackground(item);
    gsLayoutKeyboardHost(item);
    [item.content layoutIfNeeded];
    [CATransaction flush];
}

// 0.8.19：直接全屏。不再“拉系统 → 轮询前台 → 淡出移交”，就我们自己一直顶着：
// 点全屏当帧把窗口拉到 1:1 整屏并把控件全摘掉，之后不再动它；
// 再点一次（或关闭）就还原成小窗。没有黑屏、没有等待、没有移交，天然是 0 延迟。
BOOL gsIsDirectFullscreen(NSString *bundleId) {
    return bundleId.length && gsFullscreenBundle &&
           [gsFullscreenBundle isEqualToString:bundleId];
}

void gsExitDirectFullscreen(void) {
    NSString *bundleId = gsFullscreenBundle;
    gsFullscreenBundle = nil;
    _G573996df *item = bundleId.length ? gsItemsByBundle[bundleId] : nil;
    if (gsHandOffItem && (!item || gsHandOffItem == item)) {
        gsHandOffItem = nil;
    }
    if (!item) return;
    double scale = gsFullscreenSavedScale > 0 ? gsFullscreenSavedScale : gsPrefFloatScale;
    CGPoint spot = gsFullscreenSavedSpot;
    if (spot.x <= 0.001 || spot.y <= 0.001) {
        spot = CGPointMake(0.5, 0.32);
    }
    item.wantScale = scale;
    item.spot = spot;
    if (item.window) item.window.windowLevel = UIWindowLevelStatusBar + 20.0;   // 收回全屏层级
    gsLayoutFloatWindow(item);          // 圆角、阴影、四键条一起回来
    gsSetControlsVisible(item, NO);
    gsLog(@"退出全屏 %@ → 小窗 scale=%.2f", bundleId, item.scale);
}

void gsEnterDirectFullscreen(NSString *bundleId) {
    if (!bundleId.length) return;
    _G573996df *item = gsItemsByBundle[bundleId];
    if (!item) {
        // 手上没有它的窗口（App 没被我们开过），这才需要真的拉起一次
        gsOpenApplication(bundleId);
        gsLog(@"全屏打开 %@（无窗口，走系统拉起）", bundleId);
        return;
    }
    CFTimeInterval h0 = CACurrentMediaTime();
    // 分屏里点全屏：另一半当帧收走，分屏状态一并清掉
    if (gsSplitTopBundleId || gsSplitBottomBundleId) {
        NSString *other = [bundleId isEqualToString:gsSplitTopBundleId]
                              ? gsSplitBottomBundleId : gsSplitTopBundleId;
        _G573996df *partner = other.length ? gsItemsByBundle[other] : nil;
        gsSplitFlashing = YES;
        gsSetSplitMenuMode(gsSplitItem(1), NO);
        gsSetSplitMenuMode(gsSplitItem(2), NO);
        gsSetSplitButtonsVisible(NO);
        gsClearSplitOverlays();
        if (partner) {
            partner.splitRole = 0;
            partner.window.hidden = YES;
        }
        gsClearSplitState();
        gsSplitHostActive = NO;
        gsSplitFlashing = NO;
    }
    if (!gsFullscreenBundle) {
        gsFullscreenSavedScale = item.wantScale > 0 ? item.wantScale : gsPrefFloatScale;
        gsFullscreenSavedSpot = item.spot;
    }
    gsFullscreenBundle = [bundleId copy];
    item.splitRole = 0;
    gsUpdateSceneSettings(item);
    gsHandOffItem = item;               // 让布局回调别把它弹回小窗
    gsFillItemToScreen(item);
    // 0.8.30：全屏时把这扇窗降到状态栏下面（999），状态栏回来、短柄（1003）回到最上层，
    // 任何时候都能从短柄呼出面板退出全屏。
    if (item.window) item.window.windowLevel = UIWindowLevelStatusBar - 1.0;
    // 0.8.37：装一个底部边缘上滑手势，自己实现「上滑回桌面」（系统手势认不到托管窗）
    if (item.window && [item.window respondsToSelector:@selector(addGestureRecognizer:)]) {
        BOOL has = NO;
        for (UIGestureRecognizer *gr in item.window.gestureRecognizers) {
            if ([gr.name isEqualToString:@"gsEscape"]) { has = YES; break; }
        }
        if (!has && [item.window respondsToSelector:@selector(gsEscapePan:)]) {
            UIScreenEdgePanGestureRecognizer *edge = [[UIScreenEdgePanGestureRecognizer alloc]
                initWithTarget:item.window action:@selector(gsEscapePan:)];
            edge.edges = UIRectEdgeBottom;
            edge.name = @"gsEscape";
            edge.cancelsTouchesInView = NO;
            edge.delaysTouchesBegan = NO;
            [item.window addGestureRecognizer:edge];
        }
    }
    gsLog(@"全屏 %@ 铺满用时=%.1fms 层=%.0f", bundleId, (CACurrentMediaTime() - h0) * 1000.0,
          item.window ? item.window.windowLevel : -1.0);
}

// 0.8.38：全屏不再自己开窗铺满，改成把 App 交还系统前台。
// 原因：被托管的场景在 SpringBoard 眼里不在前台，系统那套「上滑回桌面 / 上滑进多任务 /
// 状态栏」全都不认这扇窗，用户整屏被困住（连续两版投诉切不出去）。
// 交还系统后一切原生：手势、多任务、状态栏、锁屏都正常，也不再需要我们打补丁。
// 0.8.45：给用户看得见的反馈 —— 点下去有没有反应，屏幕上一眼就能看出来。
// 之前几版都是“静默发请求”，成功了是它，失败了也是它，用户只能干等，判断不了。
static void gsHandoffToast(NSString *text) {
    if (!text.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        static UIWindow *tw = nil;
        static UILabel *tl = nil;
        static NSInteger gen = 0;
        if (!tw) {
            CGRect sb = [UIScreen mainScreen].bounds;
            tw = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, sb.size.width - 72, 46)];
            tw.windowLevel = UIWindowLevelStatusBar + 5;
            tw.backgroundColor = [UIColor colorWithWhite:0 alpha:0.74];
            tw.layer.cornerRadius = 23;
            tw.layer.masksToBounds = YES;
            id scene = gsSceneManager() ? [gsSceneManager() windowScene] : nil;
            if (scene) tw.windowScene = scene;   // 不挂 scene 的话 iOS 16 上这个窗口永远不显示
            tw.hidden = YES;
            tl = [[UILabel alloc] initWithFrame:tw.bounds];
            tl.textColor = [UIColor whiteColor];
            tl.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
            tl.textAlignment = NSTextAlignmentCenter;
            tl.numberOfLines = 2;
            [tw addSubview:tl];
        }
        CGRect sb = [UIScreen mainScreen].bounds;
        tw.frame = CGRectMake(36, sb.size.height - 120, sb.size.width - 72, 46);
        tl.frame = tw.bounds;
        tl.text = text;
        tw.alpha = 1;
        tw.hidden = NO;
        gen++;
        NSInteger mine = gen;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (mine != gen) return;
            [UIView animateWithDuration:0.25 animations:^{ tw.alpha = 0; }
                             completion:^(BOOL f) { if (mine == gen) tw.hidden = YES; }];
        });
    });
}

// 通道 A：SpringBoard 自己的启动接口。系统版本之间方法名变过，两个都试。
static BOOL gsChannelA(NSString *bid) {
    if (!bid.length) return NO;
    __block BOOL ok = NO;
    void (^work)(void) = ^{
        UIApplication *app = [UIApplication sharedApplication];
        NSArray *sels = @[@"launchApplicationWithIdentifier:suspended:",
                          @"_launchApplicationWithIdentifier:suspended:"];
        for (NSString *name in sels) {
            SEL sel = NSSelectorFromString(name);
            if (![app respondsToSelector:sel]) continue;
            @try {
                ((void (*)(id, SEL, id, BOOL))objc_msgSend)(app, sel, bid, NO);
                ok = YES;
                gsLog(@"全屏 %@ 通道A 命中 %@", bid, name);
                break;
            } @catch (NSException *e) {
                gsLog(@"全屏 %@ 通道A %@ 异常 %@", bid, name, e.reason);
            }
        }
        if (!ok) gsLog(@"全屏 %@ 通道A 两个方法名都不支持", bid);
    };
    if ([NSThread isMainThread]) work(); else dispatch_sync(dispatch_get_main_queue(), work);
    return ok;
}

// 通道 B：SpringBoardServices 的 C 接口（jailbreak 圈最常用），只提交不等上屏。
static BOOL gsChannelB(NSString *bid) {
    typedef int (*GSSBSLaunchFn)(CFStringRef, Boolean);
    static GSSBSLaunchFn fn = NULL;
    static BOOL probed = NO;
    if (!probed) {
        probed = YES;
        fn = (GSSBSLaunchFn)dlsym(RTLD_DEFAULT, "SBSLaunchApplicationWithIdentifier");
        if (!fn) gsLog(@"通道B 不可用（符号没导出）");
    }
    if (!fn || !bid.length) return NO;
    int result = -1;
    @try {
        result = fn((__bridge CFStringRef)bid, false);
    } @catch (NSException *e) {
        gsLog(@"全屏 %@ 通道B 异常 %@", bid, e.reason);
        return NO;
    }
    gsLog(@"全屏 %@ 通道B 返回=%d", bid, result);
    return result == 0;
}

// 通道 C：FrontBoard 前台打开（预启动走的是同一条路，只是这里不挂起）。
static BOOL gsChannelC(NSString *bid) {
    Class serviceClass = NSClassFromString(gsShellServiceClassName());
    Class optionsClass = NSClassFromString(gsShellOptionsClassName());
    if (!serviceClass || !optionsClass) return NO;
    id service = [serviceClass respondsToSelector:@selector(serviceWithDefaultShellEndpoint)]
        ? [serviceClass serviceWithDefaultShellEndpoint] : [serviceClass new];
    id options = [optionsClass optionsWithDictionary:@{
        @"__ActivateSuspended": @NO,
        @"FBSOpenApplicationOptionKeyLaunchOrigin": @"com.apple.springboard",
    }];
    SEL openSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
    if (!service || !options || ![service respondsToSelector:openSel]) return NO;
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(service, openSel, bid, options,
                                                 ^(id result, NSError *error) {
        gsLog(@"全屏 %@ 通道C 结果 %@", bid, error ? error.localizedDescription : @"已受理");
    });
    return YES;
}

// 通道 D：LaunchServices，最后一档，必须后台线程（主线程会等上屏，堵 10 秒）。
static BOOL gsChannelD(NSString *bid) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = gsOpenApplicationQuick(bid);
        gsLog(@"全屏 %@ 通道D LS %@", bid, ok ? @"已受理" : @"被拒");
    });
    return YES;
}

// 把托管场景干净地交回系统：先让它退回后台（等于正常被切走），再收我们的场景视图和窗口。
// 场景还被我们的窗口占着时，任何前台请求都是空转，表现就是“点了没反应”。
static void gsDetachHostedForHandoff(_G573996df *item) {
    if (!item) return;
    @try {
        id scene = item.scene;
        if (scene) {
            [scene updateSettingsWithBlock:^(id settings) {
                [settings setForeground:NO];
                if ([settings respondsToSelector:@selector(setBackgrounded:)]) {
                    [settings setBackgrounded:YES];
                }
            }];
        }
    } @catch (NSException *e) {
    }
    gsCloseItemEx(item, NO, NO);
}

// 通道 E：拿 App 自己声明的 URL scheme 走 openURL。系统把它当"用户点了个链接"，
// 前台语义最正常，也不依赖任何私有启动接口 —— 前四条全废时的兜底。
static BOOL gsChannelE(NSString *bid) {
    if (!bid.length) return NO;
    NSString *scheme = nil;
    @try {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        id ws = [wsClass respondsToSelector:@selector(defaultWorkspace)] ? [wsClass defaultWorkspace] : nil;
        id proxy = [ws respondsToSelector:@selector(applicationProxyForIdentifier:)]
            ? [ws applicationProxyForIdentifier:bid] : nil;
        NSDictionary *info = [proxy respondsToSelector:@selector(infoDictionary)]
            ? [proxy infoDictionary] : nil;
        id types = info[@"CFBundleURLTypes"];
        if ([types isKindOfClass:[NSArray class]]) {
            for (id one in types) {
                id schemes = [one isKindOfClass:[NSDictionary class]] ? one[@"CFBundleURLSchemes"] : nil;
                if ([schemes isKindOfClass:[NSArray class]] && [schemes count]) {
                    id first = schemes[0];
                    if ([first isKindOfClass:[NSString class]] && [first length]) {
                        scheme = first;
                        break;
                    }
                }
            }
        }
    } @catch (NSException *e) {
        gsLog(@"全屏 %@ 通道E 取 scheme 异常 %@", bid, e.reason);
    }
    if (!scheme.length) {
        gsLog(@"全屏 %@ 通道E 没有可用 URL scheme", bid);
        return NO;
    }
    NSURL *url = [NSURL URLWithString:[scheme stringByAppendingString:@"://"]];
    if (!url) return NO;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL ok) {
            gsLog(@"全屏 %@ 通道E %@ %@", bid, scheme, ok ? @"已打开" : @"被系统拒绝");
        }];
    });
    return YES;
}

static void gsHandoffTry(NSString *bid, NSInteger step);

// 0.8.45：四通道阶梯 + 每一步都校验“是不是真的到前台了”。
// 之前每版都只发一次请求就结束，成了成了、败了也无声无息，只能靠猜。
static NSInteger gsHandoffFgStreak = 0;

static void gsHandoffTry(NSString *bid, NSInteger step) {
    if (!bid.length) return;
    // 0.8.47：前台判定会偶发假阳性（日志里出现过 pid=0 却“前台=1”），
    // 所以要求连续两次都判定在前台才收工，否则继续往上试下一个通道。
    BOOL fg = gsAppIsForeground(bid);
    gsHandoffFgStreak = fg ? (gsHandoffFgStreak + 1) : 0;
    if (gsHandoffFgStreak >= 2) {
        gsLog(@"全屏 %@ 已到前台（第 %ld 步）", bid, (long)step);
        gsHandoffToast(@"已切到前台");
        return;
    }
    NSArray *names = @[@"A", @"B", @"C", @"E", @"D"];
    if (step >= (NSInteger)names.count) {
        gsLog(@"全屏 %@ 五个通道都没把 App 顶到前台", bid);
        gsHandoffToast(@"没顶到前台，请把 trace.log 发我");
        return;
    }
    NSString *name = names[(NSUInteger)step];
    BOOL sent = NO;
    switch (step) {
        case 0: sent = gsChannelA(bid); break;
        case 1: sent = gsChannelB(bid); break;
        case 2: sent = gsChannelC(bid); break;
        case 3: sent = gsChannelE(bid); break;
        default: sent = gsChannelD(bid); break;
    }
    gsLog(@"全屏 %@ 第 %ld 步 通道%@ %@", bid, (long)step + 1, name, sent ? @"已发出" : @"不可用");
    gsHandoffToast([NSString stringWithFormat:@"通道%@%@，等系统接手…", name, sent ? @"已发出" : @"不可用"]);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gsHandoffTry(bid, step + 1);
    });
}

void gsOpenNativeFullscreen(NSString *bundleId) {
    if (!bundleId.length) return;
    CFTimeInterval t0 = CACurrentMediaTime();
    if (gsIsDirectFullscreen(bundleId)) gsExitDirectFullscreen();

    _G573996df *item = gsItemsByBundle[bundleId];
    if (item) {
        double t1 = CACurrentMediaTime();
        gsDetachHostedForHandoff(item);
        gsLog(@"全屏 %@ 托管场景已交回后台并收窗 %.1fms", bundleId,
              (CACurrentMediaTime() - t1) * 1000.0);
    }
    NSString *bid = [bundleId copy];
    gsHandoffFgStreak = 0;
    gsHandoffToast(@"全屏打开：正在交给系统…");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gsHandoffTry(bid, 0);
    });
    gsLog(@"全屏 %@ 已交还系统前台（原生全屏）调用返回 %.1fms", bundleId,
          (CACurrentMediaTime() - t0) * 1000.0);
}

void gsToggleDirectFullscreen(NSString *bundleId) {
    if (gsIsDirectFullscreen(bundleId)) {
        gsExitDirectFullscreen();
        return;
    }
    gsEnterDirectFullscreen(bundleId);
}

// 0.8.20：冷启动那几秒没法消除，但可以看不见——点「全屏打开」的瞬间先盖一张
// 整屏占位（App 图标 + 名字 + 同背景色），App 真到前台再 0.18 秒淡出。
// 这样观感是“点了就全屏”，实际启动在盖布后面悄悄进行。
static UIWindow *gsCoverWindow = nil;
static NSString *gsCoverBundle = nil;

void gsHideLaunchCover(NSString *bundleId) {
    if (!gsCoverWindow) return;
    if (bundleId.length && gsCoverBundle.length && ![gsCoverBundle isEqualToString:bundleId]) return;
    UIWindow *window = gsCoverWindow;
    gsCoverWindow = nil;
    gsCoverBundle = nil;
    [UIView animateWithDuration:0.12 animations:^{
        window.alpha = 0;
    } completion:^(BOOL finished) {
        window.hidden = YES;
        window.rootViewController = nil;
    }];
    gsLog(@"启动盖布 %@ 撤掉", bundleId ?: @"?");
}

// 0.8.23：App 自己的截图缓存（关窗时存），下次「全屏打开」直接把这张铺满，最像已经开了
static NSString *gsAppShotPath(NSString *bundleId) {
    if (!bundleId.length) return nil;
    return [NSString stringWithFormat:@"/var/mobile/Library/Caches/hxs-app-shots/%@.jpg", bundleId];
}

void gsSaveAppShot(NSString *bundleId, UIImage *shot) {
    if (!bundleId.length || !shot) return;
    NSString *path = gsAppShotPath(bundleId);
    if (!path) return;
    NSData *data = gsJPEGData(shot);
    if (!data) return;
    dispatch_async(dispatch_get_global_queue(0x19, 0), ^{
        [[NSFileManager defaultManager] createDirectoryAtPath:
            @"/var/mobile/Library/Caches/hxs-app-shots"
                                  withIntermediateDirectories:YES attributes:nil error:NULL];
        [data writeToFile:path atomically:YES];
    });
}

// 0.8.23：后台预启动。走 FrontBoard 的 openApplication:withOptions:，带上
// __ActivateSuspended —— 只把进程拉起来，不抢前台、不弹界面。
void gsPrewarmApp(NSString *bundleId) {
    if (!bundleId.length) return;
    Class serviceClass = NSClassFromString(gsShellServiceClassName());
    Class optionsClass = NSClassFromString(gsShellOptionsClassName());
    if (!serviceClass || !optionsClass) return;
    id (*sendId)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id service = nil;
    SEL defaultSel = NSSelectorFromString(@"serviceWithDefaultShellEndpoint");
    if ([serviceClass respondsToSelector:defaultSel]) {
        service = sendId(serviceClass, defaultSel);
    }
    if (!service) {
        service = ((id (*)(id, SEL))objc_msgSend)((id)serviceClass, NSSelectorFromString(@"new"));
    }
    SEL optionsSel = NSSelectorFromString(@"optionsWithDictionary:");
    id options = [(id)optionsClass respondsToSelector:optionsSel]
        ? ((id (*)(id, SEL, id))objc_msgSend)((id)optionsClass, optionsSel,
                                              @{@"__ActivateSuspended": @YES})
        : nil;
    SEL openSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
    if (!service || !options || ![service respondsToSelector:openSel]) {
        return;
    }
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(service, openSel, bundleId, options,
                                                 ^(id result, NSError *error) {
        gsLog(@"预启动 %@ %@", bundleId, error ? error.localizedDescription : @"已后台拉起");
    });
}

// 盖布优先用我们存的旧截图（分屏快照），没有再用图标——这样看起来更像“App 已经开了”
static UIImage *gsCoverSnapshotForBundle(NSString *bundleId) {
    if (!bundleId.length) return nil;
    NSString *own = gsAppShotPath(bundleId);
    if (own.length) {
        UIImage *cached = [UIImage imageWithContentsOfFile:own];
        if (cached) return cached;
    }
    NSString *dir = @"/var/mobile/Library/Caches/hxs-split-groups";
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    if (!names.count) return nil;
    NSString *best = nil;
    NSDate *bestDate = nil;
    for (NSString *name in names) {
        if ([name hasSuffix:@".plist"]) continue;
        if ([name rangeOfString:bundleId].location == NSNotFound) continue;
        NSString *path = [dir stringByAppendingPathComponent:name];
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
        NSDate *date = attrs[NSFileModificationDate];
        if (!bestDate || [date compare:bestDate] == NSOrderedDescending) {
            bestDate = date;
            best = path;
        }
    }
    if (!best) return nil;
    return [UIImage imageWithContentsOfFile:best];
}

void gsShowLaunchCover(NSString *bundleId) {
    if (!bundleId.length) return;
    if (gsCoverWindow && [gsCoverBundle isEqualToString:bundleId]) return;
    gsHideLaunchCover(nil);
    UIWindow *window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    window.windowLevel = UIWindowLevelStatusBar + 2;
    window.backgroundColor = [UIColor systemBackgroundColor];
    UIViewController *host = [UIViewController new];
    window.rootViewController = host;
    UIView *root = host.view;
    root.backgroundColor = [UIColor systemBackgroundColor];

    // 0.8.40：截图改成后台读盘+解码，缓存图到位再贴上。
    // 以前这里是同步 imageWithContentsOfFile:（懒解码，真正解码发生在首帧绘制时），
    // 点了全屏先卡二三十毫秒在解码上，正是用户能感觉到的那一下。
    UIImageView *shotView = [[UIImageView alloc] init];
    shotView.contentMode = UIViewContentModeScaleAspectFill;
    shotView.clipsToBounds = YES;
    shotView.frame = root.bounds;
    shotView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    shotView.hidden = YES;
    [root addSubview:shotView];
    NSString *coverBid = [bundleId copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *shot = gsCoverSnapshotForBundle(coverBid);
        if (!shot) return;
        UIGraphicsBeginImageContextWithOptions(shot.size, YES, 1.0);   // 在这里把解码做掉
        [shot drawAtPoint:CGPointZero];
        UIImage *decoded = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (!decoded) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!gsCoverWindow || !gsCoverBundle || ![gsCoverBundle isEqualToString:coverBid]) return;
            shotView.image = decoded;
            shotView.hidden = NO;
        });
    });

    UIImage *icon = gsAppIcon(bundleId);
    UIImageView *iconView = [[UIImageView alloc] initWithImage:icon];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.layer.cornerRadius = 22;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.clipsToBounds = YES;
    CGFloat side = 96.0;
    CGRect bounds = root.bounds;
    iconView.frame = CGRectMake(round((bounds.size.width - side) * 0.5),
                                round(bounds.size.height * 0.5 - side * 0.85), side, side);
    iconView.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                UIViewAutoresizingFlexibleRightMargin |
                                UIViewAutoresizingFlexibleTopMargin |
                                UIViewAutoresizingFlexibleBottomMargin;
    iconView.hidden = NO;
    [root addSubview:iconView];

    NSString *name = nil;
    @try {
        Class cls = NSClassFromString(@"SBApplicationController");
        id ctrl = [cls sharedInstance];
        id app = [ctrl applicationWithBundleIdentifier:bundleId];
        if ([app respondsToSelector:@selector(displayName)]) {
            name = [app displayName];
        }
    } @catch (NSException *e) {
    }
    UILabel *label = [UILabel new];
    label.text = name.length ? name : bundleId;
    label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    label.textColor = [UIColor secondaryLabelColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.frame = CGRectMake(20, CGRectGetMaxY(iconView.frame) + 14, bounds.size.width - 40, 22);
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                             UIViewAutoresizingFlexibleTopMargin |
                             UIViewAutoresizingFlexibleBottomMargin;
    label.hidden = NO;
    [root addSubview:label];

    window.alpha = 0;
    window.hidden = NO;      // 只要显示，不抢 key（抢 key 会打断正在起前台的 App）
    [UIView animateWithDuration:0.1 animations:^{
        window.alpha = 1;
    }];
    gsCoverWindow = window;
    gsCoverBundle = [bundleId copy];
    gsLog(@"启动盖布 %@ 已盖上", bundleId);
}

// 老入口继续保留，内部改走直接全屏
void gsHandOffToFullscreen(NSString *bundleId) {
    gsEnterDirectFullscreen(bundleId);
}

void gsHandOffSplitToFullscreen(NSString *bundleId) {
    gsEnterDirectFullscreen(bundleId);
}

void gsMinimizeBundle(NSString *bundleId) {
    gsSetMinimized(bundleId, 1, nil, nil);
}

void gsToggleControls(_G573996df *item) {
    if (item) {
        gsSetControlsVisible(item, item.controls.isHidden);
    }
}



void gsLongPressDrag(_G573996df *item, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    CGPoint location = [gesture locationInView:gesture.view];
    CGPoint fixed = [gesture.view convertPoint:location
                             toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    CGPoint point = gsFixedPointForItem(fixed, item);
    GSWindowLayout layout = gsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    NSString *foreground = gsForegroundBundleId();
    BOOL existingSplit = NO;
    BOOL canSplit = NO;
    NSInteger zone = -1;
    CGRect firstRect = CGRectZero;
    CGRect secondRect = CGRectZero;
    double extent = MAX(width, height);
    double coordinate = width <= height ? point.y : point.x;
    if (!gsSplitGestureArmed && gsIsWebAppSplit(foreground)) {
        existingSplit = YES;
        firstRect = gsSplitRectForRole(gsSplitRatioCurrent, 1);
        secondRect = gsSplitRectForRole(gsSplitRatioCurrent, 2);
        canSplit = YES;
    } else {
        BOOL other = foreground && !gsIsWebAppSplit(foreground) &&
                     ![foreground isEqualToString:item.bundleId];
        CGRectDivide(CGRectMake(0, 0, width, height), &firstRect, &secondRect, extent * 0.5,
                     width <= height ? CGRectMinYEdge : CGRectMinXEdge);
        canSplit = other;
    }
    if (canSplit) {
        if (extent * 0.3 <= coordinate) {
            zone = extent * 0.7 < coordinate ? 1 : -1;
        } else {
            zone = 0;
        }
    }
    double radius = gsDisplayCornerRadius();
    CGSize previewSize;
    NSString *label = nil;
    double previewRadius;
    BOOL floating;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        CGRect contentRect = [item.content convertRect:item.content.bounds
                                     toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
        CGPoint origin = gsFixedPointForItem(contentRect.origin, item);
        CGPoint max = gsFixedPointForItem(
            CGPointMake(CGRectGetMaxX(contentRect), CGRectGetMaxY(contentRect)), item);
        CGSize size = CGSizeMake(max.x - origin.x, max.y - origin.y);
        CGRect standardized = CGRectStandardize(
            CGRectMake(origin.x, origin.y, size.width, size.height));
        double fractionX = (point.x - standardized.origin.x) / MAX(size.width, 1.0);
        gsPreviewFractionX = fmin(fmax(fractionX, 0.0), 1.0);
        double fractionY = (point.y - standardized.origin.y) / MAX(size.height, 1.0);
        gsPreviewFractionY = fmin(fmax(fractionY, 0.0), 0.3);
        CGSize base = gsFixedSize();
        previewSize = CGSizeMake(base.width * gsPrefFloatScale, base.height * gsPrefFloatScale);
        label = @"浮窗";
        previewRadius = 22.0;
        zone = -1;
        floating = YES;
    } else if (zone < 0) {
        CGSize base = gsFixedSize();
        previewSize = CGSizeMake(base.width * gsPrefFloatScale, base.height * gsPrefFloatScale);
        label = @"浮窗";
        previewRadius = 22.0;
        floating = YES;
    } else {
        CGRect zoneRect = zone == 0 ? firstRect : secondRect;
        CGRect inset = CGRectInset(zoneRect, zoneRect.size.width * 0.06000000000000005 * 0.5,
                                   zoneRect.size.height * 0.06000000000000005 * 0.5);
        previewSize = inset.size;
        previewRadius = 26.0;
        floating = NO;
    }
    CGPoint previewOrigin = CGPointMake(point.x - previewSize.width * gsPreviewFractionX,
                                        point.y - previewSize.height * gsPreviewFractionY);
    previewOrigin.x = fmax(previewOrigin.x, 0.0);
    if (width - previewSize.width <= previewOrigin.x) {
        previewOrigin.x = width - previewSize.width;
    }
    previewOrigin.y = fmax(previewOrigin.y, 0.0);
    if (height - previewSize.height <= previewOrigin.y) {
        previewOrigin.y = height - previewSize.height;
    }
    CGRect previewRect = CGRectMake(previewOrigin.x, previewOrigin.y,
                                    previewSize.width, previewSize.height);
    NSMutableArray *caps = [@[[NSNull null], [NSNull null],
                              gsMakeCap(previewRect, item.iconImage, label, previewRadius)]
        mutableCopy];
    if (existingSplit) {
        UIImage *firstIcon = gsSplitItem(1).iconImage;
        UIImage *secondIcon = gsSplitItem(2).iconImage;
        if (zone != 0) {
            caps[0] = gsMakeCap(CGRectInset(firstRect, firstRect.size.width * 0.06000000000000005 * 0.5,
                                            firstRect.size.height * 0.06000000000000005 * 0.5),
                                firstIcon, nil, 26.0);
        }
        if (zone != 1) {
            caps[1] = gsMakeCap(CGRectInset(secondRect, secondRect.size.width * 0.06000000000000005 * 0.5,
                                            secondRect.size.height * 0.06000000000000005 * 0.5),
                                secondIcon, nil, 26.0);
        }
    } else if (canSplit) {
        UIImage *icon = gsAppIcon(foreground);
        if (floating) {
            caps[0] = gsMakeCap(CGRectMake(0, 0, width, height), icon, nil, radius);
        } else {
            CGRect otherRect = zone == 0 ? secondRect : firstRect;
            caps[0] = gsMakeCap(CGRectInset(otherRect, otherRect.size.width * 0.06000000000000005 * 0.5,
                                            otherRect.size.height * 0.06000000000000005 * 0.5),
                                icon, nil, 26.0);
        }
    }
    double level = item.window.windowLevel;
    UIGestureRecognizerState state = gesture.state;
    if (state == UIGestureRecognizerStateChanged || state == UIGestureRecognizerStateBegan) {
        if (state == UIGestureRecognizerStateBegan) {
            gsStopThrowing(item, YES);
            item.animSeq = item.animSeq + 1;
            gsSavedSpotX = item.spot.x;
            gsSavedSpotY = item.spot.y;
            gsSavedWantScale = item.wantScale;
            gsCapsZone = -2;
            gsSetControlsVisible(item, NO);
            gsHaptic(YES);
            if (!canSplit) {
                gsShowToast(@"先打开一个全屏 App，再把浮窗拖到它的上端 / 下端", 0, 2);
            }
        }
        item.window.alpha = 0;
        item.spot = CGPointMake(CGRectGetMidX(previewRect) / width,
                                CGRectGetMidY(previewRect) / height);
        NSInteger oldZone = gsCapsZone;
        if (zone != oldZone && oldZone != -2) {
            gsHaptic(NO);
        }
        gsShowCaps(level + 0.005, caps, zone != oldZone && gsCapsZone != -2);
        gsCapsZone = zone;
        return;
    }
    UIWindow *window = item.window;
    if (zone >= 0 && state == UIGestureRecognizerStateEnded) {
        void (^restore)(void) = ^{
            window.alpha = 1.0;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300000000),
                           dispatch_get_main_queue(), ^{
                               gsShowCaps(0, nil, NO);
                           });
        };
        if (existingSplit) {
            gsSwapSplitRole(zone + 1, item.bundleId);
            restore();
        } else {
            gsSwitchSplitTo(item.bundleId, foreground, zone == 0, restore);
        }
        return;
    }
    gsShowCaps(0, nil, NO);
    if (state != UIGestureRecognizerStateEnded) {
        item.spot = CGPointMake(gsSavedSpotX, gsSavedSpotY);
    }
    item.wantScale = gsSavedWantScale;
    gsLayoutFloatWindow(item);
    [UIView animateWithDuration:0.2
                     animations:^{
                         window.alpha = 1.0;
                     }];
}


void gsSplitButtonTapped(NSString *bundleId) {
    _G573996df *item = gsItemsByBundle[bundleId];
    if (!item.window) {
        return;
    }
    gsSetControlsVisible(item, NO);
    if (gsSplitCardBundleId) {
        gsShowSplitCard(bundleId, NO);
        return;
    }
    GSWindowLayout layout = gsWindowGeom(item.window);
    double coordinate = layout.size.width <= layout.size.height ? item.spot.y : item.spot.x;
    NSString *foreground = gsForegroundBundleId();
    if (!gsSplitGestureArmed && gsIsWebAppSplit(foreground)) {
        gsSwapSplitRole(coordinate < 0.5 ? 1 : 2, bundleId);
    } else if (!foreground || gsIsWebAppSplit(foreground)) {
        gsShowSplitCard(bundleId, NO);
    } else {
        gsSwitchSplitTo(bundleId, foreground, coordinate < 0.5, nil);
    }
}

void gsSetArcsOpacity(_G573996df *item, BOOL visible) {
    [CATransaction begin];
    [CATransaction setAnimationDuration:visible ? 0.12 : 0.3];
    for (CALayer *arc in item.arcs) {
        arc.opacity = (float)visible;
    }
    [CATransaction commit];
}

void gsArcsVisibilityChanged(_G573996df *item, BOOL visible) {
    if (item) {
        gsSetArcsOpacity(item, visible);
    }
}

void gsHomeButtonTapped(_G573996df *item) {
    if (!item) {
        return;
    }
    if (!item.hasHome) {
        gsAnimateItem(item, gsPrefFloatScale, item.spot, 0, 0.25, nil);
    } else {
        item.hasHome = NO;
        double scale = fmax(item.homeScale, 0.25);
        gsAnimateItem(item, scale, item.homeSpot, 0, 0.3, nil);
    }
}

void gsItemAction(_G573996df *item, int arg) {
    if (item && arg) {
        gsStartRingSpin(item);
    }
}

void gsResetView(UIView *view) {
    view.transform = CGAffineTransformIdentity;
    view.alpha = 1.0;
}

void gsDragItem(_G573996df *item, NSString *bundleId, CGPoint *startPoint,
                CGPoint *startSpot, BOOL *flag, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    GSWindowLayout layout = gsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        gsStopThrowing(item, YES);
        item.animSeq = item.animSeq + 1;
        *startPoint = gsGestureStartPoint(gesture, item);
        *startSpot = item.spot;
        *flag = gsItemIsSmall(item);
        if (*flag) {
            gsSetLook(1.06, 0.5, 0.5, item, YES);
        }
        if (item.lift != 0 || item.bump.x != 0 || item.bump.y != 0) {
            startSpot->x += item.bump.x / width;
            startSpot->y += (item.bump.y - item.lift) / height;
            item.lift = 0;
            item.bump = CGPointZero;
        }
    }
    CGPoint point = gsGesturePointForItem(gesture, item);
    BOOL edge = (point.x <= 18.0 && point.x < startPoint->x - 24.0) ||
                (point.x >= width - 18.0 && point.x > startPoint->x + 24.0);
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        gsUpdateEdgeHint(point.y / height, edge, width * 0.5 < point.x);
        item.window.alpha = edge ? 0.7 : 1.0;
        double spotYPixels = point.y - startPoint->y + height * startSpot->y;
        item.spot = CGPointMake(startSpot->x + (point.x - startPoint->x) / width,
                                spotYPixels / height);
        CGSize base = gsFixedSize();
        double dimension = (item.orientation == 3 || item.orientation == 4) ? base.width
                                                                             : base.height;
        double threshold = round(item.scale * dimension) * 0.5 + 30.0;
        item.lift = (*flag && spotYPixels < threshold) ? threshold - spotYPixels : 0;
        gsLayoutFloatWindow(item);
        return;
    }
    gsUpdateEdgeHint(0, NO, NO);
    item.window.alpha = 1.0;
    gsSetLook(1.0, 0.5, 0.5, item,
              gesture.state != UIGestureRecognizerStateEnded || !edge);
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:item.content];
    if (gesture.state == UIGestureRecognizerStateEnded && edge &&
        (!*flag || fabs(velocity.x) < 600.0)) {
        item.lift = 0;
        gsSetMinimized(bundleId, 1, @(width * 0.5 < point.x), @(point.y / height));
        if (item.minimized) {
            item.spot = *startSpot;
        }
    } else if (gesture.state == UIGestureRecognizerStateEnded && *flag) {
        gsThrowItem(velocity, item);
    } else if (item.lift != 0) {
        gsAnimateItem(item, item.wantScale, item.spot, 0, 0.25, nil);
    }
}

CGPoint gsGestureStartPoint(UIGestureRecognizer *gesture, _G573996df *item) {
    if ([gesture.view isKindOfClass:[_Ge4c26db8 class]]) {
        return gsFixedPointForItem(((_Ge4c26db8 *)gesture.view).downPoint, item);
    }
    return gsGesturePointForItem(gesture, item);
}

CGPoint gsGesturePointForItem(UIGestureRecognizer *gesture, _G573996df *item) {
    CGPoint location = [gesture locationInView:gesture.view];
    CGPoint fixed = [gesture.view convertPoint:location
                             toCoordinateSpace:[UIScreen mainScreen].fixedCoordinateSpace];
    return gsFixedPointForItem(fixed, item);
}


void gsUpdateEdgeHint(double y, BOOL edge, BOOL right) {
    _G554d6b94 *panel;
    BOOL changed = NO;
    if (!edge) {
        if (!gsPanel.hint) {
            return;
        }
        panel = gsSidebar();
        panel.right = panel.hintRight;
        y = panel.hintY;
    } else {
        panel = gsSidebar();
        changed = !panel.hint;
        if (!panel.hint) {
            panel.hintRight = panel.right;
            panel.hintY = panel.y;
        }
        panel.right = right;
    }
    panel.y = y;
    panel.hint = edge;
    gsLayoutSidebar(NO);
    if (changed && !panel.expanded) {
        gsHaptic(YES);
        panel.bar.alpha = 0;
        [UIView animateWithDuration:0.15
                         animations:^{
                             panel.bar.alpha = gsSidebarBarAlpha(panel);
                         }];
    }
}

CGPoint gsFixedPointForItem(CGPoint point, _G573996df *item) {
    id fixedSpace = [UIScreen mainScreen].fixedCoordinateSpace;
    id scene = item.window.windowScene;
    id space = scene ? ((UIWindowScene *)scene).coordinateSpace : fixedSpace;
    CGPoint converted = [fixedSpace convertPoint:point toCoordinateSpace:space];
    GSWindowLayout layout = gsWindowGeom(item.window);
    return CGPointApplyAffineTransform(converted, CGAffineTransformInvert(layout.transform));
}


void gsResizeItem(_G573996df *item, BOOL rightSide, CGSize *size, BOOL *small,
                  double *startWantScale, CGPoint *startSpot, double *look,
                  CGPoint *anchor, CGPoint *startPoint, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    GSWindowLayout layout = gsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    BOOL landscape = item.orientation == 3 || item.orientation == 4;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        item.resizing = YES;
        item.animSeq = item.animSeq + 1;
        item.hasHome = NO;
        CGSize base = gsFixedSize();
        size->width = round((landscape ? base.height : base.width) * item.scale);
        size->height = round((landscape ? base.width : base.height) * item.scale);
        *small = item.scale <= 0.251;
        *startWantScale = item.wantScale;
        *startSpot = item.spot;
        *look = 1.0;
        anchor->x = width * item.spot.x + (rightSide ? size->width * 0.5 : -size->width * 0.5);
        anchor->y = height * item.spot.y - size->height * 0.5;
        *startPoint = gsGestureStartPoint(gesture, item);
    }
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint point = gsGesturePointForItem(gesture, item);
        double ratioX = (rightSide ? startPoint->x - point.x : point.x - startPoint->x) /
                        size->width;
        double ratioY = (point.y - startPoint->y) / size->height;
        double delta = ratioX * ratioY < 0
                           ? ratioX + ratioY
                           : (fabs(ratioX) > fabs(ratioY) ? ratioX : ratioY);
        CGSize base = gsFixedSize();
        double baseWidth = landscape ? base.height : base.width;
        double baseHeight = landscape ? base.width : base.height;
        double rawScale = size->width * (delta + 1.0) / baseWidth;
        double maxScale = fmin((width - 8.0) / baseWidth, (height - 64.0) / baseHeight);
        double scale = fmax(rawScale, 0.25);
        scale = fmin(scale, fmin(maxScale, 0.7));
        item.wantScale = scale;
        double oldLook = *look;
        double newLook = 1.0;
        if (rawScale < item.wantScale) {
            newLook = 1.0 - 0.12 * (1.0 - exp((1.0 - rawScale / item.wantScale) * -2.5));
        }
        *look = newLook;
        if (*small && oldLook > 0.95 && newLook <= 0.95) {
            gsHaptic(NO);
        }
        item.look = newLook;
        item.lookAnchor = CGPointMake(rightSide ? 1.0 : 0.0, 0);
        double halfWidth = round(item.wantScale * baseWidth) * 0.5;
        item.spot = CGPointMake(
            (anchor->x + (rightSide ? -halfWidth : halfWidth)) / width,
            (anchor->y + round(item.wantScale * baseHeight) * 0.5) / height);
        gsLayoutFloatWindow(item);
        return;
    }
    item.resizing = NO;
    gsSetArcsOpacity(item, NO);
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:item.content];
    double velocityX = rightSide ? velocity.x : -velocity.x;
    BOOL shrink = velocity.y < 300.0 && fmax(-velocity.y, velocityX) >= 900.0 &&
                  velocityX > -300.0;
    BOOL minimize = NO;
    if (gesture.state == UIGestureRecognizerStateEnded) {
        if (*small) {
            minimize = *look <= 0.95 || shrink;
        } else {
            minimize = shrink;
        }
    }
    if (!minimize || gsItemIsLocked(item)) {
        gsSetLook(1.0, item.lookAnchor.x, item.lookAnchor.y, item, YES);
        return;
    }
    if (!*small) {
        item.hasHome = YES;
        item.homeScale = *startWantScale;
        item.homeSpot = *startSpot;
    }
    CGSize miniSize = gsScaledScreenSize(0.25, item);
    double x = rightSide ? width - 6.0 - miniSize.width * 0.5
                         : miniSize.width * 0.5 + 6.0;
    gsSetLook(1.0, item.lookAnchor.x, item.lookAnchor.y, item, YES);
    gsAnimateItem(item, 0.25, CGPointMake(x / width, (miniSize.height * 0.5 + 36.0) / height), 0, 0.35, nil);
    gsHaptic(NO);
}

_G61912705 *gsMakeResizeTarget(_G573996df *item, BOOL rightSide) {
    __weak _G573996df *weakItem = item;
    __block CGSize size = CGSizeZero;
    __block BOOL small = NO;
    __block double startWantScale = 0;
    __block CGPoint startSpot = CGPointZero;
    __block double look = 0;
    __block CGPoint anchor = CGPointZero;
    __block CGPoint startPoint = CGPointZero;
    _G61912705 *target = [_G61912705 new];
    target.block = (void (^)(void))^(id sender) {
        gsResizeItem(weakItem, rightSide, &size, &small, &startWantScale, &startSpot,
                     &look, &anchor, &startPoint, sender);
    };
    return target;
}

void gsPinchItem(_G573996df *item, NSString *bundleId, double *startScale,
                 CGPoint *startSpot, double *anchorX, double *anchorY,
                 CGPoint *startPoint, double *look, UIGestureRecognizer *gesture) {
    if (!item) {
        return;
    }
    GSWindowLayout layout = gsWindowGeom(item.window);
    double width = layout.size.width;
    double height = layout.size.height;
    BOOL landscape = item.orientation == 3 || item.orientation == 4;
    CGSize base = gsFixedSize();
    double baseWidth = landscape ? base.height : base.width;
    double baseHeight = landscape ? base.width : base.height;
    item.resizing = gesture.state == UIGestureRecognizerStateBegan ||
                    gesture.state == UIGestureRecognizerStateChanged;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        gsStopThrowing(item, NO);
        item.animSeq = item.animSeq + 1;
        item.hasHome = NO;
        item.lift = 0;
        item.bump = CGPointZero;
        *startScale = item.scale;
        *startSpot = item.spot;
        *anchorX = width * item.spot.x;
        *anchorY = height * item.spot.y - round(item.scale * baseHeight) * 0.5;
        *startPoint = gsGestureStartPoint(gesture, item);
        *look = 1.0;
    }
    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        CGPoint point = gsGesturePointForItem(gesture, item);
        double startHeight = round(*startScale * baseHeight);
        double rawScale = *startScale * ((point.y + startHeight) - startPoint->y) / startHeight;
        double maxScale = fmin((width - 8.0) / baseWidth, (height - 64.0) / baseHeight);
        double scale = fmin(fmax(rawScale, 0.25), fmin(maxScale, 0.7));
        item.wantScale = scale;
        double newLook = 1.0;
        if (rawScale < item.wantScale) {
            newLook = 1.0 - 0.12 * (1.0 - exp((1.0 - rawScale / item.wantScale) * -2.5));
        }
        *look = newLook;
        item.look = newLook;
        item.lookAnchor = CGPointMake(0.5, 0);
        item.spot = CGPointMake((point.x + *anchorX - startPoint->x) / width,
                                (round(item.wantScale * baseHeight) * 0.5 + *anchorY) / height);
        gsLayoutFloatWindow(item);
        return;
    }
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:item.content];
    BOOL ended = gesture.state == UIGestureRecognizerStateEnded;
    if (!ended || ((velocity.y > -1000.0 || -velocity.y <= fabs(velocity.x)) &&
                   *look > 0.9) ||
        gsItemIsLocked(item)) {
        gsSetLook(1.0, item.lookAnchor.x, item.lookAnchor.y, item,
                  fabs(velocity.x) < 800.0 || !ended);
        if (fabs(velocity.x) >= 800.0 && ended && fabs(velocity.y) < fabs(velocity.x)) {
            gsSetMinimized(bundleId, 1, @(velocity.x > 0), @(item.spot.y));
            if (item.minimized) {
                item.spot = *startSpot;
                item.wantScale = *startScale;
            }
        }
        return;
    }
    gsStopThrowing(item, NO);
    item.animSeq = item.animSeq + 1;
    UIWindow *window = item.window;
    GSWindowLayout windowLayout = gsWindowGeom(window);
    window.userInteractionEnabled = NO;
    CGPoint translation = CGPointMake(
        windowLayout.transform.tx + windowLayout.transform.c * -40.0,
        windowLayout.transform.ty + windowLayout.transform.d * -40.0);
    [UIView animateWithDuration:0.24
                          delay:0
                        options:0x20000
                     animations:^{
                         window.transform = CGAffineTransformConcat(
                             CGAffineTransformMakeScale(0.82, 0.82),
                             CGAffineTransformMakeTranslation(translation.x, translation.y));
                         window.alpha = 0;
                     }
                     completion:^(BOOL finished) {
                         [[NSNotificationCenter defaultCenter]
                             postNotificationName:@"MCPVScreenUserClosed"
                                           object:bundleId];
                         gsCloseItemForBundle(bundleId);
                     }];
}

NSMutableDictionary *gsMakeCap(CGRect rect, UIImage *icon, NSString *label, double corner) {
    NSMutableDictionary *cap = [@{@"rect": [NSValue valueWithCGRect:rect],
                                  @"corner": @(corner)} mutableCopy];
    if (icon) {
        cap[@"icon"] = icon;
    }
    if (label) {
        cap[@"label"] = label;
    }
    return cap;
}


void gsShowCaps(double level, NSArray *caps, BOOL changed) {
    if (!caps) {
        _G0d5e4b2e *window = gsCapsWindow;
        if (window && !window.hidden) {
            [UIView animateWithDuration:0.25
                                  delay:0
                                options:4
                             animations:^{
                                 window.alpha = 0;
                             }
                             completion:^(BOOL finished) {
                                 if (window.alpha < 0.01) {
                                     window.hidden = YES;
                                 }
                             }];
        }
        return;
    }
    if (!gsCapsWindow) {
        id scene = [gsSceneManager() windowScene];
        _G0d5e4b2e *window = gsWindowWithScene([_G0d5e4b2e class], scene);
        window.backgroundColor = [UIColor clearColor];
        window.userInteractionEnabled = NO;
        UIVisualEffectView *blur =
            [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:19]];
        blur.tag = 1;
        UIView *dim = [UIView new];
        dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        dim.autoresizingMask = 0x12;
        [blur.contentView addSubview:dim];
        [window addSubview:blur];
        for (NSInteger tag = 100; tag < 103; tag++) {
            UIView *cap = [UIView new];
            cap.tag = tag;
            cap.clipsToBounds = YES;
            cap.layer.cornerCurve = kCACornerCurveContinuous;
            cap.alpha = 0;
            cap.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1.0];
            UIView *center = [UIView new];
            center.tag = 4;
            center.bounds = CGRectMake(0, 0, 160, 110);
            center.autoresizingMask = 0x2d;
            UIImageView *icon = [UIImageView new];
            icon.tag = 2;
            icon.layer.cornerRadius = 13;
            icon.layer.cornerCurve = kCACornerCurveContinuous;
            icon.clipsToBounds = YES;
            [center addSubview:icon];
            UILabel *label = [UILabel new];
            label.tag = 3;
            label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
            label.textColor = [UIColor whiteColor];
            label.textAlignment = NSTextAlignmentCenter;
            label.frame = CGRectMake(0, 74, 160, 22);
            [center addSubview:label];
            [cap addSubview:center];
            [window addSubview:cap];
        }
        gsCapsWindow = window;
    }
    _G0d5e4b2e *window = gsCapsWindow;
    window.frame = [UIScreen mainScreen].bounds;
    [window viewWithTag:1].frame = window.bounds;
    window.windowLevel = level;
    BOOL wasHidden = window.hidden;
    if (wasHidden) {
        window.hidden = NO;
        window.alpha = 0;
    }
    if (window.alpha < 1.0) {
        [UIView animateWithDuration:0.2
                              delay:0
                            options:4
                         animations:^{
                             window.alpha = 1;
                         }
                         completion:nil];
    }
    GSWindowLayout layout = gsWindowGeom(window);
    double duration = changed ? 0.35 : 0.08;
    double damping = changed ? 0.82 : 1.0;
    for (NSInteger index = 0; index < 3; index++) {
        UIView *capView = [window viewWithTag:index + 100];
        id cap = index < (NSInteger)caps.count ? caps[index] : nil;
        if (![cap isKindOfClass:[NSDictionary class]] || !cap) {
            [UIView animateWithDuration:0.2
                                  delay:0
                                options:4
                             animations:^{
                                 capView.alpha = 0;
                             }
                             completion:nil];
            continue;
        }
        CGRect rect = [cap[@"rect"] CGRectValue];
        UIImageView *iconView = (UIImageView *)[capView viewWithTag:2];
        if (cap[@"icon"] && iconView.image != cap[@"icon"]) {
            iconView.image = cap[@"icon"];
        }
        UILabel *labelView = (UILabel *)[capView viewWithTag:3];
        NSString *label = cap[@"label"];
        BOOL capHidden = wasHidden || capView.alpha < 0.01;
        if (label.length && ![labelView.text isEqualToString:label]) {
            labelView.text = label;
        }
        CGRect iconFrame = CGRectMake(52, label.length ? 12 : 27, 56, 56);
        BOOL sameGeometry = !changed && !capHidden &&
            fabs(capView.bounds.size.width - rect.size.width) < 0.01 &&
            fabs(capView.bounds.size.height - rect.size.height) < 0.01 &&
            fabs(capView.layer.cornerRadius - [cap[@"corner"] doubleValue]) < 0.01 &&
            CGRectEqualToRect(iconView.frame, iconFrame) &&
            labelView.alpha == (label.length ? 1 : 0);
        void (^layoutCap)(void) = ^{
            capView.alpha = 1;
            if (sameGeometry) {
                capView.center = CGPointApplyAffineTransform(
                    CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect)),
                    layout.transform);
                capView.transform = layout.snapped;
                return;
            }
            capView.transform = CGAffineTransformIdentity;
            capView.bounds = CGRectMake(0, 0, rect.size.width, rect.size.height);
            capView.center = CGPointApplyAffineTransform(
                CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect)), layout.transform);
            capView.transform = layout.snapped;
            capView.layer.cornerRadius = [cap[@"corner"] doubleValue];
            [capView viewWithTag:4].center =
                CGPointMake(rect.size.width * 0.5, rect.size.height * 0.5);
            iconView.frame = iconFrame;
            labelView.alpha = label.length ? 1 : 0;
        };
        if (!capHidden) {
            [UIView animateWithDuration:duration
                                  delay:0
                 usingSpringWithDamping:damping
                  initialSpringVelocity:0
                                options:4
                             animations:layoutCap
                             completion:nil];
        } else {
            [UIView performWithoutAnimation:^{
                layoutCap();
                capView.alpha = 0;
            }];
            [UIView animateWithDuration:0.2
                             animations:^{
                                 capView.alpha = 1;
                             }];
        }
    }
}

void gsSwapSplitRole(NSInteger role, NSString *bundleId) {
    NSString *target = role == 1 ? gsSplitTopBundleId : gsSplitBottomBundleId;
    NSString *other = role == 1 ? gsSplitBottomBundleId : gsSplitTopBundleId;
    if (!target || !other || [bundleId isEqualToString:other]) {
        return;
    }
    NSString *result = role == 1 ? gsStartSplit(bundleId, other)
                                 : gsStartSplit(gsSplitTopBundleId, bundleId);
    if (!result) {
        gsCloseItemForBundle(target);
    } else {
        gsShowToast(result, 0, 2);
    }
}

NSString *gsGestureManagerClassName(void) {
    static const unsigned char cipher[] = {
        55, 183, 203, 118, 193, 87, 142, 50, 159, 13, 98, 254, 73, 146, 43, 144,
        0, 96, 251, 96, 221, 58, 174, 30, 142, 232, 83, 206, 46, 176, 5, 150, 246};
    return gsDecodeString10(cipher, sizeof(cipher), -0x6f, 100);
}


static BOOL gsAppNotRunning(NSString *bundleId) {
    id manager = [NSClassFromString(gsApplicationControllerClassName()) sharedInstance];
    id app = [manager applicationWithBundleIdentifier:bundleId];
    return ![[app processState] isRunning];
}

static void gsAddShot(UIView *view, UIImage *shot, BOOL loading) {
    CGRect bounds = view.bounds;
    UIImageView *imageView = [[UIImageView alloc] initWithImage:shot];
    imageView.tag = 11;
    if (shot) {
        double scale = shot.size.width > 0 ? bounds.size.width / shot.size.width : 1.0;
        imageView.frame = CGRectMake(0, 0, bounds.size.width, scale * shot.size.height);
    }
    [view addSubview:imageView];
    if (loading) {
        UIView *dim = [[UIView alloc] initWithFrame:bounds];
        dim.tag = 12;
        dim.autoresizingMask = 0x12;
        dim.backgroundColor = [UIColor colorWithWhite:0 alpha:gsPrefDimInactive ? 0.3 : 0];
        [view addSubview:dim];
        UIActivityIndicatorView *spinner =
            [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:100];
        spinner.tag = 13;
        spinner.center = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
        spinner.autoresizingMask = 0x2d;
        [spinner startAnimating];
        [view addSubview:spinner];
    }
}

static BOOL gsSceneHasContent(_G573996df *item) {
    UIImage *image = gsSnapshotItem(item);
    CGImageRef cgImage = image.CGImage;
    if (!cgImage) {
        return NO;
    }
    unsigned char pixels[256] = {0};
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, 8, 8, 8, 32, colorSpace, 1);
    CGColorSpaceRelease(colorSpace);
    if (!context) {
        return NO;
    }
    double scale = image.scale == 0 ? 1.0 : image.scale;
    CGRect clipBounds = item.clip.bounds;
    double cropWidth = fmin(clipBounds.size.width * scale, CGImageGetWidth(cgImage));
    double cropHeight = fmin(clipBounds.size.height * scale, CGImageGetHeight(cgImage));
    CGImageRef cropped = CGImageCreateWithImageInRect(
        cgImage, CGRectMake(0, 0, cropWidth, cropHeight));
    CGContextDrawImage(context, CGRectMake(0, 0, 8, 8), cropped ?: cgImage);
    if (cropped) {
        CGImageRelease(cropped);
    }
    CGContextRelease(context);
    double sum = 0;
    double sumSquares = 0;
    for (int index = 0; index < 64; index++) {
        double luminance = pixels[index * 4 + 1] * 0.587 + pixels[index * 4] * 0.299 +
                           pixels[index * 4 + 2] * 0.114;
        sum += luminance;
        sumSquares += luminance * luminance;
    }
    double mean = sum * 0.015625;
    return sumSquares * 0.015625 - mean * mean > 30.0;
}

void gsOpenSplitPair(_G1027eee4 *pair) {
    [gsSplitGroups removeObject:pair];
    gsOpeningSplitPair = YES;
    gsResetSplitHostLaunchRetries();
    gsCurrentSplitPair = pair;
    gsClearVisibleItemContainers();
    if (gsSplitTopBundleId) {
        gsTeardownSplitKeeping([NSSet setWithObjects:pair.top, pair.bottom, nil]);
    }
    double ratio = pair.ratio > 0.05 && pair.ratio < 0.95 ? pair.ratio : 0.5;
    gsSplitRatioCurrent = ratio;
    CGSize base = gsFixedSize();
    void (^fail)(NSString *) = ^(NSString *error) {
        gsOpeningSplitPair = NO;
        gsSplitLaunchActive = NO;
        gsCurrentSplitPair = nil;
        gsShowToast([NSString stringWithFormat:@"无法打开分屏：%@", error], 0, 2);
        for (NSString *bundleId in @[pair.top, pair.bottom]) {
            if (gsItemsByBundle[bundleId]) {
                gsCloseItemForBundle(bundleId);
            }
        }
        if (![gsSplitGroups containsObject:pair]) {
            [gsSplitGroups addObject:pair];
        }
        if (gsSplitOverlayWindow) {
            gsSplitOverlayWindow.hidden = YES;
            gsSplitOverlayWindow = nil;
        }
        gsClearVisibleItemContainers();
    };
    BOOL topLoading = gsAppNotRunning(pair.top);
    BOOL bottomLoading = gsAppNotRunning(pair.bottom);
    NSInteger orientation = gsCurrentGeometry().orientation;
    if ((topLoading || bottomLoading) && orientation >= 1 && orientation <= 2) {
        [gsSplitOverlayWindow removeFromSuperview];
        gsSplitOverlayWindow.hidden = YES;
        id scene = [gsSceneManager() windowScene];
        _G0d5e4b2e *window = gsWindowWithScene([_G0d5e4b2e class], scene);
        window.frame = [UIScreen mainScreen].bounds;
        window.userInteractionEnabled = NO;
        window.windowLevel = UIWindowLevelStatusBar - 1.0;
        window.backgroundColor = gsSplitCapColor();
        window.alpha = 0;
        gsSwitcherPanActive = NO;
        gsSplitOverlayWindow = window;
        NSMutableArray *shots = [NSMutableArray array];
        for (NSInteger role = 1; role <= 2; role++) {
            UIView *shotView = [[UIView alloc] initWithFrame:gsSplitRectForRole(ratio, role)];
            shotView.tag = role | 900;
            shotView.clipsToBounds = YES;
            shotView.layer.cornerRadius = 26;
            shotView.layer.cornerCurve = kCACornerCurveContinuous;
            shotView.backgroundColor = [UIColor systemBackgroundColor];
            gsAddShot(shotView, role == 1 ? pair.topShot : pair.bottomShot,
                      role == 1 ? topLoading : bottomLoading);
            [window addSubview:shotView];
            [shots addObject:shotView];
        }
        NSArray *bundles = @[@"", pair.top, pair.bottom];
        NSMutableIndexSet *ready = [NSMutableIndexSet indexSet];
        NSMutableIndexSet *shown = [NSMutableIndexSet indexSet];
        NSMutableIndexSet *done = [NSMutableIndexSet indexSet];
        BOOL flag = gsIsSwitcherVisible();
        double start = CACurrentMediaTime();
        __block BOOL shownWindow = NO;
        NSTimer *timer = [NSTimer
            scheduledTimerWithTimeInterval:0.08
                                   repeats:YES
                                     block:^(NSTimer *timer) {
            if (gsSplitOverlayWindow != window) {
                [timer invalidate];
                window.hidden = YES;
                return;
            }
            double elapsed = CACurrentMediaTime() - start;
            if (shownWindow) {
                if (gsSwitcherPanActive || gsIsSwitcherVisible()) {
                    [timer invalidate];
                    gsSplitOverlayWindow = nil;
                    [UIView animateWithDuration:0.15
                                     animations:^{
                                         window.alpha = 0;
                                     }
                                     completion:^(BOOL finished) {
                                         window.hidden = YES;
                                     }];
                    return;
                }
            } else {
                if (flag && gsSwitcherTransitioning() && elapsed < 2.0) {
                    return;
                }
                shownWindow = YES;
                window.hidden = NO;
                window.alpha = 1;
            }
            for (NSInteger role = 1; role <= 2; role++) {
                if ([ready containsIndex:role]) {
                    continue;
                }
                _G573996df *item = gsItemsByBundle[bundles[role]];
                if (item.scene && [[item.app processState] isRunning] &&
                    gsSceneHasContent(item)) {
                    [ready addIndex:role];
                    UIView *dim = [shots[role - 1] viewWithTag:12];
                    UIView *spinner = [shots[role - 1] viewWithTag:13];
                    [UIView animateWithDuration:0.25
                                     animations:^{
                                         dim.alpha = 0;
                                         spinner.alpha = 0;
                                     }];
                }
            }
            BOOL allShown = YES;
            for (NSInteger role = 1; role <= 2; role++) {
                if ([shown containsIndex:role]) {
                    continue;
                }
                _G573996df *item = gsItemsByBundle[bundles[role]];
                BOOL notTop = gsSplitTopBundleId && !([gsSplitTopBundleId isEqualToString:pair.top] ||
                                             gsOpeningSplitPair);
                BOOL visible = item.splitRole != 0 && !gsSplitGestureArmed && item.window &&
                               !item.window.hidden && item.clip;
                if (visible || elapsed >= 10.0 || notTop) {
                    [shown addIndex:role];
                    if (visible) {
                        UIView *overlay =
                            [[UIView alloc] initWithFrame:item.clip.bounds];
                        overlay.userInteractionEnabled = NO;
                        overlay.autoresizingMask = 0x12;
                        gsAddShot(overlay,
                                  role == 1 ? pair.topShot : pair.bottomShot,
                                  role == 1 ? topLoading : bottomLoading);
                        [item.clip addSubview:overlay];
                        id sceneView = item.sceneView;
                        __weak _G573996df *weakItem = item;
                        __block double readyTime = 0;
                        double overlayStart = CACurrentMediaTime();
                        NSTimer *overlayTimer = [NSTimer
                            scheduledTimerWithTimeInterval:0.2
                                                   repeats:YES
                                                     block:^(NSTimer *overlayTimer) {
                            _G573996df *item = weakItem;
                            id currentSceneView = item.sceneView;
                            SEL firstSelector = NSSelectorFromString(gsDisplayModeName());
                            NSInteger first = [currentSceneView respondsToSelector:firstSelector]
                                           ? ((NSInteger (*)(id, SEL))objc_msgSend)(currentSceneView, firstSelector)
                                           : -1;
                            SEL secondSelector = NSSelectorFromString(gsEffectiveDisplayModeName());
                            NSInteger second = [currentSceneView respondsToSelector:secondSelector]
                                            ? ((NSInteger (*)(id, SEL))objc_msgSend)(currentSceneView, secondSelector)
                                            : first;
                            if (item && first == second &&
                                ([ready containsIndex:role] || gsSceneHasContent(item)) &&
                                readyTime == 0) {
                                readyTime = CACurrentMediaTime();
                                UIView *dim = [shots[role - 1] viewWithTag:12];
                                UIView *spinner = [shots[role - 1] viewWithTag:13];
                                [UIView animateWithDuration:0.25
                                                 animations:^{
                                                     dim.alpha = 0;
                                                     spinner.alpha = 0;
                                                 }];
                            }
                            if (overlay.superview && item.sceneView == sceneView &&
                                !gsSplitGestureArmed &&
                                CACurrentMediaTime() - overlayStart < 15.0) {
                                if (readyTime == 0 ||
                                    CACurrentMediaTime() - readyTime <= 0.5) {
                                    return;
                                }
                            }
                            [overlayTimer invalidate];
                            [done addIndex:role];
                            [UIView animateWithDuration:0.25
                                             animations:^{
                                                 overlay.alpha = 0;
                                             }
                                             completion:^(BOOL finished) {
                                                 [overlay removeFromSuperview];
                                             }];
                        }];
                        [[NSRunLoop mainRunLoop] addTimer:overlayTimer
                                                  forMode:NSRunLoopCommonModes];
                    } else {
                        [done addIndex:role];
                    }
                } else {
                    allShown = NO;
                }
            }
            if (allShown && !(done.count < 2 && elapsed < 20.0)) {
                [timer invalidate];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400000000),
                               dispatch_get_main_queue(), ^{
                                   if (gsSplitOverlayWindow == window) {
                                       gsSplitOverlayWindow = nil;
                                   }
                                   window.hidden = YES;
                               });
            }
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    }
    gsSplitLaunchActive = YES;
    __block NSString *firstError = nil;
    __block NSInteger remaining = 2;
    void (^finish)(NSString *, NSString *) = ^(NSString *bundleId, NSString *error) {
        if (!error) {
            ((_G573996df *)gsItemsByBundle[bundleId]).window.hidden = YES;
        } else if (!firstError) {
            firstError = error;
        }
        remaining--;
        if (remaining == 0 || remaining < 0) {
            gsSplitLaunchActive = NO;
            gsCurrentSplitPair = nil;
            if (!firstError) {
                gsOpeningSplitPair = NO;
                gsSplitStarting = YES;
                NSString *result = gsStartSplit(pair.top, pair.bottom);
                gsSplitStarting = NO;
                if (!result) {
                    if (pair.mini) {
                        gsSetSplitFocus(pair.mini);
                    }
                    if ((gsSwitcherTransitioning() || gsIsSwitcherVisible()) && gsSplitTopBundleId && !gsSplitGestureArmed) {
                        gsSplitGestureArmed = YES;
                        gsSetSplitWindowsVisible(0);
                    }
                } else {
                    fail(result);
                }
            } else {
                fail(firstError);
            }
        }
    };
    CGPoint spot = CGPointMake(base.width * 0.5, base.height * 0.5);
    gsOpenFloatWindow(spot, pair.top, ^(NSString *error) {
        finish(pair.top, error);
    });
    gsOpenFloatWindow(spot, pair.bottom, ^(NSString *error) {
        finish(pair.bottom, error);
    });
}

// LockClear 1.1.0 beta 2 — CoverSheet, iOS 15.0-17.3.1. Built for the SpringBoard process only.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#include <string.h>
#include "Policy.h"

static NSString *const domain = @"com.jiboteng.lockclear";
static NSString *const clearTitle = @"一键清通知";
static NSString *const hint = @"清除锁屏和通知中心中所有可清除的通知";
static BOOL enabled, haptic, ready;
static NSInteger position;
static LCGate gate = { .last = -10.0 };
static char binding, refreshing;
static Class hostClass, buttonClass, listClass, masterClass, coverClass, combinedClass;
static SEL tapAction;
static NSHashTable<UIView *> *hosts;
static NSHashTable<UIControl *> *managed;
static UIImage *glyph;
static __weak UILabel *notice;
static __weak UIViewController *lastList;
static IMP listLoadOrig;
// CoverSheet can host this view without exposing it as a child of the main page.
static void rememberList(UIViewController *controller,SEL cmd) {
    ((void(*)(id,SEL))listLoadOrig)(controller,cmd);
    if (NSThread.isMainThread) lastList = controller;
}

// Check method signatures rather than assuming that a private selector still has the same ABI.
static BOOL fits(Method method, const char *returns, BOOL takesObject) {
    if (!method || method_getNumberOfArguments(method) != (takesObject ? 3 : 2)) return NO;
    char kind[32] = {0};
    method_getReturnType(method, kind, sizeof(kind));
    if (!kind[0] || !strchr(returns,kind[0])) return NO;
    if (!takesObject) return YES;
    method_getArgumentType(method,2,kind,sizeof(kind));
    return kind[0] == '@';
}
static BOOL accepts(id obj, SEL sel, const char *returns, BOOL takesObject) {
    return obj && fits(class_getInstanceMethod(object_getClass(obj),sel),returns,takesObject);
}
static id value(id obj, const char *name) {
    SEL sel = sel_registerName(name);
    if (!accepts(obj,sel,"@",NO)) return nil;
    return ((id(*)(id,SEL))objc_msgSend)(obj,sel);
}
static BOOL setValue(id obj, const char *name, id arg) {
    SEL sel = sel_registerName(name);
    if (!accepts(obj,sel,"v",YES)) return NO;
    ((void(*)(id,SEL,id))objc_msgSend)(obj,sel,arg);
    return YES;
}
static BOOL kindOf(id obj, Class cls) { return cls && [obj isKindOfClass:cls]; }
static id findMaster(id controller) {
    if (!kindOf(controller,listClass)) return nil;
    id master = value(controller,"masterList");
    return kindOf(master,masterClass) ? master : nil;
}
// Search only already-attached controllers; do not load new views, inspect cells or access messages.
static id masterInTree(UIViewController *root, UIWindow *window) {
    if (![root isKindOfClass:UIViewController.class]) return nil;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSHashTableObjectPointerPersonality];
    for (NSUInteger i=0; i<queue.count && i<160; ++i) {
        UIViewController *vc = queue[i];
        if ([seen containsObject:vc]) continue;
        [seen addObject:vc];
        if (vc.viewIfLoaded.window == window) {
            id master = findMaster(vc);
            if (!master && kindOf(vc,combinedClass)) master = findMaster(value(vc,"notificationListViewController"));
            if (master) return master;
        }
        [queue addObjectsFromArray:vc.childViewControllers];
        if (vc.presentedViewController) [queue addObject:vc.presentedViewController];
    }
    return nil;
}
static id currentMaster(UIView *host) {
    UIWindow *window = host.window;
    if (!window) return nil;
    id cover = value(value(host,"delegate"),"coverSheetViewController");
    if (!kindOf(cover,coverClass)) {
        UIResponder *r = host;
        for (int n=0; r && n<72; ++n, r=r.nextResponder) {
            if (kindOf(r,coverClass)) {cover = r; break;}
        }
    }
    if (kindOf(cover,coverClass)) {
        id main = value(cover,"mainPageContentViewController");
        id combo = value(main,"combinedListViewController");
        if (kindOf(combo,combinedClass)) {
            id master = findMaster(value(combo,"notificationListViewController"));
            if (master) return master;
        }
        id found = masterInTree(cover,window);
        if (found) return found;
    }
    id result = masterInTree(window.rootViewController,window);
    if (result) return result;
    UIViewController *current = lastList;
    if (current.viewIfLoaded.window == window) return findMaster(current);
    return nil;
}
static LCDecision clearNotifications(UIView *host) {
    id list = currentMaster(host);
    SEL clear = sel_registerName("clearAll");
    SEL busy = sel_registerName("isPerformingClearAll");
    SEL total = sel_registerName("totalNotificationCount");
    BOOL valid = accepts(list,clear,"v",NO);
    BOOL running = accepts(list,busy,"Bc",NO) && ((BOOL(*)(id,SEL))objc_msgSend)(list,busy);
    BOOL known = accepts(list,total,"Q",NO);
    uint64_t count = known ? ((NSUInteger(*)(id,SEL))objc_msgSend)(list,total) : 0;
    LCDecision action = LCAction(valid,running,known,count);
    // Never simulate a succession of swipes. No retry loop that could erase new arrivals.
    if (action == LCDispatch) ((void(*)(id,SEL))objc_msgSend)(list,clear);
    return action;
}

static void show(UIView *host, UIControl *button, NSString *text) {
    if (!host.window) return;
    [notice removeFromSuperview];
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.72];
    label.layer.cornerRadius = 16;
    label.clipsToBounds = YES;
    label.userInteractionEnabled = NO;
    label.adjustsFontSizeToFitWidth = YES;
    label.isAccessibilityElement = NO;
    CGRect b = [button convertRect:button.bounds toView:host];
    CGFloat x = CGRectGetMidX(host.bounds);
    CGFloat w = MAX(40,MIN([label sizeThatFits:CGSizeMake(300,32)].width+26,
                     2*fabs(x-CGRectGetMidX(b))-b.size.width-14));
    label.bounds = CGRectMake(0,0,w,32);
    label.center = CGPointMake(x,CGRectGetMidY(b));
    [host addSubview:label];
    notice = label;
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,text);
    [UIView animateWithDuration:0.17 delay:1.05 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        label.alpha = 0;
    } completion:^(BOOL done) { [label removeFromSuperview]; }];
}
static BOOL visible(UIControl *button,UIView *host) {
    UIWindow *window = button.window;
    if (!button.enabled || !window || window != host.window || ![button isDescendantOfView:host]) return NO;
    for (UIView *v = button; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.02 || !v.userInteractionEnabled) return NO;
        if (v == window) return YES;
    }
    return NO;
}
static UIView *hostOf(UIControl *button) {
    for (UIView *v = button.superview; v; v = v.superview) if (kindOf(v,hostClass)) return v;
    return nil;
}
static UIControl *buttonAt(UIView *host,NSInteger side) {
    id candidate = value(host,side == LCLamp ? "flashlightButton" : "cameraButton");
    if (kindOf(candidate,buttonClass) && [candidate isKindOfClass:UIControl.class] &&
        [candidate isDescendantOfView:host]) return candidate;
    return nil;
}
static void activate(UIView *host,UIControl *button,BOOL recognized) {
    if (!NSThread.isMainThread || !ready || !host) return;
    NSDictionary *state = objc_getAssociatedObject(button,&binding);
    if (!state) return;
    NSInteger side = [state[@"side"] integerValue];
    BOOL valid = LCChosen(enabled,position,side) && buttonAt(host,side) == button;
    if (!LCStart(&gate,valid,visible(button,host),recognized,NSProcessInfo.processInfo.systemUptime)) return;
    @try {
        LCDecision result = clearNotifications(host);
        if (result == LCDispatch) {
            if (haptic) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
            if (UIAccessibilityIsVoiceOverRunning())
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,@"已请求清除通知");
        } else if (result == LCEmpty) show(host,button,@"暂无通知");
        else if (result == LCUnavailable) show(host,button,@"无法访问通知列表");
    } @catch (NSException *exception) {
        NSLog(@"[LockClear] notification list unavailable");
        show(host,button,@"暂时无法清除");
    } @finally { LCFinish(&gate); }
}
static void tapped(UIView *host,SEL cmd,UITapGestureRecognizer *tap) {
    @try {
        UIControl *button = (UIControl *)tap.view;
        NSDictionary *state = button ? objc_getAssociatedObject(button,&binding) : nil;
        if (state[@"tap"] != tap) return;
        activate(host,button,tap.enabled && tap.state == UIGestureRecognizerStateRecognized);
    } @catch (NSException *e) { NSLog(@"[LockClear] tap ignored"); }
}

// Keep the native glass, geometry, masking and tint. Remember any iOS style updates for restoration.
static void restyle(UIControl *b) {
    NSMutableDictionary *s = objc_getAssociatedObject(b,&binding);
    if (!s || objc_getAssociatedObject(b,&refreshing)) return;
    objc_setAssociatedObject(b,&refreshing,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        UIImage *current = value(b,"image");
        if (current != glyph) {
            s[@"image"] = current;
            setValue(b,"setImage:",glyph);
        }
        if (s[@"supportsSelected"]) {
            UIImage *selected = value(b,"selectedImage");
            if (selected != glyph) {
                s[@"selected"] = selected;
                setValue(b,"setSelectedImage:",glyph);
            }
        }
        if (![b.accessibilityLabel isEqual:clearTitle]) {
            s[@"label"] = b.accessibilityLabel;
            b.accessibilityLabel = clearTitle;
        }
        if (![b.accessibilityHint isEqual:hint]) {
            s[@"hint"] = b.accessibilityHint;
            b.accessibilityHint = hint;
        }
    } @finally {objc_setAssociatedObject(b,&refreshing,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
}
static void detach(UIControl *b) {
    if (!b) return;
    NSDictionary *s = objc_getAssociatedObject(b,&binding);
    if (!s) return;
    [b removeGestureRecognizer:s[@"tap"]];
    objc_setAssociatedObject(b,&binding,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [managed removeObject:b];
    if (value(b,"image") == glyph) setValue(b,"setImage:",s[@"image"]);
    if (s[@"supportsSelected"] && value(b,"selectedImage") == glyph)
        setValue(b,"setSelectedImage:",s[@"selected"]);
    if ([b.accessibilityLabel isEqual:clearTitle]) b.accessibilityLabel = s[@"label"];
    if ([b.accessibilityHint isEqual:hint]) b.accessibilityHint = s[@"hint"];
}

static void bindButton(UIView *host, NSInteger side) {
    UIControl *b = buttonAt(host,side);
    if (!b) return;
    if (!LCChosen(enabled,position,side)) { detach(b); return; }
    NSDictionary *old = objc_getAssociatedObject(b,&binding);
    if (old && [old[@"side"] integerValue] != side) { detach(b); old=nil; }
    if (!old) {
        if (!accepts(b,sel_registerName("image"),"@",NO) ||
            !accepts(b,sel_registerName("setImage:"),"v",YES)) return;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:host action:tapAction];
        tap.numberOfTapsRequired = 1;
        tap.numberOfTouchesRequired = 1;
        tap.cancelsTouchesInView = YES;
        tap.delaysTouchesBegan = NO;
        tap.delaysTouchesEnded = NO;
        NSMutableDictionary *s = [@{ @"tap":tap, @"side":@(side) } mutableCopy];
        if (accepts(b,sel_registerName("selectedImage"),"@",NO) &&
            accepts(b,sel_registerName("setSelectedImage:"),"v",YES)) s[@"supportsSelected"]=@YES;
        [b addGestureRecognizer:tap];
        objc_setAssociatedObject(b,&binding,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [managed addObject:b];
    }
    @try { restyle(b); } @catch (NSException *e) { detach(b); }
}
static void updateHost(UIView *host) {
    if (!NSThread.isMainThread || !ready || !host || objc_getAssociatedObject(host,&refreshing)) return;
    objc_setAssociatedObject(host,&refreshing,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        [hosts addObject:host];
        bindButton(host,LCLamp);
        bindButton(host,LCCamera);
    } @catch (NSException *e) { NSLog(@"[LockClear] unsupported quick action"); }
    @finally { objc_setAssociatedObject(host,&refreshing,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
}

static IMP layoutOrig, styleOrig, clickOrig, pressOrig, voiceOrig;
static void onLayout(UIView *host,SEL cmd) {
    ((void(*)(id,SEL))layoutOrig)(host,cmd);
    updateHost(host);
}
static void onStyle(UIControl *b,SEL cmd) {
    ((void(*)(id,SEL))styleOrig)(b,cmd);
    if (objc_getAssociatedObject(b,&binding)) {
        @try { restyle(b); } @catch (NSException *e) { NSLog(@"[LockClear] restyle unavailable"); }
    }
}
// Suppress stock press behavior only on buttons which actually have a replacement recognizer.
static BOOL shouldClick(UIControl *b,SEL cmd,id interaction) {
    if (objc_getAssociatedObject(b,&binding)) return NO;
    return ((BOOL(*)(id,SEL,id))clickOrig)(b,cmd,interaction);
}
static void onPress(id self,SEL cmd,id button) {
    if (button && objc_getAssociatedObject(button,&binding)) return;
    ((void(*)(id,SEL,id))pressOrig)(self,cmd,button);
}
static BOOL onVoice(UIControl *b,SEL cmd) {
    if (!objc_getAssociatedObject(b,&binding)) return ((BOOL(*)(id,SEL))voiceOrig)(b,cmd);
    @try { activate(hostOf(b),b,YES); return YES; } @catch (NSException *e) {return NO;}
}
// Install only on the named CoverSheet subclasses. Never replace a superclass implementation globally.
static BOOL installMethod(Class cls,const char *name,const char *result,BOOL takesObject,IMP replacement,IMP *original) {
    if (!cls || *original) return NO;
    SEL sel = sel_registerName(name);
    Method method = class_getInstanceMethod(cls,sel);
    if (!fits(method,result,takesObject)) return NO;
    *original = method_getImplementation(method);
    if (!*original) return NO;
    if (!class_addMethod(cls,sel,replacement,method_getTypeEncoding(method))) {
        Method owned = class_getInstanceMethod(cls,sel);
        Method parent = class_getInstanceMethod(class_getSuperclass(cls),sel);
        if (!owned || owned == parent) { *original=NULL; return NO; }
        *original = method_setImplementation(owned,replacement);
    }
    return *original != NULL;
}
static void preferences(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)domain);
    NSDictionary *p = [NSUserDefaults.standardUserDefaults persistentDomainForName:domain];
    id e = p[@"LCEnabled"], h = p[@"LCHaptic"], pos = p[@"LCPosition"];
    enabled = [e respondsToSelector:@selector(boolValue)] ? [e boolValue] : YES;
    haptic = [h respondsToSelector:@selector(boolValue)] ? [h boolValue] : YES;
    position = [pos respondsToSelector:@selector(integerValue)] ? [pos integerValue] : LCBoth;
    if (position < LCLamp || position > LCBoth) position = LCBoth;
    if (!ready) return;
    [notice removeFromSuperview];
    for (UIControl *b in managed.allObjects) {
        NSDictionary *s = objc_getAssociatedObject(b,&binding);
        NSInteger side = [s[@"side"] integerValue];
        UIView *host = hostOf(b);
        if (!host || !LCChosen(enabled,position,side) || buttonAt(host,side)!=b) detach(b);
    }
    for (UIView *host in hosts.allObjects) updateHost(host);
}

// Handle a CoverSheet already on screen when SpringBoard finished startup. No polling.
static void refreshExistingViews(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:window];
            for (NSUInteger i=0; i<views.count && i<1200; ++i) {
                UIView *v = views[i];
                if (kindOf(v,hostClass)) updateHost(v);
                else if (views.count < 1200) [views addObjectsFromArray:v.subviews];
            }
        }
    }
}
static void install(unsigned remaining) {
    if (ready) return;
    @try {
        hostClass = NSClassFromString(@"CSQuickActionsView");
        buttonClass = NSClassFromString(@"CSQuickActionsButton");
        listClass = NSClassFromString(@"NCNotificationStructuredListViewController");
        masterClass = NSClassFromString(@"NCNotificationMasterList");
        coverClass = NSClassFromString(@"CSCoverSheetViewController");
        combinedClass = NSClassFromString(@"CSCombinedListViewController");
        if (!hostClass || !buttonClass || !listClass || !masterClass) {
            if (remaining) dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_main_queue(),^{install(remaining-1);});
            else NSLog(@"[LockClear] CoverSheet classes unavailable");
            return;
        }
        if (![hostClass isSubclassOfClass:UIView.class] || ![buttonClass isSubclassOfClass:UIControl.class] ||
            ![listClass isSubclassOfClass:UIViewController.class] ||
            !fits(class_getInstanceMethod(masterClass,sel_registerName("clearAll")),"v",NO) ||
            !fits(class_getInstanceMethod(listClass,sel_registerName("masterList")),"@",NO)) {
            NSLog(@"[LockClear] incompatible list; preserving both shortcuts"); return;
        }
        hosts = [NSHashTable weakObjectsHashTable];
        managed = [NSHashTable weakObjectsHashTable];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightSemibold];
        glyph = [UIImage systemImageNamed:@"trash.fill" withConfiguration:cfg];
        if (!glyph) return;
        preferences();
        tapAction = sel_registerName("jblc110_clearFromSingleTap:");
        if (!class_addMethod(hostClass,tapAction,(IMP)tapped,"v@:@")) return;
        BOOL press = installMethod(hostClass,"handleButtonPress:","v",YES,(IMP)onPress,&pressOrig);
        if (!press) press = installMethod(NSClassFromString(@"CSQuickActionsViewController"),"fireActionForButton:","v",YES,(IMP)onPress,&pressOrig);
        if (!press) { NSLog(@"[LockClear] press method unavailable; leaving shortcuts unchanged"); return; }
        installMethod(listClass,"viewDidLoad","v",NO,(IMP)rememberList,&listLoadOrig);
        installMethod(buttonClass,"clickInteractionShouldBegin:","Bc",YES,(IMP)shouldClick,&clickOrig);
        installMethod(buttonClass,"accessibilityActivate","Bc",NO,(IMP)onVoice,&voiceOrig);
        installMethod(buttonClass,"_updateStyle","v",NO,(IMP)onStyle,&styleOrig);
        if (!installMethod(hostClass,"layoutSubviews","v",NO,(IMP)onLayout,&layoutOrig)) return;
        ready = YES;
        static int token;
        notify_register_dispatch("com.jiboteng.lockclear/ReloadPrefs",&token,dispatch_get_main_queue(),^(int t) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC/5),dispatch_get_main_queue(),^{
                @try {preferences();} @catch (NSException *e) { NSLog(@"[LockClear] preferences unavailable"); }
            });
        });
        refreshExistingViews();
        NSLog(@"[LockClear] CoverSheet ready");
    } @catch (NSException *e) { NSLog(@"[LockClear] setup skipped"); }
}
__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
        dispatch_async(dispatch_get_main_queue(),^{install(8);});
    }
}

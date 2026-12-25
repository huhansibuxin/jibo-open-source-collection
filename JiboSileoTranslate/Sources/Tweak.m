#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "JBSReader.h"
#import "JBSPlatform.h"
#import "JBSSettings.h"
static NSString *const JBSConsentKey=@"com.jiboteng.sileotranslate.consent.providers.v4";
static char JBSStateKey;
static NSString *JBSProviderSummary(void) {
    JBSTranslationProviderMask mask=JBSSettingsTranslationProviders();
    NSMutableArray *names=[NSMutableArray array];
    if (mask & JBSTranslationProviderBing) [names addObject:@"必应翻译公共接口（免密钥）"];
    if (mask & JBSTranslationProviderMyMemory) [names addObject:@"MyMemory 公共接口"];
    if (!names.count) [names addObject:@"（所有服务开关都已关闭）"];
    return [names componentsJoinedByString:@"、"];
}
static BOOL JBSNamed(id object,NSString *name) {
    for (Class cls=[object class]; cls; cls=class_getSuperclass(cls)) {
        NSString *actual=NSStringFromClass(cls);
        if ([actual isEqualToString:[@"Sileo." stringByAppendingString:name]] || [actual isEqualToString:name]) return YES;
    }
    return NO;
}
static id JBSGetObject(id object,SEL selector) {
    if (![object respondsToSelector:selector]) return nil;
    NSMethodSignature *sig=[object methodSignatureForSelector:selector];
    if (sig.numberOfArguments!=2 || sig.methodReturnType[0]!='@') return nil;
    return ((id (*)(id,SEL))objc_msgSend)(object,selector);
}
static UIButton *JBSFindPurchase(UIView *view,NSUInteger *budget) {
    if (!*budget) return nil; --*budget;
    if ([view isKindOfClass:UIButton.class] && JBSNamed(view,@"PackageQueueButton") && [view.superview isKindOfClass:UIStackView.class] && [[(UIStackView *)view.superview arrangedSubviews] containsObject:view]) return (UIButton *)view;
    for (UIView *child in view.subviews) { UIButton *found=JBSFindPurchase(child,budget); if (found) return found; }
    return nil;
}
static UIView *JBSFindTab(UIView *view,NSUInteger *budget) {
    if (!*budget) return nil; --*budget;
    if (JBSNamed(view,@"DepictionTabView")) return view;
    for (UIView *child in view.subviews) { UIView *found=JBSFindTab(child,budget); if (found) return found; }
    return nil;
}
static BOOL JBSIsBody(UIView *view) {
    for (NSString *name in @[@"DepictionMarkdownView",@"DepictionMarkdownViewSlow",@"DepictionLabelView",@"DepictionHeaderView",@"DepictionSubheaderView",@"DepictionTableTextView"]) if (JBSNamed(view,name)) return YES;
    return NO;
}
static void JBSCollect(UIView *view,BOOL body,NSMutableArray *blocks,NSUInteger *budget) {
    if (!*budget || view.hidden || view.alpha<0.01) return; --*budget;
    if ([view isKindOfClass:UIControl.class] || JBSNamed(view,@"DepictionWebView")) return;
    body=body || JBSIsBody(view);
    NSString *text=nil;
    if (body) {
        if ([view isKindOfClass:UILabel.class]) text=[(UILabel *)view text];
        else if ([view isKindOfClass:UITextView.class] && ![(UITextView *)view isEditable]) text=[(UITextView *)view text];
        else if (JBSNamed(view,@"CSTextView")) {
            id value=JBSGetObject(view,NSSelectorFromString(@"attributedText"));
            if ([value isKindOfClass:NSAttributedString.class]) text=[value string];
        } else if (JBSNamed(view,@"CSTextRenderView")) {
            // Sileo's Swift attributedText is NOT necessarily @objc. Its setter
            // explicitly publishes the same plain string as accessibilityLabel.
            text=view.accessibilityLabel;
        }
    }
    if (text.length) {
        NSString *trimmed=[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length) [blocks addObject:trimmed];
        return;
    }
    for (UIView *child in view.subviews) JBSCollect(child,body,blocks,budget);
}
@interface JBSSileoState : NSObject
@property(nonatomic,weak) UIViewController *controller;
@property(nonatomic,strong) UIButton *button;
@property(nonatomic) BOOL attaching;
@property(nonatomic) NSUInteger settingsGeneration;
@property(nonatomic) BOOL settingsEnabled;
@property(nonatomic,copy) NSString *disableToken;
@property(nonatomic) JBSTranslationProviderMask settingsProviders;
@property(nonatomic,weak) UIViewController *ownedModal;
@property(nonatomic,weak) JBSReaderController *reader;
- (void)settingsChanged;
- (void)attach;
- (void)tap;
@end
static NSHashTable *JBSStates;
@implementation JBSSileoState
- (void)settingsChanged {
    BOOL enabled=JBSSettingsEnabled();
    NSString *token=JBSSettingsDisableToken();
    JBSTranslationProviderMask providers=JBSSettingsTranslationProviders();
    BOOL coreChanged=self.settingsEnabled!=enabled || ![self.disableToken isEqualToString:token];
    BOOL providersChanged=self.settingsProviders!=providers;
    if (!coreChanged && !providersChanged) { if (enabled) [self attach]; return; }
    self.settingsProviders=providers;
    // Any provider change invalidates old readers, consent alerts and retries.
    // The durable token also catches a coalesced provider OFF/ON round trip.
    self.settingsEnabled=enabled; self.disableToken=token;
    ++self.settingsGeneration;
    UIButton *button=self.button; self.button=nil;
    // Remove only the button we own, never the purchase/install control.
    if ([button.superview isKindOfClass:UIStackView.class]) [(UIStackView *)button.superview removeArrangedSubview:button];
    [button removeFromSuperview];
    [self.reader disableTranslation];
    UIViewController *modal=self.ownedModal;
    if (modal && self.controller.presentedViewController==modal) [modal dismissViewControllerAnimated:NO completion:nil];
    self.ownedModal=nil; self.reader=nil;
    if (enabled) [self attach];
}
- (void)showMessage:(NSString *)message {
    if (self.controller.presentedViewController) return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"季伯 sileo 翻译" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self.controller presentViewController:alert animated:YES completion:nil];
}
- (void)attach {
    if (!JBSSettingsEnabled() || self.attaching || !self.controller.isViewLoaded || self.button.superview) return;
    self.attaching=YES;
    NSUInteger budget=1200; UIButton *purchase=JBSFindPurchase(self.controller.view,&budget);
    if (purchase) {
        UIStackView *stack=(UIStackView *)purchase.superview;
        NSUInteger index=[stack.arrangedSubviews indexOfObject:purchase];
        if (index!=NSNotFound) {
            UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
            [button setTitle:@"译" forState:UIControlStateNormal];
            button.titleLabel.font=[UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
            button.tintColor=purchase.tintColor;
            button.backgroundColor=[button.tintColor colorWithAlphaComponent:0.12];
            button.layer.cornerRadius=20; button.accessibilityLabel=@"翻译当前插件介绍";
            button.accessibilityHint=@"打开中文阅读面板；长按可撤回联网同意";
            button.accessibilityIdentifier=@"com.jiboteng.sileotranslate.button";
            [button addTarget:self action:@selector(tap) forControlEvents:UIControlEventTouchUpInside];
            [button addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(options:)]];
            [button.widthAnchor constraintEqualToConstant:40].active=YES;
            [button.heightAnchor constraintEqualToConstant:40].active=YES;
            [button setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            self.button=button;
            [stack insertArrangedSubview:button atIndex:index];
        }
    }
    self.attaching=NO;
}
- (void)openReader:(NSString *)text providers:(JBSTranslationProviderMask)allowed controlToken:(NSString *)token {
    JBSSettingsReload();
    [self settingsChanged];
    if (!JBSSettingsEnabled()) { [self settingsChanged]; return; }
    UIViewController *vc=self.controller;
    if (!vc.view.window || vc.presentedViewController) return;
    if (allowed!=JBSSettingsTranslationProviders() || ![token isEqualToString:JBSSettingsDisableToken()]) return;
    id granted=[NSUserDefaults.standardUserDefaults objectForKey:JBSConsentKey];
    if (!allowed || ![granted isKindOfClass:NSNumber.class] || [granted unsignedIntegerValue]!=allowed) return;
    JBSReaderController *reader=[[JBSReaderController alloc] initWithText:text providers:allowed controlToken:token];
    UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:reader];
    self.reader=reader; self.ownedModal=nav;
    nav.modalPresentationStyle=UIModalPresentationPageSheet;
    if (@available(iOS 15.0,*)) nav.sheetPresentationController.prefersGrabberVisible=YES;
    [vc presentViewController:nav animated:YES completion:nil];
}
- (void)tap {
    JBSSettingsReload();
    [self settingsChanged];
    if (!JBSSettingsEnabled()) { [self settingsChanged]; return; }
    UIViewController *vc=self.controller;
    if (!vc.view.window || vc.presentedViewController) return;
    NSUInteger budget=1600; UIView *root=JBSFindTab(vc.view,&budget);
    if (!root) root=vc.view;
    NSMutableArray *blocks=[NSMutableArray array]; budget=2000;
    JBSCollect(root,NO,blocks,&budget);
    NSString *text=[blocks componentsJoinedByString:@"\n\n"];
    if (!budget) { [self showMessage:@"页面结构过于复杂，未发送任何文字。请换一个较短的详情页。" ]; return; }
    if (!text.length) { [self showMessage:@"未找到当前详情页的原生正文。请等页面加载完成再点；图片文字、视频和外部网页暂不支持。" ]; return; }
    if ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>10000) { [self showMessage:@"当前正文超过 10000 字节。首版暂不支持超长页面，未发送文字。" ]; return; }
    NSUInteger providerMask=JBSSettingsTranslationProviders();
    NSString *operationToken=[JBSSettingsDisableToken() copy];
    if (!providerMask) { [self showMessage:@"翻译服务开关都关着：请先在设置里打开「必应翻译」或「MyMemory」再点“译”。未发送任何文字。"]; return; }
    id granted=[NSUserDefaults.standardUserDefaults objectForKey:JBSConsentKey];
    if ([granted respondsToSelector:@selector(unsignedIntegerValue)] && [granted unsignedIntegerValue]==providerMask) { [self openReader:text providers:providerMask controlToken:operationToken]; return; }
    NSString *providers=JBSProviderSummary();
    NSString *consentMessage=[NSString stringWithFormat:@"当前启用服务：%@\n\n详情/更新日志正文只会发送至实际被尝试的免费翻译服务（必应 / MyMemory），不需要任何账号或密钥。前一个服务失败时才会按顺序尝试下一个。服务方可能保存或复用提交文本，请勿发送敏感内容。\n\n不会读取账号、购买凭据或其他页面；仅翻译原生正文，不含图片。长按“译”可撤回所有服务的联网同意。",providers];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"允许联网翻译？" message:consentMessage preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf=self;
    NSUInteger generation=self.settingsGeneration;
    [alert addAction:[UIAlertAction actionWithTitle:@"同意并翻译" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        JBSSettingsReload();
        [weakSelf settingsChanged];
        if (!JBSSettingsEnabled() || weakSelf.settingsGeneration!=generation || JBSSettingsTranslationProviders()!=providerMask || ![operationToken isEqualToString:JBSSettingsDisableToken()]) return;
        [NSUserDefaults.standardUserDefaults setObject:@(providerMask) forKey:JBSConsentKey];
        // Present after the consent sheet's dismissal transition. Disabling or
        // toggling off/on invalidates this pending operation permanently.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.4*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            JBSSettingsReload();
            [weakSelf settingsChanged];
            if (weakSelf.settingsGeneration==generation && JBSSettingsTranslationProviders()==providerMask && [operationToken isEqualToString:JBSSettingsDisableToken()]) [weakSelf openReader:text providers:providerMask controlToken:operationToken];
        });
    }]];
    self.ownedModal=alert;
    [vc presentViewController:alert animated:YES completion:nil];
}
- (void)options:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state!=UIGestureRecognizerStateBegan) return;
    [NSUserDefaults.standardUserDefaults removeObjectForKey:JBSConsentKey];
    [self showMessage:@"已撤回所有翻译服务的联网同意，下次翻译会重新询问。\n\n季伯 sileo 翻译 0.1.0-beta7\n当前为原生正文中文阅读面板，不会改动购买或安装按钮。" ];
}
@end
static void (*JBSOriginalLayout)(id,SEL);
static void JBSLayout(id object,SEL selector) {
    JBSOriginalLayout(object,selector);
    if (!NSThread.isMainThread) return;
    JBSSileoState *state=objc_getAssociatedObject(object,&JBSStateKey);
    if (!state) {
        state=[JBSSileoState new]; state.controller=object;
        state.settingsEnabled=JBSSettingsEnabled(); state.settingsProviders=JBSSettingsTranslationProviders(); state.disableToken=JBSSettingsDisableToken();
        [JBSStates addObject:state];
        objc_setAssociatedObject(object,&JBSStateKey,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [state attach];
}
static void JBSRefreshSettings(void) {
    JBSSettingsReload();
    for (JBSSileoState *state in JBSStates.allObjects) [state settingsChanged];
}
static void JBSSettingsNotification(CFNotificationCenterRef center,void *observer,CFStringRef name,const void *object,CFDictionaryRef info) {
    (void)center; (void)observer; (void)name; (void)object; (void)info;
    dispatch_async(dispatch_get_main_queue(),^{ JBSRefreshSettings(); });
}
static void JBSInstall(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"org.coolstar.SileoStore"]) return;
    NSOperatingSystemVersion v=NSProcessInfo.processInfo.operatingSystemVersion;
    if (!JBSOSAllowed(v.majorVersion,v.minorVersion,v.patchVersion)) return;
    Class cls=NSClassFromString(@"Sileo.PackageViewController");
    if (!cls) cls=NSClassFromString(@"_TtC5Sileo21PackageViewController");
    if (!cls || ![cls isSubclassOfClass:UIViewController.class]) return;
    SEL selector=@selector(viewDidLayoutSubviews);
    Method method=class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method)!=2) return;
    JBSStates=[NSHashTable weakObjectsHashTable];
    JBSSettingsReload();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,JBSSettingsNotification,JBSSettingsDarwinNotification,NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *notification) {
        (void)notification; JBSRefreshSettings();
    }];
    JBSOriginalLayout=(void (*)(id,SEL))method_getImplementation(method);
    const char *types=method_getTypeEncoding(method);
    // Never mutate UIViewController's inherited implementation globally.
    if (!class_addMethod(cls,selector,(IMP)JBSLayout,types)) class_replaceMethod(cls,selector,(IMP)JBSLayout,types);
}
__attribute__((constructor)) static void JBSLoad(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ JBSInstall(); });
}

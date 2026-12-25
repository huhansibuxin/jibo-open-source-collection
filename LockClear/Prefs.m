#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

@protocol JBLCPageAPI
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
@end
static NSBundle *panel;
static IMP pageLoadOrig;
static Ivar rows;
static char backup;
static NSBundle *resources(id self,SEL cmd){return panel;}
static NSArray *specs(id self,SEL cmd){
    NSArray *items=rows ? object_getIvar(self,rows) : objc_getAssociatedObject(self,&backup);
    if(!items){
        items=[(id<JBLCPageAPI>)self loadSpecifiersFromPlistName:@"Root" target:self];
        if(items){
            if(rows)object_setIvarWithStrongDefault(self,rows,items);
            else objc_setAssociatedObject(self,&backup,items,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    return items;
}

static UITableView *findTable(UIView *view){
    if([view isKindOfClass:UITableView.class]) return (UITableView *)view;
    for(UIView *child in view.subviews){UITableView *table=findTable(child);if(table)return table;}
    return nil;
}
static void pageDidLoad(id self,SEL cmd){
    if(pageLoadOrig)((void(*)(id,SEL))pageLoadOrig)(self,cmd);
    UIViewController *owner=(UIViewController *)self;
    owner.view.tintColor=UIColor.systemIndigoColor;
    UITableView *table=findTable(owner.view);
    if(!table || table.tableHeaderView) return;
    CGFloat width=MAX(300,table.bounds.size.width);
    UIView *header=[[UIView alloc] initWithFrame:CGRectMake(0,0,width,160)];
    header.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    UIImageView *icon=[[UIImageView alloc] initWithImage:[UIImage imageNamed:@"HeaderIcon.png" inBundle:panel compatibleWithTraitCollection:nil]];
    icon.frame=CGRectMake((width-64)/2,12,64,64);
    icon.layer.cornerRadius=15;
    icon.clipsToBounds=YES;
    icon.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleRightMargin;
    [header addSubview:icon];
    UILabel *title=[[UILabel alloc] initWithFrame:CGRectMake(16,88,width-32,28)];
    title.text=@"季伯一键清通知";
    title.font=[UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    title.textColor=UIColor.labelColor;
    title.textAlignment=NSTextAlignmentCenter;
    title.adjustsFontSizeToFitWidth=YES;
    title.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    [header addSubview:title];
    UILabel *subtitle=[[UILabel alloc] initWithFrame:CGRectMake(16,121,width-32,20)];
    subtitle.text=@"轻点即清 · 锁屏更清爽";
    subtitle.font=[UIFont systemFontOfSize:13];
    subtitle.textColor=UIColor.secondaryLabelColor;
    subtitle.textAlignment=NSTextAlignmentCenter;
    subtitle.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    [header addSubview:subtitle];
    table.tableHeaderView=header;
}

static void closeSponsor(id self,SEL cmd){
    [(UIViewController *)self dismissViewControllerAnimated:YES completion:nil];
}
static void showSponsor(id self,SEL cmd){
    UIViewController *owner=(UIViewController *)self;
    if(owner.presentedViewController) return;
    UIViewController *vc=[[UIViewController alloc] init];
    vc.modalPresentationStyle=UIModalPresentationOverFullScreen;
    vc.modalTransitionStyle=UIModalTransitionStyleCrossDissolve;
    vc.view.backgroundColor=[UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop=[[UIControl alloc] init];
    backdrop.translatesAutoresizingMaskIntoConstraints=NO;
    backdrop.backgroundColor=UIColor.clearColor;
    [backdrop addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card=[[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints=NO;
    card.backgroundColor=UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius=20;
    card.layer.masksToBounds=YES;
    [vc.view addSubview:card];

    UILabel *title=[[UILabel alloc] init];
    title.text=@"赞助一下（喝杯饮料）";
    title.font=[UIFont boldSystemFontOfSize:17];
    title.textAlignment=NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints=NO;
    [card addSubview:title];

    UIImage *qrImage=[UIImage imageNamed:@"SponsorQR.png" inBundle:panel compatibleWithTraitCollection:nil];
    UIImageView *qr=[[UIImageView alloc] initWithImage:qrImage];
    qr.contentMode=UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius=8;
    qr.layer.masksToBounds=YES;
    qr.translatesAutoresizingMaskIntoConstraints=NO;
    qr.isAccessibilityElement=YES;
    qr.accessibilityLabel=@"微信赞助收款码";
    [card addSubview:qr];

    UILabel *hint=[[UILabel alloc] init];
    hint.text=@"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款";
    hint.font=[UIFont systemFontOfSize:13];
    hint.textColor=UIColor.secondaryLabelColor;
    hint.textAlignment=NSTextAlignmentCenter;
    hint.numberOfLines=0;
    hint.translatesAutoresizingMaskIntoConstraints=NO;
    [card addSubview:hint];

    UIButton *close=[UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    close.accessibilityHint=@"关闭赞助面板";
    [close addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints=NO;
    [card addSubview:close];

    UILayoutGuide *safe=vc.view.safeAreaLayoutGuide;
    NSLayoutConstraint *cardWidth=[card.widthAnchor constraintEqualToConstant:300];
    cardWidth.priority=999;
    NSLayoutConstraint *qrHeight=[qr.heightAnchor constraintEqualToConstant:272];
    qrHeight.priority=999;
    NSLayoutConstraint *compactQR=[qr.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor constant:-240];
    [NSLayoutConstraint activateConstraints:@[
        [backdrop.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor],
        [backdrop.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor],
        [backdrop.topAnchor constraintEqualToAnchor:vc.view.topAnchor],
        [backdrop.bottomAnchor constraintEqualToAnchor:vc.view.bottomAnchor],
        [card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        cardWidth,
        [card.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-32],
        [card.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:12],
        [card.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-12],
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:200],
        qrHeight,
        compactQR,
        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20],
        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10]
    ]];
    [owner presentViewController:vc animated:YES completion:nil];
}
static void joinQQGroup(id self,SEL cmd){
    NSString *address=@"mqqapi://card/show_pslcard?src_type=internal&version=1&uin=934601686&card_type=group&source=qrcode";
    NSURL *qq=[NSURL URLWithString:address];
    void (^openWeb)(void)=^{
        NSURL *web=[NSURL URLWithString:@"https://qun.qq.com/"];
        if(web) [[UIApplication sharedApplication] openURL:web options:@{} completionHandler:nil];
    };
    if(!qq){openWeb();return;}
    [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok){if(!ok)openWeb();}];
}

// Register only our own page when Preferences opens this bundle.
__attribute__((constructor)) static void registerPage(void){
    @autoreleasepool {
        Dl_info path={0};
        if(!dladdr(&backup,&path)||!path.dli_fname)return;
        NSString *file=[NSString stringWithUTF8String:path.dli_fname];
        panel=[NSBundle bundleWithPath:file.stringByDeletingLastPathComponent];
        Class parent=NSClassFromString(@"PSListController");
        if(!panel||!parent)return;
        rows=class_getInstanceVariable(parent,"_specifiers");
        Class cls=objc_allocateClassPair(parent,"JBLCClearRootController",0);
        if(!cls)return;
        Method loaded=class_getInstanceMethod(parent,@selector(viewDidLoad));
        pageLoadOrig=loaded ? method_getImplementation(loaded) : NULL;
        BOOL ok=pageLoadOrig && class_addMethod(cls,@selector(viewDidLoad),(IMP)pageDidLoad,method_getTypeEncoding(loaded))&&
            class_addMethod(cls,sel_registerName("specifiers"),(IMP)specs,"@@:")&&
            class_addMethod(cls,sel_registerName("bundle"),(IMP)resources,"@@:")&&
            class_addMethod(cls,sel_registerName("showSponsor"),(IMP)showSponsor,"v@:")&&
            class_addMethod(cls,sel_registerName("closeSponsorPanel"),(IMP)closeSponsor,"v@:")&&
            class_addMethod(cls,sel_registerName("joinQQGroup"),(IMP)joinQQGroup,"v@:");
        if(!ok){objc_disposeClassPair(cls);return;}
        objc_registerClassPair(cls);
    }
}

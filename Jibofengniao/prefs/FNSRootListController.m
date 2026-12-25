// FNSRootListController.m — 设置页（运行时注册，与"季伯传感器"同一套成熟写法）
//
// 关键约束（上次踩过的坑，这里直接规避）：
//   1) PSListController 的表格行数读的是它自己缓存的 _specifiers ivar，
//      只覆盖 -specifiers 不写回 ivar 就会得到"表在、0 行"的空白页。
//   2) 必须实现 -bundle，否则 loadSpecifiersFromPlistName: 拿不到 Root.plist。
//   3) 不静态声明假的 PSListController（ivar 布局会错位），全部运行时注册。
//   4) 不 import Preferences 私有头（RootHide Theos 没有 stub，链接会失败）。
//   5) 不能用 performSelector 转发（ARC + -Werror 下直接编译失败）。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#import "FNSShared.h"

static NSBundle *g_panel;
static Ivar      g_rows;
static char      g_rows_fallback;
static IMP       g_viewWillAppearOrig;

extern uint32_t FNSNetBlockedCount(void);

@interface NSObject (FNSPrefsRuntime)
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (id)propertyForKey:(NSString *)key;
@end

// 报告可能出现在三个位置：cfprefsd、共享 plist、以及（仅 App）沙盒 Documents。
// 这里按"先 cfprefsd 再文件"读，读不到才算没有。
static NSArray *FNSReportDirs(void) {
    return @[@"/var/mobile/Library/Preferences",
             @"/var/jb/var/mobile/Library/Preferences",
             @"/var/jb/tmp"];
}

static NSDictionary *FNSReadReportKey(NSString *key) {
    CFStringRef d = CFStringCreateWithCString(NULL, FNS_STATUS, kCFStringEncodingUTF8);
    CFPreferencesAppSynchronize(d);
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, d);
    CFRelease(d);
    id obj = CFBridgingRelease(v);
    if ([obj isKindOfClass:NSDictionary.class]) return obj;

    for (NSString *dir in FNSReportDirs()) {
        NSString *p = [dir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"local.jibo.fengniao.overspeed.report-%@.plist", key]];
        NSDictionary *all = [NSDictionary dictionaryWithContentsOfFile:p];
        id f = [all isKindOfClass:NSDictionary.class] ? all[key] : nil;
        if ([f isKindOfClass:NSDictionary.class]) return f;
    }
    return nil;
}

static NSString *FNSDescribeReport(NSDictionary *r, BOOL selfReport) {
    if (!r) return nil;
    NSNumber *ts = r[@"ts"];
    NSString *when = @"?";
    if ([ts isKindOfClass:NSNumber.class]) {
        NSDateFormatter *f = [[NSDateFormatter alloc] init];
        f.dateFormat = @"MM-dd HH:mm:ss";
        when = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:ts.doubleValue]];
    }
    NSArray *bad = [r[@"bad"] isKindOfClass:NSArray.class] ? r[@"bad"] : @[];
    NSString *badText = bad.count ? [bad componentsJoinedByString:@"\n  "] : @"无";
    NSString *arch = selfReport ? @"（Settings 进程只可能有定位类 2 条）" : @"";
    return [NSString stringWithFormat:
        @"%@ %@（exec %@）\n"
         "已挂 Hook：%@ / %@ %@\n"
         "缺失：%@ · 类型不符：%@\n"
         "当前掩码：0x%x · 已拦上报：%@ 次\n"
         "PID：%@ · 报告时间：%@\n"
         "未挂上的接口：\n  %@\n"
         "同名关联类：\n  %@",
        r[@"bundle"] ?: @"?", r[@"appVer"] ?: @"?",
        r[@"exec"] ?: @"?",
        r[@"installed"] ?: @"?", r[@"total"] ?: @"?", arch,
        r[@"missing"] ?: @"?", r[@"mismatch"] ?: @"?",
        [r[@"mask"] unsignedIntValue], r[@"netBlocked"] ?: @"0",
        r[@"pid"] ?: @"?", when,
        badText,
        [r[@"related"] length] ? r[@"related"] : @"（无）"];
}

// ------------------------------------------------------------------ bundle
static NSBundle *fns_bundle(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return g_panel;
}

// ------------------------------------------------------------------ 列表
static NSArray *fns_specifiers(id self, SEL _cmd) {
    (void)_cmd;
    NSArray *items = g_rows ? object_getIvar(self, g_rows) : nil;
    if (items.count == 0) items = objc_getAssociatedObject(self, &g_rows_fallback);
    if (items.count > 0) return items;
    items = [(id)self loadSpecifiersFromPlistName:@"Root" target:self];
    if (items.count > 0) {
        if (g_rows) object_setIvarWithStrongDefault(self, g_rows, items);
        else objc_setAssociatedObject(self, &g_rows_fallback, items,
                                      OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return items;
}

// ------------------------------------------------------------------ 弹窗
static void fns_show(id self, NSString *title, NSString *message) {
    UIViewController *owner = (UIViewController *)self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                             message:message
                                                      preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [owner presentViewController:a animated:YES completion:nil];
}

static void fns_fail(id self, SEL _cmd, NSString *why);

// ------------------------------------------------------------------ 存取值
static id fns_read_pref(id self, SEL _cmd, id specifier) {
    (void)self; (void)_cmd;
    NSString *key = [(id)specifier propertyForKey:@"key"];
    if (![key isKindOfClass:NSString.class]) return nil;
    FNSConfig c = FNSReadConfig();
    if ([key isEqualToString:@"fns.enabled"])    return @(c.enabled);
    if ([key isEqualToString:@"fns.keepCourse"]) return @(c.keepCourse);
    if ([key isEqualToString:@"fns.maxSpeed"])   return @(c.maxSpeed);
    uint32_t bit = FNSBitForKey(key);
    if (bit) return @((c.mask & bit) != 0);
    return nil;
}

static void fns_set_pref(id self, SEL _cmd, id value, id specifier) {
    (void)_cmd;
    NSString *key = [(id)specifier propertyForKey:@"key"];
    if (![key isKindOfClass:NSString.class]) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value, CFSTR(FNS_DOMAIN));
    if (!CFPreferencesAppSynchronize(CFSTR(FNS_DOMAIN))) {
        fns_fail(self, _cmd, @"偏好同步失败");
        return;
    }
    // 写后独立读回校验
    id back = fns_read_pref(self, _cmd, specifier);
    if (back == nil || ![back isEqual:value]) {
        fns_fail(self, _cmd, @"读回校验失败");
        return;
    }
    FNSNotifyChange();
}

static void fns_fail(id self, SEL _cmd, NSString *why) {
    (void)_cmd;
    [(id)self reloadSpecifiers];
    fns_show(self, @"未能确认保存",
             [NSString stringWithFormat:@"%@。当前状态不确定，请重新进入设置确认。", why]);
}

// ------------------------------------------------------------------ 动作
static void fns_diagnose(id self, SEL _cmd) {
    (void)_cmd;
    NSDictionary *selfRep = FNSReadReportKey(@"SelfReport");
    NSDictionary *appRep = FNSReadReportKey(@"AppReport");
    FNSConfig c = FNSReadConfig();

    NSMutableString *m = [NSMutableString string];
    [m appendFormat:@"总开关：%@ · 保留航向：%@\n\n", c.enabled ? @"开" : @"关",
                    c.keepCourse ? @"是" : @"否"];

    if (selfRep) {
        [m appendString:@"【注入自检 · 本设置页进程】\n"];
        [m appendString:FNSDescribeReport(selfRep, YES)];
        [m appendString:@"\n\n（能看到这段，说明注入引擎本身工作正常）\n\n"];
    } else {
        [m appendString:@"【注入自检 · 本设置页进程】\n未加载。\n"
                    @"注：部分注入引擎本来就不往设置进程里注，这一段为空不代表插件没装。\n\n"];
    }

    if (appRep) {
        [m appendString:@"【蜂鸟众包进程】\n"];
        [m appendString:FNSDescribeReport(appRep, NO)];
        [m appendString:@"\n\n"];
        NSNumber *ok = appRep[@"installed"];
        if (ok.unsignedIntValue == 0) {
            [m appendString:@"一条都没挂上：多半是蜂鸟版本改了类名/方法名，"
                        @"把上面的「同名关联类」发我看，我按实际名字改。"];
        }
    } else {
        [m appendString:@"【蜂鸟众包进程】\n没有收到任何报告。\n"
                    @"要么插件没注入进蜂鸟（bundle id 不符、引擎没启用），"
                    @"要么装完没完整冷启动过 App。\n"
                    @"先杀掉蜂鸟后台、重开一次，再回来点这里。"];
    }
    fns_show(self, @"加载报告", m);
}

static void fns_about(id self, SEL _cmd) {
    (void)_cmd;
    fns_show(self, @"蜂鸟超速屏蔽 · 0.1.5",
             @"超速判定用的是 GPS 速度，不是陀螺仪，所以关传感器对它无效。\n\n本插件分三层：\n"
             @"A 定位层：把 CLLocation.speed 与其平均速度计算钉成 0\n"
             @"C 判定层：超速信号、累积点、提示弹窗全部断开\n"
             @"B 上报层：拦截 iOverSpeed 相关上报请求\n\n"
             @"注意：只能阻止新的判定与上报，服务器上已经存在的记录不会消失。");
}

static void fns_reset(id self, SEL _cmd) {
    (void)_cmd;
    UIViewController *owner = (UIViewController *)self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"恢复默认？"
        message:@"总开关关闭、各层恢复为启用、保留航向恢复。不会改动其他插件或系统设置。"
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak __typeof(owner) weakOwner = owner;
    [a addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDestructive
                                       handler:^(UIAlertAction *x) {
        (void)x;
        FNSConfig d = FNSTrueConfig();
        CFPreferencesSetAppValue(CFSTR("fns.enabled"),
                                 (__bridge CFPropertyListRef)@(d.enabled), CFSTR(FNS_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("fns.keepCourse"),
                                 (__bridge CFPropertyListRef)@(d.keepCourse), CFSTR(FNS_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("fns.maxSpeed"),
                                 (__bridge CFPropertyListRef)@(d.maxSpeed), CFSTR(FNS_DOMAIN));
        for (NSNumber *b in FNSAllBits()) {
            NSString *k = FNSKeyForBit(b.unsignedIntValue);
            if (!k) continue;
            CFPreferencesSetAppValue((__bridge CFStringRef)k,
                                     (__bridge CFPropertyListRef)@(YES), CFSTR(FNS_DOMAIN));
        }
        BOOL ok = CFPreferencesAppSynchronize(CFSTR(FNS_DOMAIN));
        FNSNotifyChange();
        id owner2 = weakOwner;
        if (!owner2) return;
        [(id)owner2 reloadSpecifiers];
        fns_show(owner2, ok ? @"已恢复默认" : @"同步失败",
                 ok ? @"默认值已写入并广播；已运行的 App 会在下一次定位更新时生效。"
                    : @"写入未能确认，请重新进入设置检查。");
    }]];
    [owner presentViewController:a animated:YES completion:nil];
}

// ------------------------------------------------------------------ 赞助 / QQ 群
// 这套面板与"季伯灯"设置页同一份实现：半透明蒙层 + 圆角卡片 + 收款码，
// 点蒙层或"关闭"都能收起；图片缺失时不是空白框，而是明说缺图。
static void fns_sponsor(id self, SEL _cmd) {
    (void)_cmd;
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    [backdrop addTarget:self action:@selector(closeSponsorPanel)
       forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"赞助一下（喝杯饮料）";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    NSBundle *panel = g_panel ?: [NSBundle bundleForClass:[self class]];
    UIImage *qrImage = [UIImage imageNamed:@"SponsorQR.png"
                                  inBundle:panel
             compatibleWithTraitCollection:nil];
    UIImageView *qr = [[UIImageView alloc] initWithImage:qrImage];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 8.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] init];
    hint.text = qrImage ? @"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款"
                        : @"收款码图片缺失，请重新安装插件后再试";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(closeSponsorPanel)
    forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:200.0],
        [qr.heightAnchor constraintEqualToConstant:272.0],

        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [(UIViewController *)self presentViewController:vc animated:YES completion:nil];
}

static void fns_close_sponsor(id self, SEL _cmd) {
    (void)_cmd;
    [(UIViewController *)self dismissViewControllerAnimated:YES completion:nil];
}

// 优先群名片深链，失败退回网页；两个 URL 都在运行时才建，不依赖 Info.plist 白名单
static void fns_join_qq(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal"
                                     @"&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (!qq) return;
    [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
        if (ok) return;
        NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
        if (web) [[UIApplication sharedApplication] openURL:web options:@{} completionHandler:nil];
    }];
}

// ------------------------------------------------------------------ 生命周期
static void fns_view_will_appear(id self, SEL _cmd, BOOL animated) {
    if (g_viewWillAppearOrig)
        ((void (*)(id, SEL, BOOL))g_viewWillAppearOrig)(self, _cmd, animated);
    [(id)self reloadSpecifiers];
}

// ------------------------------------------------------------------ 注册
__attribute__((constructor))
static void fns_register_prefs_page(void) {
    @autoreleasepool {
        Dl_info info = {0};
        if (!dladdr((void *)&fns_register_prefs_page, &info) || !info.dli_fname) return;
        NSString *exe = [NSString stringWithUTF8String:info.dli_fname];
        g_panel = [NSBundle bundleWithPath:exe.stringByDeletingLastPathComponent];
        if (!g_panel) return;

        Class parent = NSClassFromString(@"PSListController");
        if (!parent) return;
        if (NSClassFromString(@"FNSRootListController")) return;

        Class cls = objc_allocateClassPair(parent, "FNSRootListController", 0);
        if (!cls) return;

        g_rows = class_getInstanceVariable(parent, "_specifiers");
        Method vwa = class_getInstanceMethod(parent, @selector(viewWillAppear:));
        if (vwa) g_viewWillAppearOrig = method_getImplementation(vwa);

        struct { const char *sel; IMP imp; const char *types; } methods[] = {
            {"specifiers",                    (IMP)fns_specifiers,  "@@:"},
            {"bundle",                        (IMP)fns_bundle,      "@@:"},
            {"readPreferenceValue:",          (IMP)fns_read_pref,   "@@:@"},
            {"setPreferenceValue:specifier:", (IMP)fns_set_pref,    "v@:@@@"},
            {"diagnose",                      (IMP)fns_diagnose,    "v@:"},
            {"about",                         (IMP)fns_about,       "v@:"},
            {"resetSettings",                 (IMP)fns_reset,       "v@:"},
            {"showSponsor",                   (IMP)fns_sponsor,     "v@:"},
            {"closeSponsorPanel",             (IMP)fns_close_sponsor, "v@:"},
            {"joinQQGroup",                   (IMP)fns_join_qq,     "v@:"},
            {"fail:",                         (IMP)fns_fail,        "v@:@"},
        };
        for (size_t i = 0; i < sizeof(methods) / sizeof(methods[0]); ++i) {
            class_addMethod(cls, sel_registerName(methods[i].sel),
                            methods[i].imp, methods[i].types);
        }
        if (g_viewWillAppearOrig && vwa) {
            class_addMethod(cls, @selector(viewWillAppear:),
                            (IMP)fns_view_will_appear, method_getTypeEncoding(vwa));
        }
        objc_registerClassPair(cls);
    }
}
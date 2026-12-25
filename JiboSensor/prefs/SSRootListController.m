// SSRootListController.m — 设置页（运行时注册版）
//
// 为什么改成运行时注册而不是静态 @interface/@implementation：
//  1) 静态声明一个假的 PSListController 接口，编译期的 ivar 布局与真实类不一致，
//     任何实例变量访问都会错位，所以只能完全绕开静态声明。
//  2) PSListController 的表格行数走的是它自己缓存的 `_specifiers` ivar，
//     不是每次调用 -specifiers。如果只覆盖 -specifiers 而不把结果写回真实
//     ivar，就会得到「表在、但一行都不显示」的空白页。
//  3) 运行时可拿到真实 Ivar 偏移（class_getInstanceVariable），写回是安全的。
//
// 另外必须实现 -bundle：Preferences 用它定位 Root.plist。默认实现依赖
// bundleForClass:，在动态加载的 bundle 里可能拿不到，导致
// loadSpecifiersFromPlistName: 返回 nil。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#import "SSShared.h"

// 运行期解析到的真实 PSListController 方法（不静态声明，避免假声明）
static NSBundle *g_panel;          // 本设置 bundle
static Ivar      g_rows;           // PSListController 的真实 _specifiers ivar
static char      g_rows_fallback;  // 没有该 ivar 时的关联对象键
static IMP       g_viewWillAppearOrig;

@interface NSObject (SSPrefsRuntime)
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (id)propertyForKey:(NSString *)key;
@end

static NSDictionary *SSReadReport(void) {
    CFStringRef d = CFStringCreateWithCString(NULL, SS_STATUS, kCFStringEncodingUTF8);
    CFPreferencesAppSynchronize(d);
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("Report"), d);
    CFRelease(d);
    id obj = CFBridgingRelease(v);
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

// ------------------------------------------------------------------ bundle
static NSBundle *ss_bundle(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return g_panel;
}

// ------------------------------------------------------------------ 列表
// 读 → 空则加载 → 写回真实 ivar → 返回。写回这一步是显示与否的关键。
static NSArray *ss_specifiers(id self, SEL _cmd) {
    (void)_cmd;
    // 先读真实 ivar，读不到再读关联对象
    NSArray *items = g_rows ? object_getIvar(self, g_rows) : nil;
    if (items.count == 0)
        items = objc_getAssociatedObject(self, &g_rows_fallback);
    if (items.count > 0) return items;

    items = [(id)self loadSpecifiersFromPlistName:@"Root" target:self];
    if (items.count > 0) {
        if (g_rows) object_setIvarWithStrongDefault(self, g_rows, items);
        else objc_setAssociatedObject(self, &g_rows_fallback, items,
                                      OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return items;
}

// ------------------------------------------------------------------ 弹窗（先定义，供下面调用）
static void ss_show(id self, NSString *title, NSString *message) {
    UIViewController *owner = (UIViewController *)self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                             message:message
                                                      preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [owner presentViewController:a animated:YES completion:nil];
}

static void ss_fail(id self, SEL _cmd, NSString *why);

// ------------------------------------------------------------------ 存取值
static id ss_read_pref(id self, SEL _cmd, id specifier) {
    (void)self; (void)_cmd;
    NSString *key = [(id)specifier propertyForKey:@"key"];
    if (![key isKindOfClass:NSString.class]) return nil;
    SSConfig c = SSReadConfig();
    if ([key isEqualToString:@"ss.enabled"])     return @(c.enabled);
    if ([key isEqualToString:@"ss.springboard"]) return @(c.springboard);
    if ([key isEqualToString:@"ss.appsOnly"])    return @(c.appsOnly);
    uint32_t bit = SSBitForKey(key);
    if (bit) return @((c.mask & bit) != 0);
    return nil;
}

static void ss_set_pref(id self, SEL _cmd, id value, id specifier) {
    (void)_cmd;
    NSString *key = [(id)specifier propertyForKey:@"key"];
    if (![key isKindOfClass:NSString.class]) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value, CFSTR(SS_DOMAIN));
    if (!CFPreferencesAppSynchronize(CFSTR(SS_DOMAIN))) {
        ss_fail(self, _cmd, @"偏好同步失败");
        return;
    }
    // 写后独立读回校验：确认刚落盘的值能被重新读出
    id back = ss_read_pref(self, _cmd, specifier);
    if (back == nil || ![back isEqual:value]) {
        ss_fail(self, _cmd, @"读回校验失败");
        return;
    }
    SSNotifyChange();
}

static void ss_fail(id self, SEL _cmd, NSString *why) {
    (void)_cmd;
    [(id)self reloadSpecifiers];
    ss_show(self, @"未能确认保存",
            [NSString stringWithFormat:@"%@。当前生效状态不确定，请重新进入设置确认。", why]);
}

// ------------------------------------------------------------------ 动作
// 由 SSAppPicker.m 在运行时注册；这里只按名字取类，不做静态依赖
static void ss_pick_apps(id self, SEL _cmd) {
    (void)_cmd;
    UIViewController *owner = (UIViewController *)self;
    Class picker = NSClassFromString(@"SSAppPickerController");
    if (!picker) {
        ss_show(self, @"选择页未就绪",
                @"应用选择模块没有加载成功。这通常意味着 bundle 里的可执行体缺失；请重新安装插件后重试。");
        return;
    }
    UIViewController *vc = [[picker alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [owner presentViewController:nav animated:YES completion:nil];
}

static void ss_apps_summary(id self, SEL _cmd) {
    (void)_cmd;
    SSConfig c = SSReadConfig();
    NSArray *apps = SSReadAppList();
    if (!c.appsOnly) {
        ss_show(self, @"当前为全部应用生效",
                @"「只对选中应用生效」处于关闭状态，所有已注入的 App 都会被屏蔽。\n\n打开该开关后，只有你在「选择生效的应用」里勾选的 App 才会被屏蔽。");
        return;
    }
    if (apps.count == 0) {
        ss_show(self, @"白名单为空",
                @"「只对选中应用生效」已打开，但还没有勾选任何 App。\n\n此时不会屏蔽任何应用（按安全侧处理）。请进入「选择生效的应用」勾选。");
        return;
    }
    ss_show(self, [NSString stringWithFormat:@"已选中 %lu 个应用",
                   (unsigned long)apps.count],
            [apps componentsJoinedByString:@"\n"]);
}

static void ss_diagnose(id self, SEL _cmd) {
    (void)_cmd;
    NSDictionary *r = SSReadReport();
    if (!r) {
        ss_show(self, @"还没有收到任何进程的报告",
                @"说明插件尚未在任何可注入进程中加载，或该进程还没访问传感器接口。\n\n先打开一个会用到陀螺仪/加速度计的 App，再回来点一次。");
        return;
    }
    SSConfig c = SSReadConfig();
    NSNumber *mask = r[@"mask"];
    NSString *m = [NSString stringWithFormat:
        @"版本：%@\n进程：%@ (PID %@)\n已安装 Hook：%@ / %@\n缺失接口：%@\nABI 不符跳过：%@\n当前生效屏蔽位：0x%x\n\n总开关：%@\n白名单模式：%@\nSpringBoard：%@",
        r[@"version"] ?: @"?",
        r[@"bundle"] ?: @"?",
        r[@"pid"] ?: @"?",
        r[@"installed"] ?: @"?", r[@"total"] ?: @"?",
        r[@"missing"] ?: @"?", r[@"abi_skipped"] ?: @"?",
        mask ? mask.unsignedIntValue : 0u,
        c.enabled ? @"开" : @"关",
        c.appsOnly ? @"开" : @"关",
        c.springboard ? @"开" : @"关"];
    ss_show(self, @"最近一次加载报告", m);
}

static void ss_about(id self, SEL _cmd) {
    (void)_cmd;
    ss_show(self, @"季伯传感器 · 0.1.0",
            @"按进程屏蔽 CoreMotion 公共接口。\n\n• 总开关关闭时全部放行\n• 分项决定屏蔽哪些传感器\n• 可只对选中的应用生效（按 Bundle ID 精确匹配）\n• SpringBoard 默认不动，避免影响屏幕旋转与手势\n• 只影响注入到的进程，不切断硬件供电\n\n不在范围：私有/底层传感器调用、WKWebView 独立进程、ARKit、事先缓存的原 IMP。");
}

static void ss_reset(id self, SEL _cmd) {
    (void)_cmd;
    UIViewController *owner = (UIViewController *)self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"恢复默认？"
        message:@"总开关关闭、全部分项恢复为屏蔽状态、白名单模式关闭、SpringBoard 开关关闭。应用名单保留，不会改动其他插件或系统设置。"
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak __typeof(owner) weakOwner = owner;
    [a addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDestructive
                                       handler:^(UIAlertAction *x) {
        (void)x;
        SSConfig d = SSDefaultConfig();
        CFPreferencesSetAppValue(CFSTR("ss.enabled"),
                                 (__bridge CFPropertyListRef)@(d.enabled), CFSTR(SS_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("ss.springboard"),
                                 (__bridge CFPropertyListRef)@(d.springboard), CFSTR(SS_DOMAIN));
        CFPreferencesSetAppValue(CFSTR("ss.appsOnly"),
                                 (__bridge CFPropertyListRef)@(d.appsOnly), CFSTR(SS_DOMAIN));
        for (NSNumber *b in SSAllBits()) {
            NSString *k = SSKeyForBit(b.unsignedIntValue);
            if (!k) continue;
            CFPreferencesSetAppValue((__bridge CFStringRef)k,
                                     (__bridge CFPropertyListRef)@(YES), CFSTR(SS_DOMAIN));
        }
        BOOL ok = CFPreferencesAppSynchronize(CFSTR(SS_DOMAIN));
        SSNotifyChange();
        id owner2 = weakOwner;
        if (!owner2) return;
        [(id)owner2 reloadSpecifiers];
        ss_show(owner2, ok ? @"已恢复默认" : @"同步失败",
                ok ? @"默认值已写入并广播；已运行的 App 会在下一次读写传感器时生效。"
                   : @"写入未能确认，请重新进入设置检查。");
    }]];
    [owner presentViewController:a animated:YES completion:nil];
}

// ------------------------------------------------------------------ 生命周期
static void ss_view_will_appear(id self, SEL _cmd, BOOL animated) {
    if (g_viewWillAppearOrig)
        ((void (*)(id, SEL, BOOL))g_viewWillAppearOrig)(self, _cmd, animated);
    [(id)self reloadSpecifiers];
}

// ------------------------------------------------------------------ 注册
__attribute__((constructor))
static void ss_register_prefs_page(void) {
    @autoreleasepool {
        Dl_info info = {0};
        if (!dladdr((void *)&ss_register_prefs_page, &info) || !info.dli_fname) return;
        NSString *exe = [NSString stringWithUTF8String:info.dli_fname];
        g_panel = [NSBundle bundleWithPath:exe.stringByDeletingLastPathComponent];
        if (!g_panel) return;

        Class parent = NSClassFromString(@"PSListController");
        if (!parent) return;

        // 重复加载时直接复用，避免 allocateClassPair 失败
        if (NSClassFromString(@"SSRootListController")) return;

        Class cls = objc_allocateClassPair(parent, "SSRootListController", 0);
        if (!cls) return;

        g_rows = class_getInstanceVariable(parent, "_specifiers");

        Method vwa = class_getInstanceMethod(parent, @selector(viewWillAppear:));
        if (vwa) g_viewWillAppearOrig = method_getImplementation(vwa);

        struct { const char *sel; IMP imp; const char *types; } methods[] = {
            {"specifiers",                    (IMP)ss_specifiers,    "@@:"},
            {"bundle",                        (IMP)ss_bundle,        "@@:"},
            {"readPreferenceValue:",          (IMP)ss_read_pref,     "@@:@"},
            {"setPreferenceValue:specifier:", (IMP)ss_set_pref,      "v@:@@@"},
            {"pickApps",                      (IMP)ss_pick_apps,     "v@:"},
            {"appsSummary",                   (IMP)ss_apps_summary,  "v@:"},
            {"diagnose",                      (IMP)ss_diagnose,      "v@:"},
            {"about",                         (IMP)ss_about,         "v@:"},
            {"resetSettings",                 (IMP)ss_reset,         "v@:"},
            {"fail:",                         (IMP)ss_fail,          "v@:@"},
        };
        for (size_t i = 0; i < sizeof(methods) / sizeof(methods[0]); ++i) {
            class_addMethod(cls, sel_registerName(methods[i].sel),
                            methods[i].imp, methods[i].types);
        }
        if (g_viewWillAppearOrig && vwa) {
            // 用真实方法的类型编码，不硬编码 BOOL（'B' 与 'c' 在 64 位有差异）
            class_addMethod(cls, @selector(viewWillAppear:),
                            (IMP)ss_view_will_appear, method_getTypeEncoding(vwa));
        }
        objc_registerClassPair(cls);
    }
}
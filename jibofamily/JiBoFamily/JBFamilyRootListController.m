// JBFamilyRootListController.m
// 季伯全家桶 —— 统一设置入口
//
// 设置里只留一个「季伯全家桶」图标，进来是五个模块行，点哪行进哪个模块的设置页：
//   · 带设置包（.bundle）的模块：dlopen 同目录的兄弟设置包，直接 push 它自己的
//     PrincipalClass，页面代码零改动（液态玻璃 / 时间卡片 / 灵动岛）。
//   · 纯 plist 页面（没有设置包）的模块：把它们原来的 items 页复制进本包，
//     用 JBPlistPageController 渲染（季伯电池 / 跑马灯）。
// 各模块的偏好域、开关 key 都不变，单独安装时的设置全部沿用。

#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>

static NSString *const kJBMarqueeDomain = @"com.jiboteng.bordermarquee";

#pragma mark - 纯 plist 子页面

@interface JBPlistPageController : PSListController
@property (nonatomic, copy) NSString *pageName;
@end

@implementation JBPlistPageController

- (NSArray *)specifiers {
    if (_specifiers == nil) {
        _specifiers = [self loadSpecifiersFromPlistName:self.pageName target:self];
    }
    return _specifiers;
}

@end

#pragma mark - 根列表

@interface JBFamilyRootListController : PSListController
@end

@implementation JBFamilyRootListController

- (NSString *)jbResourcePath {
    return [[NSBundle bundleForClass:[self class]] bundlePath];
}

- (NSString *)jbPrefsDirectory {
    return [[self jbResourcePath] stringByDeletingLastPathComponent];
}

- (UIImage *)jbRowIcon:(NSString *)fileName {
    if (fileName.length == 0) return nil;
    NSString *path = [[self jbResourcePath] stringByAppendingPathComponent:fileName];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data == nil) return nil;
    // 传进来的都是 @3x 图，按 3 倍缩放加载，逻辑尺寸 29pt，正好是设置列表图标大小
    return [UIImage imageWithData:data scale:3.0];
}

- (PSSpecifier *)jbRow:(NSString *)title
                  icon:(NSString *)icon
                  page:(NSString *)page
                 props:(NSDictionary *)props {
    PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:title
                                                        target:self
                                                           set:NULL
                                                           get:NULL
                                                        detail:nil
                                                          cell:PSLinkCell
                                                          edit:nil];
    [spec setProperty:@YES forKey:@"enabled"];
    [spec setProperty:@YES forKey:@"isController"];
    [spec setProperty:page forKey:@"jbPage"];
    if (props != nil) {
        for (NSString *key in props) {
            [spec setProperty:[props objectForKey:key] forKey:key];
        }
    }
    UIImage *image = [self jbRowIcon:icon];
    if (image != nil) [spec setProperty:image forKey:@"icon"];
    return spec;
}

- (NSArray *)specifiers {
    if (_specifiers == nil) {
        NSMutableArray *list = [NSMutableArray array];

        PSSpecifier *modules = [PSSpecifier groupSpecifierWithName:@"模块"];
        [modules setProperty:@"五个插件已合并进同一个包，开关与参数跟单独安装时完全一致，旧设置自动沿用。点进任一模块即可单独设置，互不影响。"
                     forKey:@"footerText"];
        [list addObject:modules];

        [list addObject:[self jbRow:@"季伯电池" icon:@"RowBattery.png" page:@"battery" props:nil]];
        [list addObject:[self jbRow:@"液态玻璃" icon:@"RowLiquid.png" page:@"liquid"
                               props:@{@"jbBundle": @"LiquidAssPrefs",
                                       @"jbClass": @"LGPRootListController"}]];
        [list addObject:[self jbRow:@"时间卡片" icon:@"RowClock.png" page:@"clock"
                               props:@{@"jbBundle": @"WeatherClockPrefs",
                                       @"jbClass": @"WeatherClockPrefListController"}]];
        [list addObject:[self jbRow:@"跑马灯" icon:@"RowMarquee.png" page:@"marquee" props:nil]];
        [list addObject:[self jbRow:@"灵动岛" icon:@"RowIsland.png" page:@"island"
                               props:@{@"jbBundle": @"JiBoDaoPrefs",
                                       @"jbClass": @"JBDPrefListController"}]];

        PSSpecifier *about = [PSSpecifier groupSpecifierWithName:@"关于"];
        [about setProperty:@"季伯全家桶 1.0.0 · 作者 季伯腾 · 适配 iOS 15.0 – 17.3.1（无根 / 隐根）。改完任一模块需注销（respring）生效。"
                      forKey:@"footerText"];
        [list addObject:about];

        _specifiers = list;
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"季伯全家桶";
}

- (void)jbAlert:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// 兄弟设置包 → 控制器实例
- (UIViewController *)jbControllerForBundle:(NSString *)bundleName class:(NSString *)clsName {
    if (bundleName.length == 0) {
        [self jbAlert:@"模块加载失败" message:@"缺少设置包名。"];
        return nil;
    }
    NSString *bundlePath = [[self jbPrefsDirectory]
                            stringByAppendingPathComponent:[bundleName stringByAppendingString:@".bundle"]];
    NSBundle *bundle = [NSBundle bundleWithPath:bundlePath];
    if (bundle == nil) {
        [self jbAlert:@"模块加载失败"
                message:[NSString stringWithFormat:@"找不到 %@.bundle，请确认模块已随全家桶一起安装。", bundleName]];
        return nil;
    }

    NSError *error = nil;
    BOOL loaded = [bundle loadAndReturnError:&error];
    if (!loaded && ![bundle isLoaded]) {
        // 兜底：直接 dlopen 可执行文件，绕开 NSBundle 的签名/资源校验
        NSString *exePath = [[bundlePath stringByAppendingPathComponent:bundleName] copy];
        dlopen([exePath fileSystemRepresentation], RTLD_LAZY | RTLD_GLOBAL);
        loaded = [bundle isLoaded];
    }
    if (!loaded) {
        [self jbAlert:@"模块加载失败"
                message:[NSString stringWithFormat:@"%@ 设置包打不开：%@", bundleName,
                         error != nil ? [error localizedDescription] : @"未知原因"]];
        return nil;
    }

    Class cls = nil;
    if (clsName.length > 0) cls = NSClassFromString(clsName);
    if (cls == nil) cls = [bundle principalClass];
    if (cls == nil) {
        [self jbAlert:@"模块加载失败"
                message:[NSString stringWithFormat:@"%@ 没有可用的设置页控制器。", bundleName]];
        return nil;
    }

    UIViewController *controller = nil;
    @try {
        controller = [[cls alloc] init];
    } @catch (NSException *exception) {
        [self jbAlert:@"模块加载失败"
                message:[NSString stringWithFormat:@"%@ 初始化异常：%@", bundleName, [exception reason]]];
        return nil;
    }
    return controller;
}

- (UIViewController *)jbControllerForPage:(NSString *)page spec:(PSSpecifier *)spec {
    if ([page isEqualToString:@"battery"] || [page isEqualToString:@"marquee"]) {
        JBPlistPageController *controller = [[JBPlistPageController alloc] init];
        controller.pageName = [page isEqualToString:@"battery"] ? @"BatteryRoot" : @"MarqueeRoot";
        return controller;
    }
    return [self jbControllerForBundle:[spec propertyForKey:@"jbBundle"]
                                 class:[spec propertyForKey:@"jbClass"]];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self specifierAtIndexPath:indexPath];
    NSString *page = [spec propertyForKey:@"jbPage"];
    if (![page isKindOfClass:[NSString class]] || page.length == 0) {
        [super tableView:tableView didSelectRowAtIndexPath:indexPath];
        return;
    }

    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UIViewController *controller = [self jbControllerForPage:page spec:spec];
    if (controller == nil) return;

    controller.title = [spec name];
    if (self.navigationController != nil) {
        [self.navigationController pushViewController:controller animated:YES];
    }
}

@end

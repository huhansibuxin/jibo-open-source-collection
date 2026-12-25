//
//  JBRootListController.m
//  季伯状态栏 · PreferenceBundle 主控制器
//
//  1.0.34 起设置页改为标准 PreferenceBundle：入口 plist 的 entry 带
//  bundle / detail / isController，由 Preferences 框架加载本 bundle 并实例化本类；
//  specifiers 从 bundle 内 Root.plist 一次性构造（56 项，含 jbPage 分页标记）。
//
//  自定义网格 / 步进器 / hub 分页 / 子页切换仍由注入 Preferences 进程的
//  JiboBatteryPrefsActions.dylib 在 PSListController 基类 hook 上完成
//  （viewWillAppear / cellForRow / willDisplayCell），与本类无关。
//
//  这里不直接访问 PSListController 的 _specifiers ivar（避免私有头 ivar 偏移在
//  iOS15–17 间的 ABI 风险），而是走 super 的 specifiers getter 与 setSpecifiers:
//  读写同一个运行时 ivar，保证 Prefs dylib 的 setSpecifiers: 分页过滤对本类同样生效。
//

#import <Preferences/PSListController.h>

@interface JBRootListController : PSListController
@end

@implementation JBRootListController

- (NSArray *)specifiers {
    // 父类 getter 已缓存则直接返回（Prefs dylib 分页 setSpecifiers: 后也走这里）
    NSArray *existing = [super specifiers];
    if ([existing isKindOfClass:[NSArray class]] && existing.count > 0) {
        return existing;
    }
    // 首次进入：target=self，loadSpecifiersFromPlistName 会按本类所在 bundle
    // （JiboBatteryIcon.bundle）定位 Root.plist
    NSMutableArray *loaded = [self loadSpecifiersFromPlistName:@"Root" target:self];
    if ([loaded isKindOfClass:[NSArray class]] && loaded.count > 0) {
        [self setSpecifiers:loaded];
        return loaded;
    }
    return existing;
}

@end

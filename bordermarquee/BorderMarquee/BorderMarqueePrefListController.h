#import <UIKit/UIKit.h>

// 编译期桩头：PSListController / PSSpecifier 由系统 Preferences 框架在运行时提供。
@interface PSSpecifier : NSObject
- (id)propertyForKey:(NSString *)key;
@end

@interface PSListController : UIViewController {
    NSMutableArray *_specifiers;
}
- (NSMutableArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
@end

/// 设置面板控制器：界面由 bundle 的 Root.plist 驱动，这里只需一个 PSListController 子类作为 NSPrincipalClass
@interface BorderMarqueePrefListController : PSListController
@end

//
//  CamReplacePrefListController.h —— 拍照替换 设置页
//
//  编译期桩头：PSListController / PSSpecifier 由系统 Preferences 框架在运行时提供，
//  链接期走 -undefined dynamic_lookup，所以这里只声明用到的接口，不引私有头。
//

#import <UIKit/UIKit.h>

@interface PSSpecifier : NSObject
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)value forKey:(NSString *)key;
@end

@interface PSListController : UIViewController {
    NSMutableArray *_specifiers;
}
- (NSMutableArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (PSSpecifier *)specifierForID:(NSString *)identifier;
- (void)reloadSpecifiers;
- (void)reloadSpecifier:(PSSpecifier *)specifier;
@end

@interface CamReplacePrefListController : PSListController
@end

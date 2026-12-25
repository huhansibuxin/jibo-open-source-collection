#import <UIKit/UIKit.h>

// 编译期桩头：PSListController 由系统 Preferences 框架在运行时提供。
// 控制器子类只需要在编译期知道基类布局，链接阶段不强依赖该头。
@interface PSListController : UIViewController {
    NSMutableArray *_specifiers;
}
- (id)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
@end

#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>

// 系统 PSSpecifier 实际有 isGroupSpecifier（分组头判断），
// 但 theos 的 vendor 头没声明，这里补一个编译期声明，运行期直接走系统实现。
@interface PSSpecifier (JBOGroupCheck)
- (BOOL)isGroupSpecifier;
@end

// iOS 15–17 设置根页的私有控制器
@interface PSUIPrefsListController : PSListController
@end

@interface PSUIPrefsRootController : PSUIPrefsListController
@end

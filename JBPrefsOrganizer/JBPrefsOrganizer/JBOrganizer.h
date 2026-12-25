#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "JBOPrefsPrivate.h"

@interface JBOrganizer : NSObject

// 重排整张根页 specifier 表：摘掉插件 / 应用 / 系统应用入口，插入三个归类入口
// 返回 YES = 这次确实改动了表，调用方应让表格重载
+ (BOOL)organizeRoot:(PSListController *)root;

// 直接对一张 specifier 表做归类（取 specifiers 时调用，幂等）
+ (BOOL)organizeSpecifiers:(NSMutableArray *)specs;

// 分类页面取数据
+ (NSArray<PSSpecifier *> *)specifiersForCategory:(NSString *)category;

@end

// 三个分类页面（PSSpecifier 的 detail 必须是类，不能是实例）
@interface JBCategoryController : PSListController
- (NSString *)jboCategory;
@end

@interface JBTweakListController : JBCategoryController
@end

@interface JBAppListController : JBCategoryController
@end

@interface JBSystemListController : JBCategoryController
@end

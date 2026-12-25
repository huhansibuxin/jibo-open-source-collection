#import "JBOrganizer.h"
#import "JBCommon.h"
#import "JBOPrefsPrivate.h"

@implementation JBCategoryController

- (NSString *)jboCategory {
	return nil;
}

// 数据来自整理时缓存的原始 specifier。
// 取值方法必须「发现为空就先写回 _specifiers」——这是 PreferenceOrganizer2 验证过的写法：
// 设置框架建表时会先取一次 specifiers，只返回数组而不写回实例变量的话，
// 表格数据源依然读到空的 _specifiers，于是出现「标题有数量、页面全白」。
- (NSArray *)jboBuildSpecifiers {
	NSArray *cached = [JBOrganizer specifiersForCategory:[self jboCategory]];
	NSMutableArray *list = [NSMutableArray array];
	[list addObject:[PSSpecifier groupSpecifierWithName:@""]];
	if (cached.count) {
		[list addObjectsFromArray:cached];
		[list addObject:[PSSpecifier groupSpecifierWithName:[NSString stringWithFormat:@"共 %lu 项", (unsigned long)cached.count]]];
	} else {
		[list addObject:[PSSpecifier groupSpecifierWithName:@"这一组暂时是空的，回上一页稍等再进来"]];
	}
	return list;
}

- (NSArray *)specifiers {
	if (!_specifiers) {
		self.specifiers = [[self jboBuildSpecifiers] mutableCopy];
	}
	return _specifiers;
}

- (void)jboUpdateTitle {
	NSString *category = [self jboCategory];
	if ([category isEqualToString:JBOCategoryTweak])       self.title = JBOString(@"JBOTweakTitle", @"插件");
	else if ([category isEqualToString:JBOCategoryApp])    self.title = JBOString(@"JBOAppsTitle", @"应用");
	else if ([category isEqualToString:JBOCategorySystem]) self.title = JBOString(@"JBOSystemTitle", @"系统应用");
}

- (void)viewDidLoad {
	[super viewDidLoad];
	[self jboUpdateTitle];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[self jboUpdateTitle];
	self.specifiers = [[self jboBuildSpecifiers] mutableCopy];
	if ([self respondsToSelector:@selector(reloadSpecifiers)]) {
		[self reloadSpecifiers];
	}
}

@end

@implementation JBTweakListController
- (NSString *)jboCategory { return JBOCategoryTweak; }
@end

@implementation JBAppListController
- (NSString *)jboCategory { return JBOCategoryApp; }
@end

@implementation JBSystemListController
- (NSString *)jboCategory { return JBOCategorySystem; }
@end

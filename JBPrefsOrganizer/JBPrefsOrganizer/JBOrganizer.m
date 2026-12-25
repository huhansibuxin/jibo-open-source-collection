#import "JBOrganizer.h"
#import "JBCommon.h"
#import "JBOPrefsPrivate.h"
#import <objc/runtime.h>

// 归类的整体思路取自开源的 PreferenceOrganizer2（akemin-dayo/PreferenceOrganizer2）：
// 不逐条 remove/insert，而是「每次重载时，对整张 specifier 表重新算一遍」——
// 把属于插件 / 应用 / 系统应用的入口从表里摘掉，再把三个入口插回原位。
// 这样第三方入口无论分几批、什么时候到，下一次重载都能被完整收进来。
static NSMutableArray *_jbTweaks = nil;
static NSMutableArray *_jbApps = nil;
static NSMutableArray *_jbSystem = nil;
static BOOL _jbBusy = NO;

// 入口常常把 bundle 存成 bundle id 字符串而不是路径，这时去常见位置找一下
static NSString *JBOFindPrefBundlePath(NSString *bundleID) {
	if (![bundleID isKindOfClass:[NSString class]] || bundleID.length < 3) return nil;
	if ([bundleID rangeOfString:@".bundle"].location != NSNotFound) return bundleID;

	NSArray *dirs = @[
		JBOJBRootPath(@"Library/PreferenceBundles"),
		@"/Library/PreferenceBundles",
		@"/System/Library/PreferenceBundles",
		@"/System/Library/PrivateFrameworks/Preferences.framework",
		JBOJBRootPath(@"Library/PreferenceLoader/Preferences")
	];
	NSString *name = [bundleID stringByAppendingString:@".bundle"];
	for (NSString *dir in dirs) {
		NSString *p = [dir stringByAppendingPathComponent:name];
		if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
	}
	return nil;
}

// PSSpecifier 在部分系统版本上没有 isGroupSpecifier，直接发消息会 unrecognized selector。
static BOOL JBOIsGroupSpecifier(id spec) {
	if (!spec) return NO;
	SEL sel = NSSelectorFromString(@"isGroupSpecifier");
	Method m = class_getInstanceMethod(object_getClass(spec), sel);
	if (m) {
		BOOL (*imp)(id, SEL) = (BOOL (*)(id, SEL))method_getImplementation(m);
		return imp(spec, sel);
	}
	id cell = [spec propertyForKey:@"cell"];
	Class groupCell = objc_getClass("PSGroupCell");
	if (cell && object_isClass(cell) && (Class)cell == groupCell) return YES;
	id isGroup = [spec propertyForKey:@"isGroup"];
	if ([isGroup respondsToSelector:@selector(boolValue)]) return [isGroup boolValue];
	return NO;
}

@implementation JBOrganizer

#pragma mark - 分类判定

+ (NSString *)categoryForSpecifier:(PSSpecifier *)spec {
	if (!spec || JBOIsGroupSpecifier(spec)) return nil;

	NSString *path = nil;

	id detail = [spec propertyForKey:@"detail"];
	if (detail && object_isClass(detail)) {
		path = [NSBundle bundleForClass:(Class)detail].bundlePath;
	} else if ([detail isKindOfClass:[NSString class]] && [detail length]) {
		Class cls = NSClassFromString(detail);
		if (cls) path = [NSBundle bundleForClass:cls].bundlePath;
	}

	// 少数入口只挂 PSBundleController，没有 detail
	if (!path.length) {
		id bundle = [spec propertyForKey:@"bundle"];
		if ([bundle isKindOfClass:[NSBundle class]]) {
			path = [(NSBundle *)bundle bundlePath];
		} else if ([bundle respondsToSelector:@selector(bundlePath)]) {
			path = [bundle bundlePath];
		} else if ([bundle respondsToSelector:@selector(bundle)]) {
			id inner = [bundle performSelector:@selector(bundle)];
			if ([inner respondsToSelector:@selector(bundlePath)]) path = [inner bundlePath];
		}
	}
	if (!path.length) {
		id p = [spec propertyForKey:@"bundlePath"];
		if ([p isKindOfClass:[NSString class]]) path = p;
	}
	if (!path.length) {
		id p = [spec propertyForKey:@"path"];
		if ([p isKindOfClass:[NSString class]]) path = p;
	}
	// target 所属 bundle（部分入口 detail 为空，由 target 控制器代管）
	if (!path.length) {
		id target = [spec propertyForKey:@"target"];
		if (target) {
			Class cls = object_getClass(target);
			if (cls) path = [NSBundle bundleForClass:cls].bundlePath;
		}
	}

	// bundle 存成 bundle id 字符串时按文件系统找
	if (!path.length) {
		id b = [spec propertyForKey:@"bundle"];
		if ([b isKindOfClass:[NSString class]]) path = JBOFindPrefBundlePath(b);
	}
	if (!path.length) {
		id ident = [spec propertyForKey:@"identifier"];
		if ([ident isKindOfClass:[NSString class]]) path = JBOFindPrefBundlePath(ident);
	}
	if (![path isKindOfClass:[NSString class]] || !path.length) return nil;

	// 自己的入口不进「插件」组
	if ([path rangeOfString:@"JBPrefsOrganizerPrefs.bundle"].location != NSNotFound) return nil;
	id ident = [spec propertyForKey:@"identifier"];
	if ([ident isKindOfClass:[NSString class]] && [ident rangeOfString:@"com.jiboteng.prefsorganizer"].location != NSNotFound) return nil;

	if ([path rangeOfString:@"/Library/PreferenceBundles/"].location != NSNotFound) {
		if ([path rangeOfString:@"/System/Library/"].location != NSNotFound) return nil;
		return JBOCategoryTweak;
	}
	if ([path rangeOfString:@"/System/Library/"].location != NSNotFound) return JBOCategorySystem;
	if ([path rangeOfString:@"/Containers/"].location != NSNotFound) return JBOCategoryApp;
	if ([path rangeOfString:@"/Applications/"].location != NSNotFound) return JBOCategoryApp;
	return nil;
}

+ (BOOL)shouldGroupCategory:(NSString *)category {
	if ([category isEqualToString:JBOCategoryTweak])  return JBOBool(@"JBOGroupTweaks", YES);
	if ([category isEqualToString:JBOCategoryApp])    return JBOBool(@"JBOGroupApps", YES);
	if ([category isEqualToString:JBOCategorySystem]) return JBOBool(@"JBOGroupSystem", NO);
	return NO;
}

+ (NSString *)titleForCategory:(NSString *)category {
	if ([category isEqualToString:JBOCategoryTweak])  return JBOString(@"JBOTweakTitle", @"插件");
	if ([category isEqualToString:JBOCategoryApp])    return JBOString(@"JBOAppsTitle", @"应用");
	if ([category isEqualToString:JBOCategorySystem]) return JBOString(@"JBOSystemTitle", @"系统应用");
	return @"";
}

+ (NSString *)iconForCategory:(NSString *)category {
	if ([category isEqualToString:JBOCategoryTweak])  return @"JBOTweaks";
	if ([category isEqualToString:JBOCategoryApp])    return @"JBOApps";
	if ([category isEqualToString:JBOCategorySystem]) return @"JBOSystem";
	return nil;
}

#pragma mark - 图标

+ (UIImage *)iconNamed:(NSString *)name {
	static NSMutableDictionary *cache = nil;
	if (!cache) cache = [NSMutableDictionary dictionary];
	UIImage *img = cache[name];
	if (img) return img;

	NSString *bundlePath = JBOJBRootPath(@"Library/PreferenceBundles/JBPrefsOrganizerPrefs.bundle");
	NSString *path = [bundlePath stringByAppendingPathComponent:name];
	UIImage *raw = [UIImage imageWithContentsOfFile:path];
	if (raw.CGImage) img = [UIImage imageWithCGImage:raw.CGImage scale:3.0 orientation:raw.imageOrientation];
	if (img) cache[name] = img;
	return img;
}

#pragma mark - 入口行

+ (PSSpecifier *)linkSpecifier:(NSString *)category count:(NSUInteger)count showCount:(BOOL)showCount {
	NSString *title = [self titleForCategory:category];
	NSString *label = showCount ? [NSString stringWithFormat:@"%@（%lu）", title, (unsigned long)count] : title;
	PSSpecifier *link = [PSSpecifier preferenceSpecifierNamed:label
	                                                    target:nil
	                                                       set:NULL
	                                                       get:NULL
	                                                    detail:([category isEqualToString:JBOCategoryTweak] ? [JBTweakListController class]
	                                                          : [category isEqualToString:JBOCategoryApp] ? [JBAppListController class]
	                                                          : [JBSystemListController class])
	                                                      cell:PSLinkCell
	                                                      edit:NULL];
	[link setProperty:@YES forKey:@"jboMarker"];
	[link setProperty:category forKey:@"jboCategory"];
	UIImage *icon = [self iconNamed:[self iconForCategory:category]];
	if (icon) [link setProperty:icon forKey:@"icon"];
	return link;
}

#pragma mark - 主流程

// 把整张表重新算一遍：摘掉可归类入口 → 抽出空分组 → 三个入口插回原位
+ (BOOL)organizeSpecifiers:(NSMutableArray *)specs {
	if (![specs isKindOfClass:[NSMutableArray class]] || !specs.count) return NO;

	NSMutableArray *tweaks = [NSMutableArray array];
	NSMutableArray *apps = [NSMutableArray array];
	NSMutableArray *system = [NSMutableArray array];
	NSMutableArray *toRemove = [NSMutableArray array];
	BOOL hadEntry = NO;

	for (PSSpecifier *s in [specs copy]) {
		if ([s propertyForKey:@"jboMarker"]) {          // 上一轮插进去的分组头和入口，先全摘掉
			hadEntry = YES;
			[toRemove addObject:s];
			continue;
		}
		NSString *category = [self categoryForSpecifier:s];
		if (!category || ![self shouldGroupCategory:category]) continue;
		if ([category isEqualToString:JBOCategoryTweak])       [tweaks addObject:s];
		else if ([category isEqualToString:JBOCategoryApp])    [apps addObject:s];
		else if ([category isEqualToString:JBOCategorySystem]) [system addObject:s];
		[toRemove addObject:s];
	}

	if (!toRemove.count) return NO;                     // 没有可归类的，也没有旧入口

	[specs removeObjectsInArray:toRemove];
	[self removeEmptyGroupsFrom:specs];

	_jbTweaks = tweaks;
	_jbApps = apps;
	_jbSystem = system;

	if (!tweaks.count && !apps.count && !system.count) return hadEntry;

	BOOL showCount = JBOBool(@"JBOShowCount", YES);
	NSMutableArray *entries = [NSMutableArray array];
	PSSpecifier *group = [PSSpecifier groupSpecifierWithName:@""];
	[group setProperty:@"jbo-group" forKey:@"identifier"];
	[group setProperty:@YES forKey:@"jboMarker"];
	[entries addObject:group];

	if (tweaks.count) [entries addObject:[self linkSpecifier:JBOCategoryTweak count:tweaks.count showCount:showCount]];
	if (apps.count)   [entries addObject:[self linkSpecifier:JBOCategoryApp count:apps.count showCount:showCount]];
	if (system.count) [entries addObject:[self linkSpecifier:JBOCategorySystem count:system.count showCount:showCount]];

	NSUInteger index = (JBOInt(@"JBOPosition", 0) == 0) ? [self topInsertIndex:specs] : specs.count;
	NSIndexSet *set = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(index, entries.count)];
	[specs insertObjects:entries atIndexes:set];
	return YES;
}

+ (BOOL)organizeRoot:(PSListController *)root {
	if (_jbBusy) return NO;
	if (!root || ![root respondsToSelector:@selector(specifiers)]) return NO;
	if (!JBOBool(@"JBOEnabled", YES)) return NO;

	_jbBusy = YES;
	BOOL changed = NO;
	@try {
		id specs = [root specifiers];
		if ([specs isKindOfClass:[NSMutableArray class]]) {
			changed = [self organizeSpecifiers:specs];
		}
	} @catch (id e) {
		NSLog(@"[季伯归类] 整理中止：%@", e);
	}
	_jbBusy = NO;
	if (changed) {
		NSLog(@"[季伯归类] 已重排：插件 %lu / 应用 %lu / 系统 %lu",
		      (unsigned long)_jbTweaks.count, (unsigned long)_jbApps.count, (unsigned long)_jbSystem.count);
	}
	return changed;
}

// 删掉「本来有行、被我们搬空」的分组头
+ (void)removeEmptyGroupsFrom:(NSMutableArray *)specs {
	NSMutableArray *toRemove = [NSMutableArray array];
	for (NSUInteger i = 0; i < specs.count; i++) {
		if (!JBOIsGroupSpecifier(specs[i])) continue;
		BOOL isEmpty = (i + 1 >= specs.count) || JBOIsGroupSpecifier(specs[i + 1]);
		if (isEmpty) [toRemove addObject:specs[i]];
	}
	if (toRemove.count) [specs removeObjectsInArray:toRemove];
}

// 顶部插入点：Apple 账户分组之后；找不到就放在第二个分组之前
+ (NSUInteger)topInsertIndex:(NSArray *)arr {
	NSUInteger n = arr.count;
	for (NSUInteger i = 0; i < n; i++) {
		id ident = [arr[i] propertyForKey:@"identifier"];
		if ([ident isKindOfClass:[NSString class]] &&
		    [ident rangeOfString:@"APPLE_ACCOUNT" options:NSCaseInsensitiveSearch].location != NSNotFound) {
			NSUInteger j = i + 1;
			while (j < n && !JBOIsGroupSpecifier(arr[j])) j++;
			return j;
		}
	}

	return 0;
}

+ (NSArray<PSSpecifier *> *)specifiersForCategory:(NSString *)category {
	if ([category isEqualToString:JBOCategoryTweak])  return _jbTweaks ?: @[];
	if ([category isEqualToString:JBOCategoryApp])    return _jbApps ?: @[];
	if ([category isEqualToString:JBOCategorySystem]) return _jbSystem ?: @[];
	return @[];
}

@end

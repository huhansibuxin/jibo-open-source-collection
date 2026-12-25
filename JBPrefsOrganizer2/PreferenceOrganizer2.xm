// 季伯归类 · 注入侧（1.2.0）
//
// 两次真机崩溃的结论：
//   1.1.0 SIGBUS：本 dylib 是 MRC，静态集合用了 autorelease 对象，池子一倒就是野指针。
//   1.1.1 SIGABRT：栈是 updateSpyglassWithCompletion → PSListController reloadSpecifier:
//   → UITableView _Bug_Detected_In_Client_Of_UITableView_Invalid_Batch_Updates。
//   也就是说：设置根页的异步生成器正在对表格做“批量增删行”时，我们从 specifier 数组里
//   抽了行，表格与数组的行数对不上，UIKit 直接抛异常终止进程。
//
// 所以 1.2.0 的硬规则：
//   * 只在“表格还没铺任何行”的那一次 -specifiers 里改一次（开机进程内仅一次），
//     改完就锁死，之后任何生成器回调都不再动数组；
//   * 不 reloadSpecifiers、不延时补清理、不在主线程动画期间插行删行；
//   * 只删第三方插件行，系统分组与系统项一个不动。
#import "PreferenceOrganizer2.h"
#import <objc/runtime.h>

static NSMutableSet *JBTweakDetailNames = nil;   // 自持有（MRC）
static NSMutableSet *JBTweakBundleNames = nil;   // 自持有（MRC）
static NSMutableSet *JBTweakLabels = nil;        // 自持有（MRC）
static NSTimeInterval JBScanStamp = 0;
static BOOL JBRootPassDone = NO;
static PSSpecifier *JBKeptSelfSpec = nil;   // 只保留这一个「季伯归类」入口

// 用户在「季伯归类」页里手动标记要隐藏的根页条目（有些插件不登记入口、纯运行时塞行，
// 规则猜不出来，就交给用户点一下记下来）
static NSMutableSet *JBHiddenLabels = nil;
static NSTimeInterval JBHiddenStamp = 0;

static NSString *JBStringProperty(PSSpecifier *spec, NSString *key);
static NSString *JBDetailName(PSSpecifier *spec);

static NSMutableArray *JBSeenNames = nil;
static NSMutableDictionary *JBSeenRows = nil;   // 名字 -> {detail, bundle}
static BOOL JBRowsDirty = NO;

static void JBPersistRootRows(void) {
	if (!JBRowsDirty) return;
	JBRowsDirty = NO;
	@try {
		NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.jiboteng.prefsorganizer"];
		if (JBSeenNames) [d setObject:JBSeenNames forKey:@"JBRootNames"];
		if (JBSeenRows) [d setObject:JBSeenRows forKey:@"JBRootRows"];
		[d synchronize];
		[d release];
	} @catch (NSException *e) {}
}

// 把根页每一行的名字 + detail 类 + bundle 记下来，供收纳页补建入口
static void JBRecordRootSpec(PSSpecifier *spec) {
	@try {
		if (!spec) return;
		NSString *name = nil;
		@try { name = [spec name]; } @catch (NSException *e) {}
		if (![name isKindOfClass:[NSString class]] || name.length == 0) return;
		if ([name isEqualToString:@"季伯归类"]) return;

		if (!JBSeenNames) {
			JBSeenNames = [[NSMutableArray alloc] init];
			JBSeenRows = [[NSMutableDictionary alloc] init];
			NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.jiboteng.prefsorganizer"];
			NSArray *a = [d arrayForKey:@"JBRootNames"];
			if ([a isKindOfClass:[NSArray class]]) [JBSeenNames addObjectsFromArray:a];
			NSDictionary *rows = [d dictionaryForKey:@"JBRootRows"];
			if ([rows isKindOfClass:[NSDictionary class]]) [JBSeenRows addEntriesFromDictionary:rows];
			[d release];
		}

		if (![JBSeenNames containsObject:name]) {
			[JBSeenNames addObject:name];
			JBRowsDirty = YES;
		}

		NSString *detail = JBDetailName(spec);
		NSString *bundle = JBStringProperty(spec, @"bundle");
		NSDictionary *cur = [JBSeenRows objectForKey:name];
		if (detail.length || bundle.length) {
			NSMutableDictionary *info = [NSMutableDictionary dictionary];
			if ([cur isKindOfClass:[NSDictionary class]]) [info addEntriesFromDictionary:cur];
			if (detail.length) info[@"detail"] = detail;
			if (bundle.length) info[@"bundle"] = bundle;
			if (![cur isEqual:info]) {
				[JBSeenRows setObject:info forKey:name];
				JBRowsDirty = YES;
			}
		}
	} @catch (NSException *e) {}
}

static void JBRefreshHiddenLabels(void) {
	NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
	if (JBHiddenLabels && now - JBHiddenStamp < 1.0) return;
	JBHiddenStamp = now;

	NSMutableSet *set = [[NSMutableSet alloc] init];
	@try {
		NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.jiboteng.prefsorganizer"];
		NSArray *a = [d arrayForKey:@"JBHiddenLabels"];
		if ([a isKindOfClass:[NSArray class]]) {
			for (id o in a) {
				if ([o isKindOfClass:[NSString class]] && [o length]) [set addObject:o];
			}
		}
		[d release];
	} @catch (NSException *e) {}
	NSMutableSet *old = JBHiddenLabels;
	JBHiddenLabels = set;
	[old release];
}

static NSArray *JBDirs(void) {
	static NSArray *dirs = nil;
	if (!dirs) {
		dirs = [[NSArray alloc] initWithObjects:PO2JBPath(@"/Library/PreferenceLoader/Preferences"),
		                                          @"/Library/PreferenceLoader/Preferences", nil];
	}
	return dirs;
}

static void JBScanEntries(void) {
	NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
	if (JBTweakDetailNames && now - JBScanStamp < 5.0) return;
	JBScanStamp = now;

	NSMutableSet *classes = [[NSMutableSet alloc] init];
	NSMutableSet *bundles = [[NSMutableSet alloc] init];
	NSMutableSet *labels = [[NSMutableSet alloc] init];
	NSFileManager *fm = [NSFileManager defaultManager];

	for (NSString *dir in JBDirs()) {
		NSArray *files = [fm contentsOfDirectoryAtPath:dir error:nil];
		for (NSString *file in files) {
			if (![file.pathExtension isEqualToString:@"plist"]) continue;
			@try {
				NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:file]];
				NSDictionary *entry = root[@"entry"];
				if (![entry isKindOfClass:[NSDictionary class]]) continue;

				id bundle = entry[@"bundle"];
				if ([bundle isKindOfClass:[NSString class]] && ![bundle hasPrefix:@"com.apple"]) {
					[bundles addObject:bundle];
				}
				// inline 页没有 bundle，只有 label/items，也记下来
				id items = entry[@"items"];
				if (![bundle isKindOfClass:[NSString class]] && [items isKindOfClass:[NSArray class]] && [items count]) {
					id lbl = entry[@"label"];
					if ([lbl isKindOfClass:[NSString class]] && [lbl length] > 1) [labels addObject:lbl];
				}
				id detail = entry[@"detail"];
				if ([detail isKindOfClass:[NSString class]]) {
					[classes addObject:detail];
				}
				id label = entry[@"label"];
				if ([label isKindOfClass:[NSString class]] && [label length] > 1) {
					[labels addObject:label];
				}
			} @catch (NSException *e) {
				NSLog(@"季伯归类: 扫描 %@ 失败 %@", file, e);
			}
		}
	}

	NSMutableSet *old = JBTweakDetailNames;
	JBTweakDetailNames = classes;
	[old release];

	old = JBTweakBundleNames;
	JBTweakBundleNames = bundles;
	[old release];

	old = JBTweakLabels;
	JBTweakLabels = labels;
	[old release];
}

static NSString *JBStringProperty(PSSpecifier *spec, NSString *key) {
	id v = nil;
	@try { v = [spec propertyForKey:key]; } @catch (NSException *e) {}
	return [v isKindOfClass:[NSString class]] ? v : nil;
}

static NSString *JBDetailName(PSSpecifier *spec) {
	id v = nil;
	@try { v = [spec propertyForKey:@"detail"]; } @catch (NSException *e) {}
	if (!v) return nil;
	if ([v isKindOfClass:[NSString class]]) return v;

	Class c = (Class)v;
	if (c && class_isMetaClass(object_getClass((id)c))) return NSStringFromClass(c);
	return nil;
}

static PSSpecifier *JBMakeSelfCell(void) {
	@try {
		NSString *bundlePath = PO2JBPath(@"/Library/PreferenceBundles/POPreferences.bundle");
		NSBundle *b = [NSBundle bundleWithPath:bundlePath];
		@try { [b load]; } @catch (NSException *e) {}

		Class detail = NSClassFromString(@"JBTweakFolderController");
		if (!detail) return nil;

		PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:@"季伯归类"
		                                                    target:nil
		                                                       set:NULL
		                                                       get:NULL
		                                                    detail:detail
		                                                      cell:PSLinkCell
		                                                      edit:nil];
		[spec setProperty:@"POPreferences" forKey:@"bundle"];
		[spec setProperty:@"icon.png" forKey:@"icon"];
		[spec setProperty:@(YES) forKey:@"isController"];
		return spec;
	} @catch (NSException *e) {
		NSLog(@"季伯归类: 造入口失败 %@", e);
		return nil;
	}
}

// ---------------------------------------------------------------------------
// 根页“视觉收纳”：不动 specifier 数组，只把第三方插件那几行高度压成 0。
// 数组长度、节数、行号全部保持不变，异步生成器做批量更新时不会撞到 UIKit 的
// invalid batch updates 校验（这是 1.1.x 崩机的直接原因）。
// ---------------------------------------------------------------------------

static BOOL JBIsRootController(id object) {
	Class rootClass = objc_getClass("PSUIPrefsListController");
	return rootClass ? [object isKindOfClass:rootClass] : NO;
}

static BOOL JBIsGroupRow(PSSpecifier *spec) {
	BOOL isGroup = NO;
	@try {
		if ([spec respondsToSelector:@selector(cellType)]) {
			isGroup = ([spec cellType] == PSGroupCell);
		}
	} @catch (NSException *e) {}
	return isGroup;
}

static PSSpecifier *JBSpecifierAtIndexPath(id controller, NSIndexPath *indexPath) {
	// 框架自带这套映射就用它，最准
	@try {
		if ([controller respondsToSelector:@selector(specifierAtIndexPath:)]) {
			id s = [controller specifierAtIndexPath:indexPath];
			if ([s isKindOfClass:[PSSpecifier class]]) return s;
		}
	} @catch (NSException *e) {}

	NSArray *specs = nil;
	@try { specs = [controller specifiers]; } @catch (NSException *e) { return nil; }
	if (![specs isKindOfClass:[NSArray class]]) return nil;

	NSInteger section = -1, row = 0;
	for (PSSpecifier *spec in specs) {
		if (![spec isKindOfClass:[PSSpecifier class]]) continue;
		if (JBIsGroupRow(spec)) {
			section++;
			row = 0;
			continue;
		}
		if (section == (NSInteger)indexPath.section && row == (NSInteger)indexPath.row) return spec;
		row++;
	}
	return nil;
}

static BOOL JBIsOursSpecifier(PSSpecifier *spec) {
	NSString *detail = JBDetailName(spec);
	if (detail && [detail isEqualToString:@"JBTweakFolderController"]) return YES;

	NSString *bundle = JBStringProperty(spec, @"bundle");
	if (bundle) {
		if ([bundle isEqualToString:@"POPreferences"]) return YES;
		if ([bundle containsString:@"POPreferences.bundle"]) return YES;
	}
	return NO;
}

static BOOL JBIsThirdPartyTweakRow(PSSpecifier *spec) {
	JBPersistRootRows();
	if (!spec) return NO;
	// 自己的入口：只留一个，重复的压掉
	if (JBIsOursSpecifier(spec)) {
		if (JBKeptSelfSpec && spec != JBKeptSelfSpec) return YES;
		if (!JBKeptSelfSpec) return NO;
		return NO;
	}
	if (JBIsGroupRow(spec)) return NO;

	// 手动清单优先
	JBRefreshHiddenLabels();
	NSString *manualName = nil;
	@try { manualName = [spec name]; } @catch (NSException *e) {}
	if ([manualName isKindOfClass:[NSString class]] && JBHiddenLabels) {
		NSString *t = [manualName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([JBHiddenLabels containsObject:t] || [JBHiddenLabels containsObject:manualName]) return YES;
	}

	NSString *detail = JBDetailName(spec);
	if (detail && JBTweakDetailNames && [JBTweakDetailNames containsObject:detail]) return YES;

	NSString *bundle = JBStringProperty(spec, @"bundle");
	if (bundle) {
		if (JBTweakBundleNames) {
			if ([JBTweakBundleNames containsObject:bundle]) return YES;
			NSString *name = [[bundle lastPathComponent] stringByDeletingPathExtension];
			if (name && [JBTweakBundleNames containsObject:name]) return YES;
		}
		// 不走 PreferenceLoader 入口、自己往根页塞行的插件，靠路径识别
		if ([bundle containsString:@"/Library/PreferenceBundles/"] &&
		    ![bundle containsString:@"/System/Library/"]) return YES;
		if ([bundle containsString:@"/Library/PreferenceLoader/"]) return YES;
	}

	// detail 类所在镜像不在系统目录 → 插件行（覆盖 TweakInject 注入、自带 dylib 的类型）
	if (detail && ![detail hasPrefix:@"PS"] && ![detail hasPrefix:@"SUI"]) {
		Class cls = NSClassFromString(detail);
		if (cls) {
			BOOL tweak = NO;
			const char *img = class_getImageName(cls);
			if (img) {
				NSString *path = [NSString stringWithUTF8String:img];
				if ([path isKindOfClass:[NSString class]] &&
				    ![path containsString:@"/System/"] &&
				    ![path containsString:@"/Applications/"] &&
				    ![path containsString:@"/Developer/"]) tweak = YES;
			}
			if (!tweak) {
				NSString *bpath = [[NSBundle bundleForClass:cls] bundlePath];
				if ([bpath isKindOfClass:[NSString class]] &&
				    [bpath containsString:@"/Library/PreferenceBundles/"] &&
				    ![bpath containsString:@"/System/"]) tweak = YES;
			}
			if (tweak) return YES;
		}
	}

	// 最后兜底：名字与已登记的插件入口完全一致
	NSString *label = nil;
	@try { label = [spec name]; } @catch (NSException *e) {}
	if ([label isKindOfClass:[NSString class]] && JBTweakLabels) {
		NSString *t = [label stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([JBTweakLabels containsObject:t]) return YES;
		if ([JBTweakLabels containsObject:label]) return YES;
	}

	return NO;
}

// 保存一份 PSListController 原来的实现；万一它本身没实现（返回 NULL），我们给个默认值
static CGFloat (*JBOrigHeight)(id, SEL, UITableView *, NSIndexPath *) = NULL;

static CGFloat JBHeightHook(id self, SEL _cmd, UITableView *tableView, NSIndexPath *indexPath) {
	@try {
		if (JBIsRootController(self)) {
			PSSpecifier *spec = JBSpecifierAtIndexPath(self, indexPath);
			if (spec && !JBIsGroupRow(spec) && ![JBDetailName(spec) isEqualToString:@"JBTweakFolderController"]) {
				JBRecordRootSpec(spec);
			}
			if (spec && JBIsThirdPartyTweakRow(spec)) return 0.0f;
		}
	} @catch (NSException *e) {}

	if (JBOrigHeight) return JBOrigHeight(self, _cmd, tableView, indexPath);
	return tableView ? tableView.rowHeight : 44.0f;
}

static void (*JBOrigWillDisplay)(id, SEL, UITableView *, UITableViewCell *, NSIndexPath *) = NULL;

static void JBWillDisplayHook(id self, SEL _cmd, UITableView *tableView, UITableViewCell *cell, NSIndexPath *indexPath) {
	if (JBOrigWillDisplay) JBOrigWillDisplay(self, _cmd, tableView, cell, indexPath);

	@try {
		if (JBIsRootController(self)) {
			PSSpecifier *spec = nil;
			@try {
				if ([cell respondsToSelector:@selector(specifier)]) {
					id s = [(id)cell specifier];
					if ([s isKindOfClass:[PSSpecifier class]]) spec = s;
				}
			} @catch (NSException *e) {}
			if (!spec) spec = JBSpecifierAtIndexPath(self, indexPath);
			if (spec && !JBIsGroupRow(spec) && ![JBDetailName(spec) isEqualToString:@"JBTweakFolderController"]) {
				JBRecordRootSpec(spec);
			}
			BOOL hide = (spec && JBIsThirdPartyTweakRow(spec));
			cell.hidden = hide;
			cell.alpha = hide ? 0.0f : 1.0f;
		}
	} @catch (NSException *e) {}
}

static BOOL (*JBOrigHighlight)(id, SEL, UITableView *, NSIndexPath *) = NULL;

static BOOL JBShouldHighlightHook(id self, SEL _cmd, UITableView *tableView, NSIndexPath *indexPath) {
	@try {
		if (JBIsRootController(self)) {
			PSSpecifier *spec = JBSpecifierAtIndexPath(self, indexPath);
			if (spec && JBIsThirdPartyTweakRow(spec)) return NO;
		}
	} @catch (NSException *e) {}

	if (JBOrigHighlight) return JBOrigHighlight(self, _cmd, tableView, indexPath);
	return YES;
}

// 手工挂方法：方法存在就换实现并留 orig，不存在就 addMethod（orig 记 NULL，由我们兜默认值）
static void JBHookMethod(Class cls, SEL sel, IMP replacement, IMP *origOut, const char *types) {
	if (!cls || !sel) return;
	if (origOut) *origOut = NULL;

	Method existing = class_getInstanceMethod(cls, sel);
	if (existing) {
		IMP old = method_setImplementation(existing, replacement);
		if (origOut) *origOut = old;
		return;
	}
	class_addMethod(cls, sel, replacement, types);
}

%hook PSUIPrefsListController

- (id)specifiers {
	id result = %orig;
	if (![result isKindOfClass:[NSArray class]]) return result;
	if (JBRootPassDone) return result;

	// 只允许“表格还空着”时改；表格一有行就锁死，绝不与生成器抢行号
	UITableView *tv = nil;
	@try { tv = self.tableView; } @catch (NSException *e) {}
	if (tv && [tv numberOfSections] > 0) return result;

	@try {
		JBScanEntries();

		NSMutableArray *target = nil;
		BOOL immutable = ![result isKindOfClass:[NSMutableArray class]];
		if (immutable) target = [[result mutableCopy] autorelease];
		else target = (NSMutableArray *)result;

		PSSpecifier *mine = nil;
		NSMutableArray *drop = [NSMutableArray array];

		for (PSSpecifier *spec in target) {
			if (![spec isKindOfClass:[PSSpecifier class]]) continue;
			NSString *detailName = JBDetailName(spec);
			NSString *bundleName = JBStringProperty(spec, @"bundle");

			BOOL isMine = (detailName && [detailName isEqualToString:@"JBTweakFolderController"]) ||
			              (bundleName && [bundleName isEqualToString:@"POPreferences"]);
			if (isMine) {
				if (!mine) mine = spec;
				else [drop addObject:spec];
				continue;
			}
			if (detailName && [JBTweakDetailNames containsObject:detailName]) {
				[drop addObject:spec];
				continue;
			}
			if (bundleName && [JBTweakBundleNames containsObject:bundleName]) {
				[drop addObject:spec];
				continue;
			}
		}

		for (PSSpecifier *spec in drop) {
			[target removeObjectIdenticalTo:spec];
		}

		if (!mine && [target count] > 1) {
			mine = JBMakeSelfCell();
			if (mine) [target insertObject:mine atIndex:1];
		}

		JBKeptSelfSpec = mine;

		if (mine) {
			// 第一段第一行（分组行之后），只换位置，不改行数
			NSUInteger cur = [target indexOfObjectIdenticalTo:mine];
			NSUInteger want = target.count > 1 ? 1 : 0;
			if (cur != NSNotFound && cur != want) {
				[target removeObjectIdenticalTo:mine];
				if (want > target.count) want = target.count;
				[target insertObject:mine atIndex:want];
			}
		}

		JBRootPassDone = YES;

		if (immutable) return target;
		return result;
	} @catch (NSException *e) {
		NSLog(@"季伯归类: 整理根页失败（保持原样）%@", e);
		JBRootPassDone = YES;
	}
	return result;
}

%end

%ctor {
	%init();

	@autoreleasepool {
		Class ps = objc_getClass("PSListController");
		if (ps) {
			JBHookMethod(ps,
			             @selector(tableView:heightForRowAtIndexPath:),
			             (IMP)JBHeightHook,
			             (IMP *)&JBOrigHeight,
			             "d@:@@");
			JBHookMethod(ps,
			             @selector(tableView:willDisplayCell:forRowAtIndexPath:),
			             (IMP)JBWillDisplayHook,
			             (IMP *)&JBOrigWillDisplay,
			             "v@:@@@");
			JBHookMethod(ps,
			             @selector(tableView:shouldHighlightRowAtIndexPath:),
			             (IMP)JBShouldHighlightHook,
			             (IMP *)&JBOrigHighlight,
			             "B@:@@");
		}
	}
}

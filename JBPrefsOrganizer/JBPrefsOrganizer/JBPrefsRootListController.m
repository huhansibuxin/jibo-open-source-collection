#import "JBPrefsRootListController.h"
#import <CoreFoundation/CoreFoundation.h>

static NSString *const kJBOPrefsDomain = @"com.jiboteng.prefsorganizer";
static NSString *const kJBOReloadNote = @"com.jiboteng.prefsorganizer/reload";

@implementation JBPrefsRootListController

- (id)specifiers {
	if (_specifiers == nil) {
		_specifiers = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
	}
	return _specifiers;
}

// 通知注入进程重新构建根页并再次归类
- (void)jbo_postReload {
	CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
	                                     (__bridge CFStringRef)kJBOReloadNote,
	                                     NULL, NULL, YES);
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[self jbo_postReload];
}

- (void)resetPrefs {
	NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:kJBOPrefsDomain];
	NSArray *keys = @[ @"JBOEnabled", @"JBOGroupTweaks", @"JBOGroupApps", @"JBOGroupSystem",
	                   @"JBOTweakTitle", @"JBOAppsTitle", @"JBOSystemTitle",
	                   @"JBOPosition", @"JBOShowCount" ];
	for (NSString *key in keys) [defaults removeObjectForKey:key];
	[defaults synchronize];

	[self reloadSpecifiers];
	[self jbo_postReload];
}

@end

#import "JBCommon.h"
#import <dlfcn.h>

NSString *const JBOCategoryTweak  = @"tweak";
NSString *const JBOCategoryApp    = @"app";
NSString *const JBOCategorySystem = @"system";

NSUserDefaults *JBOSuite(void) {
	static NSUserDefaults *suite = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		suite = [[NSUserDefaults alloc] initWithSuiteName:[NSString stringWithUTF8String:JBO_PREFS_DOMAIN]];
	});
	return suite;
}

BOOL JBOBool(NSString *key, BOOL fallback) {
	id v = [JBOSuite() objectForKey:key];
	return (v == nil) ? fallback : [v boolValue];
}

NSInteger JBOInt(NSString *key, NSInteger fallback) {
	id v = [JBOSuite() objectForKey:key];
	return (v == nil) ? fallback : [v integerValue];
}

NSString *JBOString(NSString *key, NSString *fallback) {
	id v = [JBOSuite() objectForKey:key];
	if ([v isKindOfClass:[NSString class]] && [(NSString *)v length]) return v;
	return fallback;
}

NSString *JBOJBRootPath(NSString *relativePath) {
	static NSString *root = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		Dl_info info;
		if (dladdr((void *)&JBOJBRootPath, &info) && info.dli_fname) {
			NSString *dylibPath = [NSString stringWithUTF8String:info.dli_fname];
			// <jbroot>/Library/MobileSubstrate/DynamicLibraries/JBPrefsOrganizer.dylib
			root = [[[dylibPath stringByDeletingLastPathComponent]   // DynamicLibraries
			          stringByDeletingLastPathComponent]              // MobileSubstrate
			         stringByDeletingLastPathComponent];              // Library
		}
		if (!root) root = [NSString stringWithUTF8String:"/"];
	});
	if (!relativePath) return root;
	return [root stringByAppendingPathComponent:relativePath];
}

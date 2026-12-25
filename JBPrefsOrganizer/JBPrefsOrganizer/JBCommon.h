#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

extern NSString *const JBOCategoryTweak;
extern NSString *const JBOCategoryApp;
extern NSString *const JBOCategorySystem;

// 偏好域，与 control / Root.plist 里的 defaults 保持一致
#define JBO_PREFS_DOMAIN "com.jiboteng.prefsorganizer"
#define JBO_RELOAD_NOTE   "com.jiboteng.prefsorganizer/reload"

NSUserDefaults *JBOSuite(void);
BOOL JBOBool(NSString *key, BOOL fallback);
NSString *JBOString(NSString *key, NSString *fallback);
NSInteger JBOInt(NSString *key, NSInteger fallback);

// 取越狱根（rootless = /var/jb，roothide = 对应 jbroot）下的绝对路径
NSString *JBOJBRootPath(NSString *relativePath);

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const kJBDSuite;
extern NSString *const kJBDEnabled;
extern NSString *const kJBDMusicOn;
extern NSString *const kJBDMsgOn;
extern NSString *const kJBDBlockBanner;
extern NSString *const kJBDTextColor;
extern NSString *const kJBDWidth;
extern NSString *const kJBDHeight;

@interface JBDPrefs : NSObject

+ (BOOL)boolForKey:(NSString *)key default:(BOOL)fallback;
+ (NSInteger)intForKey:(NSString *)key default:(NSInteger)fallback;
+ (nullable NSString *)stringForKey:(NSString *)key default:(nullable NSString *)fallback;

/// #RRGGBB / #AARRGGBB -> UIColor，解析失败回退白色
+ (UIColor *)colorFromHex:(nullable NSString *)hex;

@end

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>

// 编译期桩：PSSpecifier 由 Preferences.framework 在运行时提供
@interface PSSpecifier : NSObject
- (id)propertyForKey:(id)key;
- (void)setProperty:(id)value forKey:(id)key;
@end

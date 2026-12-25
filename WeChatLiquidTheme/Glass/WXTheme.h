#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const WXPrefsDomain;
extern NSString *const WXPrefsReloadNotification;

@interface WXTheme : NSObject

@property (class, nonatomic, readonly) WXTheme *shared;

@property (nonatomic, assign, readonly) BOOL enabled;
@property (nonatomic, assign, readonly) CGFloat blurRadius;
@property (nonatomic, assign, readonly) CGFloat saturation;
@property (nonatomic, assign, readonly) CGFloat contrast;
@property (nonatomic, assign, readonly) CGFloat specularOpacity;
@property (nonatomic, assign, readonly) CGFloat tintAlphaLight;
@property (nonatomic, assign, readonly) CGFloat tintAlphaDark;

- (void)reload;
- (void)log:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);

@end

NS_ASSUME_NONNULL_END

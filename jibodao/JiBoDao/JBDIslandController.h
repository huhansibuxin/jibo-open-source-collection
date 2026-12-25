#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface JBDIslandController : NSObject

+ (instancetype)shared;

- (void)start;

/// 由通知 banner 的 hook 调用，request 是私有的 NCNotificationRequest
- (void)handleNotificationRequest:(id)request;

- (void)mediaDidChange;

/// 藏起系统横幅窗口（声音由系统照常播）
- (void)hideBannerWindows;
- (void)restoreBannerWindows;

@end

NS_ASSUME_NONNULL_END

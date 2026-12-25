#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 用私有 MediaRemote 读系统“正在播放”，不依赖任何音乐 App
@interface JBDMediaRemote : NSObject

@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *artist;
@property (nonatomic, strong, nullable) UIImage *artwork;
@property (nonatomic, assign) BOOL playing;

+ (instancetype)shared;

- (void)start;

@end

NS_ASSUME_NONNULL_END

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, JBDIslandMode) {
    JBDIslandModeNone = 0,
    JBDIslandModeMusic,
    JBDIslandModeMessage
};

/// 贴在灵动岛下方的黑色胶囊：左图 + 两行文字 +（音乐）右侧节奏柱
@interface JBDIslandView : UIView

@property (nonatomic, assign) JBDIslandMode mode;
@property (nonatomic, strong) UIColor *textColor;
@property (nonatomic, assign) BOOL musicPlaying;

- (void)applyMusicTitle:(nullable NSString *)title
               subtitle:(nullable NSString *)subtitle
                artwork:(nullable UIImage *)artwork
                playing:(BOOL)playing;

- (void)applyMessageApp:(nullable NSString *)appName
                  title:(nullable NSString *)title
                   body:(nullable NSString *)body
                   icon:(nullable UIImage *)icon;

- (void)resumeAnimations;
- (void)stopAnimating;

@end

NS_ASSUME_NONNULL_END

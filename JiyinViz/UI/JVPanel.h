// JVPanel.h — 频谱设置面板（自绘，无 xib，无 PreferenceLoader）
// 作者：季伯腾
#ifndef JV_PANEL_H
#define JV_PANEL_H

#import <UIKit/UIKit.h>

@interface JVPanel : UIView

- (instancetype)initWithSize:(CGSize)screenSize;
- (void)setLocked:(BOOL)locked;
// 频谱被捏合改大小后同步滑块
- (void)syncWidth:(CGFloat)fraction;
// 频谱被开关后同步开关状态
- (void)syncVisible:(BOOL)visible;
- (void)refreshStats;

@end

#endif
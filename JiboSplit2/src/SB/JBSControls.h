#ifndef JBS_CONTROLS_H
#define JBS_CONTROLS_H

#import <UIKit/UIKit.h>
#import "JBSCommon.h"
#import "JBSAppList.h"

@interface JBSModeCard : UIControl
@property (nonatomic, assign) JBSMode cardMode;
- (instancetype)initWithMode:(JBSMode)mode glyph:(NSString *)symbol title:(NSString *)t sub:(NSString *)s;
- (void)setSelectedStyle:(BOOL)sel;
@end

@interface JBSSegmentBar : UIView
@property (nonatomic, copy) void (^onChange)(NSInteger idx);
@property (nonatomic, assign) NSInteger index;
- (void)setTitles:(NSArray<NSString *> *)titles;
- (void)select:(NSInteger)idx;
@end

@interface JBSAppCell : UITableViewCell
@property (nonatomic, copy) void (^onStar)(void);
- (void)configure:(JBSAppItem *)item favorite:(BOOL)fav;
@end

#endif
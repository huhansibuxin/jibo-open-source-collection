#import <UIKit/UIKit.h>
#import "JBDCommon.h"
@interface JBDDancerView:UIView
@property(nonatomic,assign)NSInteger style;
@property(nonatomic,assign)CGFloat tempo;
- (void)resume;- (void)pause;- (void)pokeJump;- (void)setStyleOverride:(NSInteger)style;
@end
@interface JBDDancerController:NSObject
@property(nonatomic,readonly)BOOL running;
+ (instancetype)shared;- (void)start;- (void)stop;- (void)pokeJump;- (void)cycleStyle;
@end

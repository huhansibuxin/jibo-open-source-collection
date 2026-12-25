#ifndef JBS_HANDLE_H
#define JBS_HANDLE_H

#import <UIKit/UIKit.h>
#import "JBSCommon.h"

@interface JBSHandleWindow : UIWindow
@end

@interface JBSHandleController : NSObject
+ (instancetype)shared;
- (void)attach;
- (void)layout;
@end

#endif
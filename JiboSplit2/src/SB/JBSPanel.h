#ifndef JBS_PANEL_H
#define JBS_PANEL_H

#import <UIKit/UIKit.h>
#import "JBSCommon.h"
#import "JBSAppList.h"

typedef void (^JBSLaunchHandler)(JBSAppItem *item, JBSMode mode);

@interface JBSPanelController : UIViewController
@property (nonatomic, copy) JBSLaunchHandler launchHandler;
@property (nonatomic, assign) JBSMode mode;
- (void)presentFromWindow:(UIWindow *)window;
@end

#endif
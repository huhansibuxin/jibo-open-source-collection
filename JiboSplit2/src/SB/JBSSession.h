#ifndef JBS_SESSION_H
#define JBS_SESSION_H

#import <Foundation/Foundation.h>
#import "JBSCommon.h"
#import "JBSAppList.h"

@interface JBSSession : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSString *activeBundleID;
@property (nonatomic, readonly) BOOL active;
- (BOOL)launchBundle:(NSString *)bundleID mode:(JBSMode)mode;
- (void)teardownWithReason:(NSString *)reason;
- (void)reapplyCurrentFrame;
@end

#endif
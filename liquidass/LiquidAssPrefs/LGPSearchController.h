#pragma once

#import <Foundation/Foundation.h>

NSString *LGPinyinJoinedString(NSString *string);
NSString *LGPinyinInitialsString(NSString *string);
NSArray<NSString *> *LGRecentSearchQueries(void);
void LGRememberSearchQuery(NSString *query);

#import "LGPSurfaceController.h"

@interface LGPSearchController : LGPSurfaceController

@end

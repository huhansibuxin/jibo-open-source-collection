#import "JBDWindow.h"
__attribute__((constructor)) static void JBDInit(void){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(NSEC_PER_SEC)),dispatch_get_main_queue(),^{@autoreleasepool{[JBDDancerController.shared start];}});}

#import <UIKit/UIKit.h>
#import "JBSSettings.h"
@interface JBSReaderController : UIViewController
- (instancetype)initWithText:(NSString *)text providers:(JBSTranslationProviderMask)providers controlToken:(NSString *)token;
- (void)disableTranslation;
- (void)cancelForProviderChange;
@end

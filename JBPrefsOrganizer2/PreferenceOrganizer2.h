#import <Foundation/Foundation.h>
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSListController.h>
#import <Preferences/PSTableCell.h>
#import <UIKit/UIKit.h>
#import <substrate.h>
#import "PO2Localizer.h"
#import "PO2Common.h"
#import "PO2Log.h"

#import <Preferences/PreferencesAppController.h>

@interface PreferencesAppController (PreferenceOrganizer2)
- (BOOL)preferenceOrganizerOpenTweakPane:(NSString *)name;
@end

@interface UIImage (Private)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

@interface AppleAppSpecifiersController : PSListController
@end

// 设置根页控制器（Preferences 私有框架），iOS 15/16 上就是它
@interface PSUIPrefsListController : PSListController
@end

@interface JBTweakFolderController : PSListController
@end

@interface TweakSpecifiersController : PSListController
@end

@interface AppStoreAppSpecifiersController : PSListController
@end

@interface SocialAppSpecifiersController : PSListController
@end

#ifndef JBST_PRIVATE_PSLISTCONTROLLER_H
#define JBST_PRIVATE_PSLISTCONTROLLER_H

#import <UIKit/UIKit.h>

// Declarations only. All implementations come from the system Preferences
// framework; do not redeclare private ivars or ship a replacement framework.
@interface PSSpecifier : NSObject
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)value forKey:(NSString *)key;
@end

@interface PSViewController : UIViewController
@end

@interface PSListController : PSViewController
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (NSArray *)specifiers;
- (NSBundle *)bundle;
- (void)reloadSpecifiers;
- (void)reloadSpecifier:(PSSpecifier *)specifier animated:(BOOL)animated;
- (NSIndexPath *)indexPathForSpecifier:(PSSpecifier *)specifier;
- (UITableView *)table;
@end

#endif

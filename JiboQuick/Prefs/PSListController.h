#ifndef JBS_PSLISTCONTROLLER_H
#define JBS_PSLISTCONTROLLER_H
#import <UIKit/UIKit.h>

/* 只做编译期声明：PSListController 属于 Preferences framework，
 * 运行时由 dyld 解析。不声明 ivar，避免假设私有布局。 */
@interface PSListController : UIViewController
- (id)initForContentSize:(CGSize)size;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (NSArray *)specifiers;
- (void)setSpecifiers:(NSArray *)specifiers;
- (NSBundle *)bundle;
- (id)specifierForID:(NSString *)identifier;
- (id)specifierAtIndexPath:(NSIndexPath *)indexPath;
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath;
- (void)reloadSpecifier:(id)specifier;
- (void)reloadSpecifiers;
- (UITableView *)table;
- (id)readPreferenceValue:(id)specifier;
- (void)setPreferenceValue:(id)value specifier:(id)specifier;
@end

@interface PSSpecifier : NSObject
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)value forKey:(NSString *)key;
@end

@interface PSTableCell : UITableViewCell
@property(nonatomic, retain) id specifier;
- (id)initWithStyle:(UITableViewCellStyle)style
    reuseIdentifier:(NSString *)reuseIdentifier
          specifier:(id)specifier;
- (void)refreshCellContentsWithSpecifier:(id)specifier;
@end
#endif
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "PSListController.h"
#import "../Sources/JBSSettings.h"

// A static Objective-C class is discoverable through NSPrincipalClass/detail.
// Its superclass is provided by /System/Library/PrivateFrameworks/Preferences.
@interface JBSTPrefsController : PSListController
- (id)getEnabled:(PSSpecifier *)specifier;
- (void)setEnabled:(id)value specifier:(PSSpecifier *)specifier;
- (id)getMyMemory:(PSSpecifier *)specifier;
- (void)setMyMemory:(id)value specifier:(PSSpecifier *)specifier;
- (id)getBing:(PSSpecifier *)specifier;
- (void)setBing:(id)value specifier:(PSSpecifier *)specifier;
@end

static UISwitch *JBSTFindSwitch(UIView *view) {
    if ([view isKindOfClass:UISwitch.class]) return (UISwitch *)view;
    for (UIView *child in view.subviews) {
        UISwitch *control = JBSTFindSwitch(child);
        if (control) return control;
    }
    return nil;
}

@implementation JBSTPrefsController

- (NSBundle *)bundle {
    return [NSBundle bundleForClass:JBSTPrefsController.class];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Settings may have stayed resident while another process changed the file.
    JBSSettingsReload();
    if ([self respondsToSelector:@selector(reloadSpecifiers)]) {
        [self reloadSpecifiers];
    }
}

- (NSArray *)specifiers {
    // Use the real inherited cache, which Preferences clears during reloads.
    // Do not redeclare a guessed ivar layout or keep an independent cache.
    Ivar cache = class_getInstanceVariable(PSListController.class, "_specifiers");
    NSArray *rows = cache ? object_getIvar(self, cache) : nil;
    if (!rows) {
        rows = [self loadSpecifiersFromPlistName:@"Root" target:self];
        if (rows && cache) object_setIvarWithStrongDefault(self, cache, rows);
    }
    // If a future OS removes that ivar, return the loaded rows uncached.
    return rows;
}

- (id)getEnabled:(PSSpecifier *)specifier {
    // This selector receives the PSSpecifier instance, not a defaults key.
    // JBSSettingsEnabled supplies YES before any setting has been saved.
    (void)specifier;
    JBSSettingsReload();
    return @(JBSSettingsEnabled());
}

- (UITableViewCell *)visibleCellForSpecifier:(PSSpecifier *)specifier {
    if (!specifier) return nil;
    // Prefer the exact cell associated with this specifier. Do not change every
    // UISwitch in the page or interpret the specifier itself as a key string.
    id cachedCell = [specifier propertyForKey:@"cellObject"];
    if ([cachedCell isKindOfClass:UITableViewCell.class]) return cachedCell;
    if ([self respondsToSelector:@selector(indexPathForSpecifier:)] &&
        [self respondsToSelector:@selector(table)]) {
        NSIndexPath *path = [self indexPathForSpecifier:specifier];
        if (path) return [[self table] cellForRowAtIndexPath:path];
    }
    return nil;
}

- (void)refreshEnabledSpecifier:(PSSpecifier *)specifier enabled:(BOOL)enabled {
    // Restore the live control first: a failed write must not leave an "on"
    // switch claiming a change that was never durably saved (or vice versa).
    UITableViewCell *cell = [self visibleCellForSpecifier:specifier];
    UISwitch *control = JBSTFindSwitch(cell.accessoryView);
    if (!control) control = JBSTFindSwitch(cell);
    [control setOn:enabled animated:YES];
    // Also make Preferences discard/re-read the row through getEnabled:.
    if (specifier && [self respondsToSelector:@selector(reloadSpecifier:animated:)]) {
        [self reloadSpecifier:specifier animated:NO];
    }
}

- (void)showWriteFailure:(NSString *)text {
    if (self.presentedViewController) {
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"设置未保存"
                                                                   message:text
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showSettingsWriteFailure {
    [self showWriteFailure:@"无法保存“启用翻译”设置，开关已恢复为当前已保存的状态。请检查偏好设置文件的写入权限后重试；现有隐私同意未被清除。"];
}

- (void)showProviderWriteFailure:(NSString *)label {
    [self showWriteFailure:[NSString stringWithFormat:@"无法保存“%@”设置，开关已恢复为当前已保存状态。请检查偏好设置文件写入权限后重试。", label]];
}

- (void)setProvider:(JBSTranslationProviderMask)provider value:(id)value specifier:(PSSpecifier *)specifier label:(NSString *)label {
    if (![value respondsToSelector:@selector(boolValue)]) { JBSSettingsReload(); [self refreshEnabledSpecifier:specifier enabled:JBSSettingsProviderToggled(provider)]; [self showProviderWriteFailure:label]; return; }
    BOOL requested=[value boolValue];
    BOOL saved=JBSSettingsSetTranslationProviderEnabled(provider,requested);
    JBSSettingsReload();
    BOOL actual=JBSSettingsProviderToggled(provider);
    [self refreshEnabledSpecifier:specifier enabled:actual];
    if (!saved || actual!=requested) [self showProviderWriteFailure:label];
}

- (id)getMyMemory:(PSSpecifier *)specifier { (void)specifier; return @(JBSSettingsProviderToggled(JBSTranslationProviderMyMemory)); }
- (void)setMyMemory:(id)value specifier:(PSSpecifier *)specifier { [self setProvider:JBSTranslationProviderMyMemory value:value specifier:specifier label:@"MyMemory"]; }
- (id)getBing:(PSSpecifier *)specifier { (void)specifier; return @(JBSSettingsProviderToggled(JBSTranslationProviderBing)); }
- (void)setBing:(id)value specifier:(PSSpecifier *)specifier { [self setProvider:JBSTranslationProviderBing value:value specifier:specifier label:@"必应翻译"]; }

- (void)setEnabled:(id)value specifier:(PSSpecifier *)specifier {
    // No -[super setPreferenceValue:specifier:], defaults domain, or independent
    // preference writer here. Both the tweak and this bundle use JBSSettings.
    // The shared writer owns persistence and any Darwin change notification.
    if (![value respondsToSelector:@selector(boolValue)]) {
        JBSSettingsReload();
        [self refreshEnabledSpecifier:specifier enabled:JBSSettingsEnabled()];
        [self showSettingsWriteFailure];
        return;
    }
    BOOL requested = [value boolValue];
    BOOL saved = JBSSettingsSetEnabled(requested);
    // Re-read the persisted value even when the shared writer reports failure.
    JBSSettingsReload();
    BOOL actual = JBSSettingsEnabled();
    [self refreshEnabledSpecifier:specifier enabled:actual];
    if (!saved || actual != requested) [self showSettingsWriteFailure];
}

@end

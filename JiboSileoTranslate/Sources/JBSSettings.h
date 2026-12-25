#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

/// Free, key-less providers only: nothing here needs an account or an API key.
typedef NS_OPTIONS(NSUInteger, JBSTranslationProviderMask) {
    JBSTranslationProviderMyMemory = 1u << 0,
    JBSTranslationProviderBing = 1u << 1
};

FOUNDATION_EXPORT CFStringRef const JBSSettingsDarwinNotification;
FOUNDATION_EXPORT BOOL JBSSettingsEnabled(void);
FOUNDATION_EXPORT NSString *JBSSettingsDisableToken(void);
FOUNDATION_EXPORT JBSTranslationProviderMask JBSSettingsTranslationProviders(void);
FOUNDATION_EXPORT void JBSSettingsReload(void);
FOUNDATION_EXPORT BOOL JBSSettingsSetEnabled(BOOL enabled);
FOUNDATION_EXPORT BOOL JBSSettingsSetTranslationProviderEnabled(JBSTranslationProviderMask provider, BOOL enabled);
FOUNDATION_EXPORT BOOL JBSSettingsProviderToggled(JBSTranslationProviderMask provider);

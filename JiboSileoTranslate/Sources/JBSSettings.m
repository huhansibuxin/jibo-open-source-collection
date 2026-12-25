#import "JBSSettings.h"
CFStringRef const JBSSettingsDarwinNotification=CFSTR("com.jiboteng.sileotranslate.settings.changed");
static BOOL JBSSettingsCached=YES;
static JBSTranslationProviderMask JBSProvidersCached=0;
static BOOL JBSSettingsLoaded=NO;
static NSString *JBSSettingsToken=@"";
static NSString *JBSSettingsPath(void) {
#ifdef JBS_SETTINGS_TESTING
    return [NSProcessInfo.processInfo.environment[@"JBS_SETTINGS_TEST_PATH"] stringByStandardizingPath];
#else
    NSString *home=NSHomeDirectoryForUser(@"mobile");
    return home.length ? [home stringByAppendingPathComponent:@"Library/Preferences/com.jiboteng.sileotranslate.controls.plist"] : nil;
#endif
}
static NSDictionary *JBSSettingsRead(BOOL *valid) {
    NSString *path=JBSSettingsPath();
    if (!path.length) { *valid=NO; return nil; }
    NSError *error=nil;
    NSData *data=[NSData dataWithContentsOfFile:path options:0 error:&error];
    if (!data) {
        *valid=[error.domain isEqualToString:NSCocoaErrorDomain] && error.code==NSFileReadNoSuchFileError;
        return *valid ? @{} : nil;
    }
    id value=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    *valid=[value isKindOfClass:NSDictionary.class];
    return *valid ? value : nil;
}
static BOOL JBSSettingsDecode(NSDictionary *dict,NSString *key,BOOL defaultValue,BOOL *valid) {
    if (!valid || !*valid) return NO;
    id value=dict[key];
    if (!value) return defaultValue;
    if (![value isKindOfClass:NSNumber.class]) { *valid=NO; return NO; }
    return [value boolValue];
}
static JBSTranslationProviderMask JBSSettingsDecodeProviders(NSDictionary *dict,BOOL valid) {
    if (!valid) return 0;
    BOOL ok=YES;
    BOOL myMemory=JBSSettingsDecode(dict,@"ProviderMyMemory",YES,&ok);
    BOOL bing=JBSSettingsDecode(dict,@"ProviderBing",YES,&ok);
    if (!ok) return 0;
    JBSTranslationProviderMask mask=0;
    if (myMemory) mask|=JBSTranslationProviderMyMemory;
    if (bing) mask|=JBSTranslationProviderBing;
    return mask;
}
void JBSSettingsReload(void) {
    BOOL valid=NO; NSDictionary *dict=JBSSettingsRead(&valid);
    BOOL boolValid=valid;
    JBSSettingsCached=JBSSettingsDecode(dict,@"Enabled",YES,&boolValid);
    JBSProvidersCached=JBSSettingsDecodeProviders(dict,valid && boolValid);
    JBSSettingsLoaded=YES;
    id token=dict[@"DisableToken"];
    JBSSettingsToken=valid && (!token || [token isKindOfClass:NSString.class]) ? [token copy] ?: @"" : @"invalid";
    if (token && ![token isKindOfClass:NSString.class]) { JBSSettingsCached=NO; JBSProvidersCached=0; }
}
BOOL JBSSettingsEnabled(void) {
    if (!JBSSettingsLoaded) JBSSettingsReload();
    return JBSSettingsCached;
}
NSString *JBSSettingsDisableToken(void) {
    if (!JBSSettingsLoaded) JBSSettingsReload();
    return JBSSettingsToken;
}
JBSTranslationProviderMask JBSSettingsTranslationProviders(void) {
    if (!JBSSettingsLoaded) JBSSettingsReload();
    return JBSProvidersCached;
}
static BOOL JBSSettingsWrite(NSDictionary *dict) {
    NSString *path=JBSSettingsPath();
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:dict format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    return path.length && data && [data writeToFile:path options:NSDataWritingAtomic error:NULL];
}
static NSString *JBSProviderKey(JBSTranslationProviderMask provider) {
    switch (provider) {
        case JBSTranslationProviderMyMemory: return @"ProviderMyMemory";
        case JBSTranslationProviderBing: return @"ProviderBing";
        default: return nil;
    }
}
BOOL JBSSettingsSetEnabled(BOOL enabled) {
    BOOL valid=NO; NSDictionary *dict=JBSSettingsRead(&valid);
    if (!valid || !JBSSettingsPath().length) { JBSSettingsReload(); return NO; }
    NSMutableDictionary *next=[dict mutableCopy]; next[@"Enabled"]=@(enabled);
    if (!enabled) next[@"DisableToken"]=NSUUID.UUID.UUIDString;
    if (!JBSSettingsWrite(next)) { JBSSettingsReload(); return NO; }
    JBSSettingsReload();
    if (JBSSettingsCached!=enabled) return NO;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),JBSSettingsDarwinNotification,NULL,NULL,YES);
    return YES;
}
BOOL JBSSettingsProviderToggled(JBSTranslationProviderMask provider) {
    NSString *key=JBSProviderKey(provider);
    if (!key) return NO;
    BOOL valid=NO; NSDictionary *dict=JBSSettingsRead(&valid);
    if (!valid) return NO;
    BOOL ok=YES;
    BOOL value=JBSSettingsDecode(dict,key,YES,&ok);
    return ok && value;
}
BOOL JBSSettingsSetTranslationProviderEnabled(JBSTranslationProviderMask provider,BOOL enabled) {
    NSString *key=JBSProviderKey(provider);
    if (!key) return NO;
    BOOL valid=NO; NSDictionary *dict=JBSSettingsRead(&valid);
    if (!valid || !JBSSettingsPath().length) { JBSSettingsReload(); return NO; }
    NSMutableDictionary *next=[dict mutableCopy]; next[key]=@(enabled);
    // Persist every real provider transition, including an OFF/ON pair while
    // Sileo is suspended and Darwin notifications are coalesced.
    BOOL previousValid=YES;
    BOOL previous=JBSSettingsDecode(dict,key,YES,&previousValid);
    if (!enabled && (!previousValid || previous)) next[@"DisableToken"]=NSUUID.UUID.UUIDString;
    if (!JBSSettingsWrite(next)) { JBSSettingsReload(); return NO; }
    JBSSettingsReload();
    if (JBSSettingsProviderToggled(provider)!=enabled) return NO;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),JBSSettingsDarwinNotification,NULL,NULL,YES);
    return YES;
}

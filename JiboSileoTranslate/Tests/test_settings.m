// Real macOS Foundation test; never compile this against replacement headers.
// Compile on macOS with -fobjc-arc -Wall -Wextra -Werror -DJBS_SETTINGS_TESTING.
// Link Foundation and CoreFoundation with Tests/test_settings.m + Sources/JBSSettings.m.
#import <Foundation/Foundation.h>
#import "../Sources/JBSSettings.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef JBS_SETTINGS_TESTING
#error Compile both this test and Sources/JBSSettings.m with -DJBS_SETTINGS_TESTING
#endif

static unsigned long checks;
#define CHECK(...) do { ++checks; if (!(__VA_ARGS__)) { \
    fprintf(stderr, "FAILED line %d: %s\n", __LINE__, #__VA_ARGS__); exit(1); \
} } while (0)

static void WriteObject(NSString *path, id value) {
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:value
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
    CHECK(data != nil && error == nil);
    CHECK([data writeToFile:path options:NSDataWritingAtomic error:&error]);
    CHECK(error == nil);
}

static NSDictionary *ReadDictionary(NSString *path) {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
    CHECK(data != nil && error == nil);
    id value = [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListImmutable format:NULL error:&error];
    CHECK([value isKindOfClass:NSDictionary.class] && error == nil);
    return value;
}

static void CheckStored(NSString *path, BOOL expected, NSDictionary *unknown) {
    NSDictionary *disk = ReadDictionary(path);
    id value = disk[@"Enabled"];
    CHECK([value isKindOfClass:NSNumber.class]);
    // The writer must emit a plist boolean, not a truthy string or integer.
    CHECK(CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID());
    CHECK([value boolValue] == expected);
    id token=disk[@"DisableToken"];
    CHECK(!token || ([token isKindOfClass:NSString.class] && [token length]>0));
    NSMutableDictionary *rest = [disk mutableCopy];
    [rest removeObjectForKey:@"Enabled"];
    [rest removeObjectForKey:@"DisableToken"];
    CHECK([rest isEqualToDictionary:unknown]);
}

static void RunChild(NSString *executable, NSString *mode, BOOL expected) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:executable];
    task.arguments = @[mode, expected ? @"1" : @"0"];
    // Include the test-only path explicitly instead of relying on shell state.
    NSMutableDictionary *environment = [NSProcessInfo.processInfo.environment mutableCopy];
    const char *path = getenv("JBS_SETTINGS_TEST_PATH");
    CHECK(path != NULL);
    environment[@"JBS_SETTINGS_TEST_PATH"] = [NSString stringWithUTF8String:path];
    task.environment = environment;
    task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
    NSError *error = nil;
    CHECK([task launchAndReturnError:&error]);
    CHECK(error == nil);
    [task waitUntilExit];
    CHECK(task.terminationReason == NSTaskTerminationReasonExit);
    CHECK(task.terminationStatus == 0);
}

static void CheckInvalidFile(NSString *path, NSData *bytes) {
    CHECK([bytes writeToFile:path atomically:YES]);
    JBSSettingsReload();
    CHECK(!JBSSettingsEnabled());
    CHECK(!JBSSettingsSetEnabled(YES));
    CHECK(!JBSSettingsEnabled());
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:bytes]);
    CHECK(!JBSSettingsSetEnabled(NO));
    CHECK(!JBSSettingsEnabled());
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:bytes]);
}

int main(int argc, const char *argv[]) { @autoreleasepool {
    if (argc == 3) {
        BOOL expected = strcmp(argv[2], "1") == 0;
        CHECK(getenv("JBS_SETTINGS_TEST_PATH") != NULL);
        if (strcmp(argv[1], "--child-write") == 0) {
            CHECK(JBSSettingsSetEnabled(expected));
        } else {
            CHECK(strcmp(argv[1], "--child-probe") == 0);
        }
        CHECK(JBSSettingsEnabled() == expected);
        JBSSettingsReload();
        CHECK(JBSSettingsEnabled() == expected);
        return 0;
    }
    CHECK(argc == 1);
    char template[] = "/tmp/jbs-settings-XXXXXX";
    char *created = mkdtemp(template);
    CHECK(created != NULL);
    NSString *root = [NSString stringWithUTF8String:created];
    NSString *parent = [root stringByAppendingPathComponent:@"controls"];
    NSString *path = [parent stringByAppendingPathComponent:@"settings.plist"];
    // Must precede the first JBSSettings or NSProcessInfo.environment access.
    CHECK(setenv("JBS_SETTINGS_TEST_PATH", path.fileSystemRepresentation, 1) == 0);
    NSFileManager *fm = NSFileManager.defaultManager;
    CHECK([fm createDirectoryAtPath:parent withIntermediateDirectories:NO attributes:nil error:NULL]);
    NSString *executable = [[[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[0]]]
        absoluteURL] path];
    CHECK(JBSSettingsDarwinNotification != NULL);
    CHECK(CFStringGetLength(JBSSettingsDarwinNotification) > 0);

    // Missing file reads as enabled, without creating a file as a side effect.
    CHECK(![fm fileExistsAtPath:path]);
    CHECK(JBSSettingsEnabled());
    CHECK(![fm fileExistsAtPath:path]);
    JBSSettingsReload();
    CHECK(JBSSettingsEnabled());
    CHECK(JBSSettingsSetEnabled(NO));
    CHECK(!JBSSettingsEnabled());
    CheckStored(path, NO, @{});
    JBSSettingsReload();
    CHECK(!JBSSettingsEnabled());
    CHECK(JBSSettingsSetEnabled(YES));
    CHECK(JBSSettingsEnabled());
    CheckStored(path, YES, @{});

    // All unrelated plist-compatible values must survive read-modify-write.
    NSDictionary *unknown = @{@"FutureOption": @{@"nested": @[@"keep", @42, @YES]},
        @"UnrelatedData": [@"payload" dataUsingEncoding:NSUTF8StringEncoding],
        @"UnrelatedDate": [NSDate dateWithTimeIntervalSince1970:123456789]};
    WriteObject(path, unknown);
    JBSSettingsReload();
    CHECK(JBSSettingsEnabled()); // Missing Enabled key also defaults on.
    for (NSUInteger i = 0; i < 64; ++i) {
        BOOL expected = (i % 2) != 0;
        CHECK(JBSSettingsSetEnabled(expected));
        CHECK(JBSSettingsEnabled() == expected);
        CheckStored(path, expected, unknown);
        JBSSettingsReload();
        CHECK(JBSSettingsEnabled() == expected);
    }

    // Independent writes do not magically mutate an in-process cache.
    NSMutableDictionary *external = [unknown mutableCopy];
    external[@"Enabled"] = @NO;
    WriteObject(path, external);
    CHECK(JBSSettingsEnabled());
    JBSSettingsReload();
    CHECK(!JBSSettingsEnabled());
    external[@"Enabled"] = @YES;
    WriteObject(path, external);
    CHECK(!JBSSettingsEnabled());
    JBSSettingsReload();
    CHECK(JBSSettingsEnabled());

    // A fresh exec has independent statics and sees the same durable file.
    RunChild(executable, @"--child-probe", YES);
    RunChild(executable, @"--child-write", NO);
    CHECK(JBSSettingsEnabled());
    CheckStored(path, NO, unknown);
    JBSSettingsReload();
    CHECK(!JBSSettingsEnabled());
    RunChild(executable, @"--child-probe", NO);
    RunChild(executable, @"--child-write", YES);
    CHECK(!JBSSettingsEnabled());
    JBSSettingsReload();
    CHECK(JBSSettingsEnabled());
    CheckStored(path, YES, unknown);

    // A successful OFF cannot be lost when the final value returns to ON.
    NSString *beforeToggle=[JBSSettingsDisableToken() copy];
    RunChild(executable, @"--child-write", NO);
    RunChild(executable, @"--child-write", YES);
    CHECK(JBSSettingsEnabled()); // No notification delivery is needed for this test.
    CHECK([JBSSettingsDisableToken() isEqualToString:beforeToggle]);
    JBSSettingsReload();
    CHECK(JBSSettingsEnabled());
    NSString *afterToggle=[JBSSettingsDisableToken() copy];
    CHECK(afterToggle.length>0 && ![beforeToggle isEqualToString:afterToggle]);
    for (NSUInteger i = 0; i < 8; ++i) {
        JBSSettingsReload();
        CHECK([JBSSettingsDisableToken() isEqualToString:afterToggle]);
    }
    CHECK(JBSSettingsSetEnabled(YES));
    CHECK([JBSSettingsDisableToken() isEqualToString:afterToggle]);

    // A provider OFF/ON round trip must rotate and retain the durable token,
    // even if the consumer observes only the final enabled provider mask.
    NSString *beforeProviderToggle=[JBSSettingsDisableToken() copy];
    CHECK(JBSSettingsSetTranslationProviderEnabled(JBSTranslationProviderMyMemory,NO));
    NSString *providerOffToken=[JBSSettingsDisableToken() copy];
    CHECK(providerOffToken.length>0 && ![beforeProviderToggle isEqualToString:providerOffToken]);
    CHECK((JBSSettingsTranslationProviders() & JBSTranslationProviderMyMemory)==0);
    CHECK(JBSSettingsSetTranslationProviderEnabled(JBSTranslationProviderMyMemory,YES));
    CHECK((JBSSettingsTranslationProviders() & JBSTranslationProviderMyMemory)!=0);
    CHECK([JBSSettingsDisableToken() isEqualToString:providerOffToken]);
    CHECK(JBSSettingsSetTranslationProviderEnabled(JBSTranslationProviderMyMemory,YES));
    CHECK([JBSSettingsDisableToken() isEqualToString:providerOffToken]);
    RunChild(executable, @"--child-probe", YES);
    JBSSettingsReload();
    CHECK([JBSSettingsDisableToken() isEqualToString:providerOffToken]);

    // Bool/NSNumber decoding is explicit; NSString's boolValue is not accepted.
    NSArray *values = @[@YES, @NO, @0, @1, @2, @(-1), @"YES", @"NO", @"1",
        @[], @{}, [NSData data], [NSDate dateWithTimeIntervalSince1970:0]];
    for (id value in values) {
        external[@"Enabled"] = value;
        WriteObject(path, external);
        JBSSettingsReload();
        BOOL expected = [value isKindOfClass:NSNumber.class] && [value boolValue];
        CHECK(JBSSettingsEnabled() == expected);
        // A valid dictionary with an invalid Enabled value can be repaired.
        CHECK(JBSSettingsSetEnabled(!expected));
        CHECK(JBSSettingsEnabled() == !expected);
        CheckStored(path, !expected, unknown);
    }

    CheckInvalidFile(path, [@"not a property list\n" dataUsingEncoding:NSUTF8StringEncoding]);
    CheckInvalidFile(path, [NSData data]);
    for (id badRoot in @[@[], @"not a dictionary", @7]) {
        WriteObject(path, badRoot);
        CheckInvalidFile(path, [NSData dataWithContentsOfFile:path]);
    }
    // A failed write must refresh stale YES, not retain a fictional success.
    WriteObject(path, @{@"Enabled": @YES});
    JBSSettingsReload();
    CHECK(JBSSettingsEnabled());
    NSData *broken = [@"<broken>" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([broken writeToFile:path atomically:YES]);
    CHECK(!JBSSettingsSetEnabled(YES));
    CHECK(!JBSSettingsEnabled());
    CHECK([[NSData dataWithContentsOfFile:path] isEqualToData:broken]);

    // A directory at the target is not a missing file; preserve it and fail closed.
    CHECK([fm removeItemAtPath:path error:NULL]);
    CHECK([fm createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:NULL]);
    JBSSettingsReload();
    CHECK(!JBSSettingsEnabled());
    CHECK(!JBSSettingsSetEnabled(YES));
    CHECK(!JBSSettingsEnabled());
    BOOL isDirectory = NO;
    CHECK([fm fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory);
    CHECK([fm removeItemAtPath:path error:NULL]);

    // Test a readable file whose parent is unwritable on ordinary CI accounts.
    // UID 0 bypasses mode bits; do not turn that into a false test failure.
    BOOL permissionCaseSkipped = geteuid() == 0;
    WriteObject(path, @{@"Enabled": @YES});
    JBSSettingsReload();
    if (!permissionCaseSkipped) {
        CHECK(chmod(parent.fileSystemRepresentation, 0500) == 0);
        BOOL saved = JBSSettingsSetEnabled(NO);
        CHECK(chmod(parent.fileSystemRepresentation, 0700) == 0);
        CHECK(!saved);
        CHECK(JBSSettingsEnabled());
        CheckStored(path, YES, @{});
    }

    // Missing parents must not be auto-created. Actual missing-file state is ON,
    // even when the stale cache and the requested value were both OFF.
    CHECK(JBSSettingsSetEnabled(NO));
    CHECK(!JBSSettingsEnabled());
    CHECK([fm removeItemAtPath:parent error:NULL]);
    CHECK(!JBSSettingsSetEnabled(NO));
    CHECK(JBSSettingsEnabled());
    CHECK(![fm fileExistsAtPath:parent]);
    CHECK(![fm fileExistsAtPath:path]);
    JBSSettingsReload();
    CHECK(JBSSettingsEnabled());
    CHECK(!JBSSettingsSetEnabled(YES));
    CHECK(JBSSettingsEnabled());
    CHECK(![fm fileExistsAtPath:parent]);

    CHECK([fm removeItemAtPath:root error:NULL]);
    printf("{\"settings_foundation_checks\":%lu,\"toggle_cycles\":64,"
        "\"child_processes\":6,\"permission_case_skipped\":%s,"
        "\"darwin_delivery_tested\":false,\"device_tested\":false,\"success\":true}\n",
        checks, permissionCaseSkipped ? "true" : "false");
} return 0; }

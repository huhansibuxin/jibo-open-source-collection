#import "DDRootListController.h"
#import <CoreFoundation/CoreFoundation.h>

static NSString *const DDRootListControllerDomain = @"com.jiboteng.deskdancer";

@implementation DDRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"季伯桌面舞者";
}

- (void)resetDefaults {
    NSDictionary *defaults = @{
        @"enabled": @YES,
        @"style": @0,
        @"colorIdx": @0,
        @"size": @96,
        @"speed": @1.0,
        @"anchorX": @50,
        @"bottom": @88,
        @"opacity": @100,
        @"shadow": @YES,
    };
    CFStringRef domain = CFStringCreateWithCString(kCFAllocatorDefault, DDRootListControllerDomain.UTF8String, kCFStringEncodingUTF8);
    for (NSString *key in defaults) {
        CFStringRef cfKey = CFStringCreateWithCString(kCFAllocatorDefault, key.UTF8String, kCFStringEncodingUTF8);
        CFPreferencesSetAppValue(cfKey, (__bridge CFPropertyListRef)defaults[key], domain);
        if (cfKey) CFRelease(cfKey);
    }
    if (domain) {
        CFPreferencesAppSynchronize(domain);
        CFRelease(domain);
    }
    [self reloadSpecifiers];
}

@end

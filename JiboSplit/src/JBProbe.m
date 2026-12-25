// 探针 dylib：只做一件事——证明「SpringBoard 里到底有没有加载我们的 dylib」。
// 和主 dylib 用完全相同的工具链、架构（arm64）、签名、过滤器，唯一变量是内容极简。
// 它会写 com.jiboteng.split 的 JBProbe=YES，供设置页那个灰开关显示。
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>

#ifndef JB_PROBE_KEY
#define JB_PROBE_KEY @"JBProbe"
#endif
#ifndef JB_PROBE_TAG
#define JB_PROBE_TAG @"probe"
#endif

static void JBProbeSet(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value,
                             CFSTR("com.jiboteng.split"));
    CFPreferencesAppSynchronize(CFSTR("com.jiboteng.split"));
}

__attribute__((constructor)) static void JBProbeInit(void) {
    @autoreleasepool {
        JBProbeSet(JB_PROBE_KEY, @YES);
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:@"/var/mobile/Library/JiboSplit" withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *line = [NSString stringWithFormat:@"PROBE %@ iOS %@ 已加载\n", JB_PROBE_TAG, [[UIDevice currentDevice] systemVersion]];
        NSString *p = [NSString stringWithFormat:@"/var/mobile/Library/JiboSplit/%@.txt", JB_PROBE_TAG];
        NSString *old = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:NULL] ?: @"";
        [[old stringByAppendingString:line] writeToFile:p atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    }
}

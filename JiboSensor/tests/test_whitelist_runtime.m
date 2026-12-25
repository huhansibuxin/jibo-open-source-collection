// tests/test_whitelist_runtime.m — 真实 Foundation 环境下的白名单真值表测试
//
// 为什么必须在 CI 里跑：白名单的四种组合只要有一种判反，就会出现
// "应该屏蔽的没屏蔽" 或 "全被屏蔽"，静态审查看不出来。
// 这里用真实的 CFPreferences 写入/读出，直接调 SSProcessAllowed()。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#include <stdio.h>
#import "SSShared.h"

static int g_pass, g_fail;

static void ck(const char *name, BOOL ok) {
    if (ok) { g_pass++; printf("PASS  %s\n", name); }
    else    { g_fail++; printf("FAIL  %s\n", name); }
}

static void set_bool(const char *key, BOOL v) {
    CFStringRef k = CFStringCreateWithCString(NULL, key, kCFStringEncodingUTF8);
    CFPreferencesSetAppValue(k, (__bridge CFPropertyListRef)@(v), CFSTR(SS_DOMAIN));
    CFRelease(k);
}

static void set_apps(NSArray *apps) {
    CFPreferencesSetAppValue(CFSTR("ss.apps"),
                             (__bridge CFPropertyListRef)apps, CFSTR(SS_DOMAIN));
}

static void sync_prefs(void) { CFPreferencesAppSynchronize(CFSTR(SS_DOMAIN)); }

static void clear_all(void) {
    for (NSString *k in @[@"ss.enabled", @"ss.springboard", @"ss.appsOnly",
                          @"ss.gyro", @"ss.accel", @"ss.mag", @"ss.motion",
                          @"ss.altimeter", @"ss.pedometer", @"ss.activity", @"ss.apps"])
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, CFSTR(SS_DOMAIN));
    sync_prefs();
}

int main(void) {
    @autoreleasepool {
        NSString *selfID = SSProcessBundleID();
        printf("test process bundle id = %s\n", selfID.UTF8String ?: "(nil)");
        ck("能取到进程标识", selfID.length > 0);

        // ---- 1) appsOnly 关闭 -> 全部生效 ----
        clear_all();
        set_bool("ss.appsOnly", NO);
        sync_prefs();
        ck("appsOnly 关闭时返回 YES（全部生效）", SSProcessAllowed() == YES);

        // ---- 2) appsOnly 打开 + 空名单 -> 不生效 ----
        clear_all();
        set_bool("ss.appsOnly", YES);
        set_apps(@[]);
        sync_prefs();
        ck("appsOnly 打开且名单为空时返回 NO", SSProcessAllowed() == NO);

        // ---- 3) appsOnly 打开 + 自己在名单里 -> 生效 ----
        clear_all();
        set_bool("ss.appsOnly", YES);
        set_apps(@[selfID]);
        sync_prefs();
        ck("自己在名单里时返回 YES", SSProcessAllowed() == YES);

        // ---- 4) appsOnly 打开 + 自己不在名单 -> 不生效 ----
        clear_all();
        set_bool("ss.appsOnly", YES);
        set_apps(@[@"com.example.definitely.not.this.process"]);
        sync_prefs();
        ck("自己不在名单里时返回 NO", SSProcessAllowed() == NO);

        // ---- 5) 去重与非法项过滤（含存储层诊断）----
        clear_all();
        set_apps(@[@"com.a", @"com.a", @"", [NSNumber numberWithInt:1], @"com.b"]);
        sync_prefs();
        CFPropertyListRef stored = CFPreferencesCopyAppValue(CFSTR("ss.apps"),
                                                            CFSTR(SS_DOMAIN));
        if (stored) {
            printf("stored class = %s\n",
                   class_getName(object_getClass((__bridge id)stored)));
            printf("stored = %s\n",
                   [[(__bridge id)stored description] UTF8String] ?: "(null)");
            CFRelease(stored);
        } else {
            printf("stored = (null)\n");
        }

        NSArray *read = SSReadAppList();
        printf("read count = %lu -> %s\n", (unsigned long)read.count,
               [[read description] UTF8String] ?: "(null)");
        ck("非法项与重复项被过滤后只剩 2 项", read.count == 2);
        ck("丢弃空串", ![read containsObject:@""]);
        ck("丢弃数字项", ![read containsObject:@1]);
        ck("合法的两项仍在", [read containsObject:@"com.a"] && [read containsObject:@"com.b"]);

        // ---- 6) 空串不会误命中 ----
        clear_all();
        set_bool("ss.appsOnly", YES);
        set_apps(@[@"", @" "]);
        sync_prefs();
        ck("名单里只有空白项时不生效", SSProcessAllowed() == NO);

        // ---- 7) 掩码与开关组合 ----
        clear_all();
        set_bool("ss.enabled", YES);
        set_bool("ss.appsOnly", NO);
        sync_prefs();
        SSConfig c = SSReadConfig();
        ck("总开关能读到 YES", c.enabled == YES);
        printf("mask=0x%x\n", c.mask);
        ck("分项默认全勾（mask == SS_ALL_BITS）", (c.mask & SS_ALL_BITS) == SS_ALL_BITS);
        set_bool("ss.gyro", NO);
        sync_prefs();
        c = SSReadConfig();
        ck("关掉陀螺仪后 mask 不含该位", (c.mask & SS_GYRO) == 0);
        ck("其它位仍保留", (c.mask & SS_ACCEL) != 0);

        clear_all();
        printf("\n%d passed, %d failed\n", g_pass, g_fail);
        return g_fail == 0 ? 0 : 1;
    }
}
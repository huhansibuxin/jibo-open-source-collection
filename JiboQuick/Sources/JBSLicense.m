#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

/* 赞助解锁：离线白名单码。
 * 本文件不引用主 dylib 任何外部符号，同时编进 SpringBoard 侧 dylib 和
 * Preferences bundle（两个 Mach-O 各持一份拷贝，避免跨进程符号依赖）。
 * 授权标记写在主偏好域，两边都能读写。 */

static NSString *const kJBSLicenseDomain = @"com.jiboteng.quick";
static NSString *const kJBSLicenseKey = @"Unlocked";

/* 进程内缓存：之前每次查询都先 CFPreferencesSynchronize 再从 cfprefsd 拷一份，
 * 设置页一屏要问好几次，键盘弹起/表格重排时全压在主线程上 —— 输激活码那种
 * "每按一下都顿一下"就是这么来的。授权值只在解锁那一刻变，缓存完全够用。 */
static BOOL gJBSLicenseCached = NO;
static BOOL gJBSLicenseLoaded = NO;

BOOL JBSLicenseIsUnlocked(void) {
    if (gJBSLicenseLoaded) return gJBSLicenseCached;
    gJBSLicenseLoaded = YES;
    CFBooleanRef v = (CFBooleanRef)CFPreferencesCopyAppValue(
        (__bridge CFStringRef)kJBSLicenseKey, (__bridge CFStringRef)kJBSLicenseDomain);
    gJBSLicenseCached = v && CFBooleanGetValue(v);
    if (v) CFRelease(v);
    return gJBSLicenseCached;
}

void JBSLicenseSetUnlocked(BOOL on) {
    /* 主线程只改内存缓存 —— 设置页所有"是否解锁"的判断都走缓存，立刻生效。
     * 真正的 CFPreferencesSetAppValue 也是同步 XPC（到 cfprefsd），以前放在
     * 主线程上，真机上点完"解锁"会硬卡一下；现在整段丢到后台。
     * 代价：SpringBoard 侧要等下次冷启/respring 才读到新值 —— 本来就要 respring。 */
    gJBSLicenseCached = on;
    gJBSLicenseLoaded = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        /* 再等 1.2 秒才碰 cfprefsd：点"解锁"这一瞬间键盘正在收、卡片正在拆，
         * 这时候再去同步写盘，主线程那几帧就被拖住了。 */
        CFPreferencesSetAppValue((__bridge CFStringRef)kJBSLicenseKey,
                                 on ? kCFBooleanTrue : kCFBooleanFalse,
                                 (__bridge CFStringRef)kJBSLicenseDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kJBSLicenseDomain);
    });
}

static NSArray<NSString *> *JBSLicenseWhitelist(void) {
    static NSArray *codes = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        codes = @[
            @"JIBO-2JH6-Q4D3-V9M4",
            @"JIBO-2NX2-AHUE-JXW3",
            @"JIBO-2SDF-MPQJ-8J3A",
            @"JIBO-35VG-CTTJ-5M5Z",
            @"JIBO-3FSW-CUSG-WRTP",
            @"JIBO-3SKS-YRCP-KK8A",
            @"JIBO-42HY-GPWE-A4SG",
            @"JIBO-4KXM-MSMR-A2YR",
            @"JIBO-4TCD-UEDG-FPUH",
            @"JIBO-4UV2-35MA-T44S",
            @"JIBO-54Y5-P4DF-2E4W",
            @"JIBO-552K-XSJ9-FSD4",
            @"JIBO-57NM-EV9P-PJEQ",
            @"JIBO-59VJ-HSC4-DPBR",
            @"JIBO-5CV7-S7YT-7PEB",
            @"JIBO-5D56-BAX9-VM8N",
            @"JIBO-5QMS-NTD2-GFRN",
            @"JIBO-5S6B-V54C-PXFB",
            @"JIBO-6TN9-8M34-PFUN",
            @"JIBO-79UR-E57V-MS99",
            @"JIBO-7KGE-BPMD-C8D4",
            @"JIBO-7QEB-FNTZ-G2EY",
            @"JIBO-85YW-6TR9-8HP5",
            @"JIBO-87S4-MEHS-FUY5",
            @"JIBO-8U5H-SJSB-3GJ3",
            @"JIBO-8W9X-EUDH-N733",
            @"JIBO-999T-BRCC-36GE",
            @"JIBO-9GK3-PTKT-QDJF",
            @"JIBO-9P94-VDYE-W3MH",
            @"JIBO-9PRF-AQ86-VKDK",
            @"JIBO-9V36-3ESH-SBC3",
            @"JIBO-A4ME-2YMN-F5JF",
            @"JIBO-AFJB-T6BT-4QMA",
            @"JIBO-AWS5-5HZB-CXAA",
            @"JIBO-B8EJ-GFMD-Z3XW",
            @"JIBO-BVT8-6NHY-F395",
            @"JIBO-BXPV-Y9B2-ZWF5",
            @"JIBO-C9WC-3RC5-GWRC",
            @"JIBO-CZ2U-CAUE-FDX6",
            @"JIBO-CZYQ-6GAY-NU54",
            @"JIBO-D5MX-X3XM-CBXM",
            @"JIBO-DSXX-93VK-6T36",
            @"JIBO-DU3S-VV3F-U2TZ",
            @"JIBO-E249-RUSN-69BH",
            @"JIBO-EKME-HRUM-M9A2",
            @"JIBO-EKNP-7BDJ-ZUMD",
            @"JIBO-EXZX-8YJ8-37NF",
            @"JIBO-FDGS-3MYU-UZ2M",
            @"JIBO-FFSB-83BP-NNKJ",
            @"JIBO-FN47-UYD4-QA3N",
            @"JIBO-G5ZE-9D2U-JU5D",
            @"JIBO-GQKG-JH4Y-2ZXU",
            @"JIBO-GQUK-EH8P-DSBQ",
            @"JIBO-GTSV-6HXE-CEGC",
            @"JIBO-GV8E-JHUE-AQWE",
            @"JIBO-H3CF-N6HN-GNGM",
            @"JIBO-H9DA-KJWP-KDUW",
            @"JIBO-HEY6-ZRJ8-8ZBS",
            @"JIBO-HKPT-FT9M-E2P9",
            @"JIBO-HY4F-TVBS-RPNV",
            @"JIBO-KCPP-F6MQ-E2NX",
            @"JIBO-KVZ4-JATT-GBJE",
            @"JIBO-KXNU-MX9X-XX72",
            @"JIBO-MHD9-6HDX-NAMU",
            @"JIBO-N8TU-PPZB-ZPRY",
            @"JIBO-PGW9-8NM5-5KRC",
            @"JIBO-PJR4-276S-N945",
            @"JIBO-Q9PS-J5DU-ZJTE",
            @"JIBO-QDXG-8WBM-E7QA",
            @"JIBO-QK6Y-UJYX-89PY",
            @"JIBO-QMYE-M3CE-YB7N",
            @"JIBO-QP8K-GSG5-CNWY",
            @"JIBO-RTXZ-XWPV-DXEU",
            @"JIBO-RXQ8-M6N5-F2NB",
            @"JIBO-S3E4-55F4-CVV5",
            @"JIBO-SKP8-W9JU-TQ7A",
            @"JIBO-SVCJ-FSEP-VSYM",
            @"JIBO-SVSQ-5EJS-AYEP",
            @"JIBO-T4TA-9SKB-GB2D",
            @"JIBO-TEWU-X3YJ-N27C",
            @"JIBO-TJVC-5KFT-CWTG",
            @"JIBO-TW8E-K6B3-W27N",
            @"JIBO-UDN3-PH6N-K9Q9",
            @"JIBO-UHW4-FQGZ-72ZP",
            @"JIBO-UJR9-DUCN-6KX8",
            @"JIBO-VFGS-3W3D-QJA2",
            @"JIBO-VQRW-ZWU8-58F8",
            @"JIBO-VUCP-S9R2-AT2A",
            @"JIBO-VXUM-YHR4-G6F8",
            @"JIBO-WJXZ-A9K6-VQ7V",
            @"JIBO-XUJW-TZNS-ZHPM",
            @"JIBO-Y235-QM4E-42XM",
            @"JIBO-YC3M-DPM9-ABS9",
            @"JIBO-YCTN-K7TH-7P4M",
            @"JIBO-YK5M-M2WV-2MD3",
            @"JIBO-YT5S-7P55-8YDT",
            @"JIBO-YX5Q-8E7C-ANJK",
            @"JIBO-Z7D9-YCCT-3W5N",
            @"JIBO-Z88F-QBTM-4F3Y",
            @"JIBO-Z8U9-KUNU-5RNR",
        ];
    });
    return codes;
}

BOOL JBSLicenseCheckCode(NSString *input) {
    if (!input.length) return NO;
    NSString *code = [[input stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    return [JBSLicenseWhitelist() containsObject:code];
}

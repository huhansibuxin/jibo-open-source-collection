#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#import "PSListController.h"
#import "../Sources/JBSQuick.h"
#import "../Sources/JBSChangelog.h"
#import <sqlite3.h>
#include <stdarg.h>

/* 设置页是独立进程（Preferences），**不能**引用主插件的类：
 * JBSClipStore 只编进 SpringBoard 的 dylib，Preferences 里没有这个符号，
 * 1.0.0 表现就是整页 "symbol not found in flat namespace '_OBJC_CLASS_$_JBSClipStore'"。
 * 这里改成直接读同一个 sqlite 文件，功能一样却不跨进程依赖。 */
static NSString *const kClipDBPath = @"/var/mobile/Library/JiboQuick/clip.db";

static sqlite3 *JBSClipDBOpen(void) {
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(kClipDBPath.fileSystemRepresentation, &db,
                        SQLITE_OPEN_READWRITE, NULL) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        return NULL;
    }
    return db;
}

static NSInteger JBSClipRowCount(void) {
    sqlite3 *db = JBSClipDBOpen();
    if (!db) return 0;
    NSInteger n = 0;
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM clips", -1, &st, NULL) == SQLITE_OK
        && sqlite3_step(st) == SQLITE_ROW) {
        n = (NSInteger)sqlite3_column_int64(st, 0);
    }
    sqlite3_finalize(st);
    sqlite3_close(db);
    return n;
}

static unsigned long long JBSClipDiskBytes(void) {
    NSDictionary *attr = [NSFileManager.defaultManager attributesOfItemAtPath:kClipDBPath error:NULL];
    return attr ? [attr fileSize] : 0;
}

static BOOL JBSClipDeleteAll(void) {
    sqlite3 *db = JBSClipDBOpen();
    if (!db) return NO;
    BOOL ok = sqlite3_exec(db, "DELETE FROM clips", NULL, NULL, NULL) == SQLITE_OK;
    if (ok) sqlite3_exec(db, "VACUUM", NULL, NULL, NULL);
    sqlite3_close(db);
    return ok;
}

/* 设置页。
 * 沿用 JiboSplit 已验证的形态：真正的 PreferenceBundle 可执行文件
 * （ldid + entitlements 签名），不在 DynamicLibraries 里留注入副本。
 *
 * 两个必须自己画的控件（系统 specifier 在这套 Preferences 里不工作）：
 *   1) 滑块：PSSliderCell 在 iOS 15+ 不响应拖动
 *   2) 单选：PSRadioGroupSpecifier 只画标题、不画选项
 * 所以都用自绘 cell + 直接写偏好域。
 */

static NSString *const kDomain = @"com.jiboteng.quick";

/* 赞助解锁：与主 dylib 共用同一份 JBSLicense.m（各编一份，无跨进程符号依赖）。 */
extern BOOL JBSLicenseIsUnlocked(void);
extern void JBSLicenseSetUnlocked(BOOL on);
extern BOOL JBSLicenseCheckCode(NSString *input);

/* 定义在下方色板那一节，这里先声明：行内要显示当前颜色的名字、顶部卡片要用主色 */
/* 面板主题：和 Sources/JBSRingView.m 里的 JBSPanelTheme* 一一对应。
 * 设置页只负责让人挑，具体怎么画在桌面侧。 */
static NSArray<NSString *> *JBSPanelThemeNames(void) {
    return @[@"深色玻璃 · 默认", @"液态玻璃", @"纯黑 OLED", @"浅色磨砂",
             @"跟随短柄色", @"霓虹描边", @"日落琥珀", @"雾紫星夜",
             @"穿越火线怀旧频道"];
}

static NSString *JBSPanelThemeName(NSInteger i) {
    NSArray<NSString *> *n = JBSPanelThemeNames();
    if (i < 0 || i >= (NSInteger)n.count) return n[0];
    return n[(NSUInteger)i];
}

/* 注销方式：0 彻底注销（killall SpringBoard，默认）/ 1 ldrestart。
 * 「软重载」按作者要求从选项里撤掉了，设置里只剩这两档。 */
static NSArray<NSString *> *JBSRespringModeNames(void) {
    return @[@"彻底注销 · 重启桌面", @"ldrestart · 用户空间重启"];
}

static NSString *JBSRespringModeName(NSInteger i) {
    NSArray<NSString *> *n = JBSRespringModeNames();
    if (i < 0 || i >= (NSInteger)n.count) return n[0];
    return n[(NSUInteger)i];
}

static NSArray<NSString *> *JBSHandleColorNames(void);
static UIColor *JBSHandleColorSwatch(NSInteger i);
static UIColor *JBSPanelAccent(void);

/* 面板是独立进程：绝不能调用 JBSQuickPrefBool 这类只编进 SpringBoard
 * dylib 的函数。1.1.4 就栽在这——Preferences dlopen 报
 * symbol not found in flat namespace '_JBSQuickPrefBool'，设置页直接打不开。 */
/* 设置页偏好读取：整域快照 + 0.4 秒缓存。
 *
 * 为什么必须这么改：以前每个读点都是"先 CFPreferencesAppSynchronize 再拷一个键"，
 * 前者是同步落盘 IPC。一屏 39 行、每行读 1~2 个键，一次 reload 就是几十次同步
 * IPC 压在主线程；cfprefsd 正被别的插件占着时，输完激活码点"解锁"整页冻住
 * 好几秒就是这么来的。现在一次 CopyMultiple 拿全量、缓存 0.4 秒，
 * 写操作同步更新缓存，reload 一屏最多一次 IPC。 */
static NSMutableDictionary *gJBSPrefCache = nil;
static NSTimeInterval gJBSPrefCacheAt = 0;

static id JBSPrefValue(NSString *key, id fallback) {
    if (!key.length) return fallback;
    NSTimeInterval now = NSDate.date.timeIntervalSinceReferenceDate;
    if (!gJBSPrefCache || now - gJBSPrefCacheAt > 0.4) {
        CFDictionaryRef d = CFPreferencesCopyMultiple(NULL, (__bridge CFStringRef)kDomain,
                                                      kCFPreferencesCurrentUser,
                                                      kCFPreferencesAnyHost);
        gJBSPrefCache = d ? [(__bridge_transfer NSDictionary *)d mutableCopy]
                          : [NSMutableDictionary new];
        gJBSPrefCacheAt = now;
    }
    id v = gJBSPrefCache[key];
    return v ?: fallback;
}

static void JBSPrefStore(NSString *key, id value) {
    if (!key.length) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)kDomain);
    if (gJBSPrefCache) {
        if (value) gJBSPrefCache[key] = value;
        else [gJBSPrefCache removeObjectForKey:key];
    }
    gJBSPrefCacheAt = NSDate.date.timeIntervalSinceReferenceDate;
}

static BOOL JBSPanelPrefBool(NSString *key, BOOL fallback) {
    id v = JBSPrefValue(key, nil);
    return v ? [v boolValue] : fallback;
}
static NSString *const kLogPath = @"/var/mobile/Library/JiboQuick/quick.log";

/* 设置页自己的日志：和主插件写同一个文件，这样"设置项一闪退"时
 * 用户还能从「查看运行日志」看到崩溃前的最后一句。 */
static void JBSPrefsLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"[prefs] %@\n", body];

    /* 日志一律后台串行写。以前是在调用点同步 open/seek/write/close，
     * 激活码这种一次要打四五条日志的路径上，就是四五次同步文件 I/O 压在主线程。 */
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.jiboteng.quick.prefslog", DISPATCH_QUEUE_SERIAL);
    });
    dispatch_async(q, ^{
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm fileExistsAtPath:kLogPath]) {
            [fm createDirectoryAtPath:[kLogPath stringByDeletingLastPathComponent]
          withIntermediateDirectories:YES attributes:nil error:NULL];
        }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kLogPath];
        if (fh) {
            @try {
                [fh seekToEndOfFile];
                [fh writeData:data];
                [fh closeFile];
            } @catch (id e) { }
        } else {
            [data writeToFile:kLogPath atomically:NO];
        }
    });
}

/* PreferenceLoader / Preferences 在别的进程里给我们发消息，任何未捕获异常
 * 都等于"设置页点一下就闪退、还查不到原因"。这里装一个兜底：
 * 崩溃前把异常名、原因（含 unrecognized selector 的目标对象和 selector）
 * 和调用栈写进 quick.log，用户下次能在「查看运行日志」里看到。 */
static void JBSPrefsUncaught(NSException *e) {
    JBSPrefsLog(@"未捕获异常 %@：%@", e.name, e.reason);
    JBSPrefsLog(@"栈：%@", [e.callStackSymbols componentsJoinedByString:@" | "]);
}

__attribute__((constructor)) static void JBSPrefsInstallCrashLogger(void) {
    NSSetUncaughtExceptionHandler(&JBSPrefsUncaught);
}

static void JBSPostChanged(void) {
    /* 这里以前还带一次 CFPreferencesAppSynchronize（同步落盘）。SetAppValue 之后
     * cfprefsd 内存值已经是最新，SpringBoard 侧 CopyAppValue 立刻读得到，
     * 落盘由 cfprefsd 自己合并 —— 每次拨开关都硬等落盘是没必要的卡顿源。 */
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.jiboteng.quick/preferences"),
                                         NULL, NULL, true);
}

#pragma mark - 设置页主体

static NSBundle *panel;   /* panelBundle() 的缓存，避免每次都走 dladdr */

/* 父类必须是 UIViewController，不能是 PSListController。
 *
 * 1.1.5/1.1.6 的真机崩溃都出在父类身上：表格布局时 UITableView 会问
 * PSListController 的 estimatedHeight / 自定义段头高度，它转手去读自己的
 * _specifiers 数组 —— 而本控制器一条 specifier 都没装，
 * 1.1.5 是空指针 SIGSEGV，1.1.6 是 NSArray 越界 SIGABRT。
 * 既然表格和数据全是自绘的，干脆不继承它。
 * 类里仍不声明 ivar，数据全放静态变量。 */
@interface JBSQuickPrefsController : UIViewController <UITableViewDataSource, UITableViewDelegate>
- (void)pickMyQRImage:(id)sender;
- (void)clearMyQRImage:(id)sender;
- (void)checkMyQRImage:(id)sender;
- (void)pasteMyQRImage:(id)sender;
- (BOOL)presentLegacyImagePicker;
@end

static NSArray *gJBSSpecifiers;


static NSBundle *panelBundle(void) {
    if (panel && [panel pathForResource:@"Root" ofType:@"plist"]) return panel;
    /* <jbroot>/Library/MobileSubstrate/DynamicLibraries/JiboQuickPrefs.dylib
     *   → <jbroot>/Library/PreferenceBundles/JiboQuickPrefs.bundle
     * rootless 下 jbroot 是 /var/jb，roothide 下是 /。用 dladdr 推导，
     * 两种方案都不用写死路径。 */
    Dl_info info;
    if (dladdr((void *)&panelBundle, &info) && info.dli_fname) {
        NSString *dylib = [NSString stringWithUTF8String:info.dli_fname];
        NSString *library = [[[dylib stringByDeletingLastPathComponent]
                              stringByDeletingLastPathComponent]
                             stringByDeletingLastPathComponent];
        NSString *path = [library stringByAppendingPathComponent:@"PreferenceBundles/JiboQuickPrefs.bundle"];
        NSBundle *found = [NSBundle bundleWithPath:path];
        if (found) panel = found;
    }
    if (!panel) panel = [NSBundle bundleForClass:JBSQuickPrefsController.class];
    return panel;
}

/* ---------------- 自绘浮层 ----------------
 * 1.1.0 的真机日志证明：动作全都进来了（"动作 showStats 开始"），但
 * [self presentViewController:] 什么也不显示，[self.navigationController
 * pushViewController:] 同样没反应 —— Preferences 里这个控制器不是弹层的
 * 合适 owner。所以提示、确认、日志全部自己画，直接挂到窗口上。 */
static UIView *gJBSOverlay;
/* 赞助面板需要一个活着的控制器来撑住它的 view */
static NSMutableArray *gJBSSponsorHolder;
/* 激活码输入框与错误提示 */
static UITextField *gJBSLicenseField;
static UILabel *gJBSLicenseError;

static void JBSCloseOverlay(void) {
    UIView *v = gJBSOverlay;
    gJBSOverlay = nil;
    if (!v) return;
    /* 淡出的这 0.15s 里遮罩还是一个 UIControl：不关掉交互，它会把点在
     * 新卡片上的第一下吃掉（还会顺着 target 把新卡片一起关掉）。 */
    v.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.15 animations:^{ v.alpha = 0; }
                     completion:^(BOOL finished) { [v removeFromSuperview]; }];
}

static UIWindow *JBSHostWindow(UIViewController *page) {
    UIWindow *w = page.view.window;
    if (!w) w = UIApplication.sharedApplication.keyWindow;
    if (!w) w = UIApplication.sharedApplication.windows.firstObject;
    return w;
}

/* 遮罩 + 居中卡片。返回卡片，宽度由 outWidth 带出。 */
static UIView *JBSCardBegin(UIViewController *page, CGFloat *outWidth) {
    UIWindow *w = JBSHostWindow(page);
    if (!w) return nil;
    JBSCloseOverlay();

    UIControl *mask = [[UIControl alloc] initWithFrame:w.bounds];
    mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    /* 用 block 直接调到全局函数：不依赖 controller 实例还活着。
     * 有些机器上设置页会被 Preferences 重新实例化，旧的 target 就点不动了。 */
    [mask addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        JBSCloseOverlay();
    }] forControlEvents:UIControlEventTouchUpInside];
    gJBSOverlay = mask;
    [w addSubview:mask];

    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 16;
    card.clipsToBounds = YES;
    [mask addSubview:card];

    CGFloat cw = MIN(320.0, w.bounds.size.width - 56.0);
    if (outWidth) *outWidth = cw;
    return card;
}

static void JBSCardFinish(UIView *card, CGFloat height) {
    UIView *mask = card.superview;
    if (!mask) return;
    card.frame = CGRectMake((mask.bounds.size.width - card.bounds.size.width) / 2,
                            (mask.bounds.size.height - height) / 2,
                            card.bounds.size.width, height);
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                          | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    mask.alpha = 0;
    [UIView animateWithDuration:0.18 animations:^{ mask.alpha = 1; }];
}

static CGFloat JBSLabelHeight(NSString *text, CGFloat width, UIFont *font) {
    CGRect r = [text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                  options:NSStringDrawingUsesLineFragmentOrigin
                               attributes:@{NSFontAttributeName: font}
                                  context:nil];
    return ceil(r.size.height);
}

/* 一个标题 + 一段正文 + 一到两个按钮的卡片。onTap 收到按钮序号。 */
static void JBSShowCard(UIViewController *page, NSString *title, NSString *body,
                        NSArray<NSString *> *buttons, void (^onTap)(NSInteger index)) {
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(page, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);   /* 先占住宽度，高度最后算 */

    CGFloat pad = 20, inner = cw - pad * 2, y = pad;

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 22)];
    t.text = title;
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 22 + 12;

    UILabel *b = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 0)];
    b.text = body;
    b.font = [UIFont systemFontOfSize:14];
    b.textColor = UIColor.labelColor;
    b.numberOfLines = 0;
    CGFloat bh = JBSLabelHeight(body, inner, b.font);
    /* 长文案（比如使用说明）不能把按钮顶出屏幕：正文高度按可用高度封顶，
     * 超出的部分省略。按钮永远留在屏内，点得到。 */
    UIView *hostMask = card.superview;
    if (hostMask) {
        CGFloat maxH = hostMask.bounds.size.height - 80.0;
        if (y + bh + 18 + 46 > maxH) bh = MAX(60.0, maxH - y - 18 - 46);
    }
    b.frame = CGRectMake(pad, y, inner, bh);
    [card addSubview:b];
    y += bh + 18;

    CGFloat btnH = 46;
    CGFloat total = y + btnH;
    if (buttons.count) {
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y, cw, 0.5)];
        line.backgroundColor = UIColor.separatorColor;
        [card addSubview:line];
        CGFloat bw = cw / (CGFloat)buttons.count;
        for (NSUInteger i = 0; i < buttons.count; i++) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
            btn.frame = CGRectMake(bw * i, y, bw, btnH);
            btn.tag = (NSInteger)i;
            [btn setTitle:buttons[i] forState:UIControlStateNormal];
            btn.titleLabel.font = [UIFont systemFontOfSize:16];
            btn.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            __weak UIView *weakCard = card;
            [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
                (void)weakCard;
                JBSCloseOverlay();
                if (onTap) onTap((NSInteger)btn.tag);
            }] forControlEvents:UIControlEventTouchUpInside];
            [card addSubview:btn];
            if (i) {
                UIView *v = [[UIView alloc] initWithFrame:CGRectMake(bw * i, y + 8, 0.5, btnH - 16)];
                v.backgroundColor = UIColor.separatorColor;
                [card addSubview:v];
            }
        }
    }
    JBSCardFinish(card, total);
}

/* 带输入框的卡片（用来编辑"隐藏短柄的应用"这类逗号分隔列表）。
 * 键盘弹起时卡片仍居中，竖屏下不会被挡；横屏会往上顶一点。 */
static void JBSShowInput(UIViewController *page, NSString *title, NSString *body,
                         NSString *initial, NSString *placeholder,
                         void (^onSave)(NSString *text)) {
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(page, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);

    CGFloat pad = 20, inner = cw - pad * 2, y = pad;

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 22)];
    t.text = title;
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 22 + 8;

    UILabel *b = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 0)];
    b.text = body;
    b.font = [UIFont systemFontOfSize:12];
    b.textColor = UIColor.secondaryLabelColor;
    b.numberOfLines = 0;
    CGFloat bh = JBSLabelHeight(body, inner, b.font);
    b.frame = CGRectMake(pad, y, inner, bh);
    [card addSubview:b];
    y += bh + 12;

    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(pad, y, inner, 38)];
    tf.text = initial ?: @"";
    tf.placeholder = placeholder;
    tf.borderStyle = UITextBorderStyleRoundedRect;
    tf.font = [UIFont systemFontOfSize:14];
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.spellCheckingType = UITextSpellCheckingTypeNo;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.returnKeyType = UIReturnKeyDone;
    [card addSubview:tf];
    y += 38 + 14;

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y, cw, 0.5)];
    line.backgroundColor = UIColor.separatorColor;
    [card addSubview:line];

    CGFloat btnH = 46;
    NSArray<NSString *> *titles = @[@"取消", @"保存"];
    CGFloat bw = cw / 2.0;
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.frame = CGRectMake(bw * i, y, bw, btnH);
        [btn setTitle:titles[i] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:16];
        if (i == 1) [btn setTitleColor:UIColor.linkColor forState:UIControlStateNormal];
        [btn addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            NSString *text = tf.text ?: @"";
            JBSCloseOverlay();
            if (i == 1 && onSave) onSave(text);
        }] forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:btn];
        if (i) {
            UIView *v = [[UIView alloc] initWithFrame:CGRectMake(bw, y + 8, 0.5, btnH - 16)];
            v.backgroundColor = UIColor.separatorColor;
            [card addSubview:v];
        }
    }
    JBSCardFinish(card, y + btnH);
}

#pragma mark - 应用选择器（隐藏短柄的应用）

/* 列出用户自己装的 App。Preferences 是系统进程，能直接用 LaunchServices 枚举；
 * 只取 applicationType == User 的，系统/隐藏应用不该出现在这个名单里。 */
/* userOnly=YES 只列用户装的应用（隐藏短柄用那份）；
 * NO 时连系统应用一起列，自定义槽要能选到「设置」「时钟」这些。 */
static NSArray<NSDictionary *> *JBSInstalledApps(BOOL userOnly) {
    Class cls = objc_getClass("LSApplicationWorkspace");
    if (!cls) {
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
               RTLD_LAZY);
        cls = objc_getClass("LSApplicationWorkspace");
    }
    if (!cls) return @[];
    SEL def = NSSelectorFromString(@"defaultWorkspace");
    if (![cls respondsToSelector:def]) return @[];
    id ws = ((id (*)(id, SEL))objc_msgSend)((id)cls, def);
    if (!ws) return @[];
    SEL all = NSSelectorFromString(@"allInstalledApplications");
    if (![ws respondsToSelector:all]) return @[];
    id raw = ((id (*)(id, SEL))objc_msgSend)(ws, all);
    if (![raw isKindOfClass:NSArray.class]) return @[];

    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (id p in (NSArray *)raw) {
        NSString *bid = nil, *name = nil, *type = nil;
        @try { bid = [p valueForKey:@"bundleIdentifier"]; } @catch (id e) { }
        @try { name = [p valueForKey:@"localizedName"]; } @catch (id e) { }
        @try { type = [p valueForKey:@"applicationType"]; } @catch (id e) { }
        if (![bid isKindOfClass:NSString.class] || !bid.length) continue;
        if (userOnly && [type isKindOfClass:NSString.class] && ![type isEqualToString:@"User"]) continue;
        if ([bid hasSuffix:@".prefs"]) continue;
        if (![name isKindOfClass:NSString.class] || !name.length) name = bid;
        [out addObject:@{@"bid": bid, @"name": name}];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [(NSString *)a[@"name"] localizedStandardCompare:(NSString *)b[@"name"]];
    }];
    JBSPrefsLog(@"应用列表：%lu 个%@应用", (unsigned long)out.count, userOnly ? @"用户" : @"（含系统）");
    return out;
}

static NSArray<NSDictionary *> *JBSInstalledUserApps(void) { return JBSInstalledApps(YES); }
static NSArray<NSDictionary *> *JBSInstalledAllApps(void) { return JBSInstalledApps(NO); }

/* 选应用浮层：自绘卡片 + 表格 + 搜索。Preferences 里 presentViewController 不显示，
 * 所以整块直接挂到宿主窗口上（和日志、赞助面板同一套做法）。 */
@interface JBSAppPickerController : UIViewController <UITableViewDataSource, UITableViewDelegate,
                                                     UITextFieldDelegate>
@property(nonatomic, strong) NSArray<NSDictionary *> *apps;
@property(nonatomic, strong) NSArray<NSDictionary *> *shown;
@property(nonatomic, strong) NSMutableSet<NSString *> *selected;
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) UITextField *search;
@property(nonatomic, strong) UIButton *saveButton;
@property(nonatomic, copy, nullable) void (^onDone)(NSSet<NSString *> *);
@end

static JBSAppPickerController *gJBSAppPicker;   /* 静态持有，避免被提前释放 */

@implementation JBSAppPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    UIControl *mask = [[UIControl alloc] initWithFrame:self.view.bounds];
    mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    [mask addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:mask];

    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat cw = MIN(340.0, w - 32.0);
    /* 放上半屏：键盘弹起后表格最后几行仍然看得见 */
    CGFloat ch = MIN(560.0, h - 64.0 - 300.0);
    if (ch < 320.0) ch = MIN(320.0, h - 80.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((w - cw) / 2,
                                                            MAX(48.0, 56.0),
                                                            cw, ch)];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 20;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [self.view addSubview:card];

    CGFloat pad = 16;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, 14, cw - pad * 2, 22)];
    title.text = @"隐藏短柄的应用";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(pad, 38, cw - pad * 2, 16)];
    hint.text = @"选中的应用在前台时，短柄自动收起";
    hint.font = [UIFont systemFontOfSize:11.5];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    [card addSubview:hint];

    self.search = [[UITextField alloc] initWithFrame:CGRectMake(pad, 58, cw - pad * 2, 34)];
    self.search.placeholder = @"搜索应用名或 Bundle ID";
    self.search.font = [UIFont systemFontOfSize:14];
    self.search.borderStyle = UITextBorderStyleRoundedRect;
    self.search.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.search.autocorrectionType = UITextAutocorrectionTypeNo;
    self.search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.search.returnKeyType = UIReturnKeyDone;
    self.search.delegate = self;
    [self.search addTarget:self action:@selector(searchChanged)
          forControlEvents:UIControlEventEditingChanged];
    [card addSubview:self.search];

    CGFloat btnH = 46;
    CGFloat tableY = 100;
    self.table = [[UITableView alloc] initWithFrame:CGRectMake(0, tableY, cw, ch - tableY - btnH)
                                              style:UITableViewStylePlain];
    self.table.backgroundColor = UIColor.clearColor;
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.rowHeight = 50;
    self.table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.table.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    [card addSubview:self.table];

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, ch - btnH, cw, 0.5)];
    line.backgroundColor = UIColor.separatorColor;
    [card addSubview:line];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(0, ch - btnH, cw / 2, btnH);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:16];
    [cancel addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cancel];

    self.saveButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.saveButton.frame = CGRectMake(cw / 2, ch - btnH, cw / 2, btnH);
    self.saveButton.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [self.saveButton addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:self.saveButton];

    UIView *vline = [[UIView alloc] initWithFrame:CGRectMake(cw / 2, ch - btnH + 8, 0.5, btnH - 16)];
    vline.backgroundColor = UIColor.separatorColor;
    [card addSubview:vline];

    [self refreshButton];
    [self.table reloadData];
}

- (void)refreshButton {
    NSUInteger n = self.selected.count;
    [self.saveButton setTitle:n ? [NSString stringWithFormat:@"保存（%lu）", (unsigned long)n]
                               : @"保存"
                         forState:UIControlStateNormal];
}

- (void)searchChanged {
    NSString *q = [self.search.text stringByTrimmingCharactersInSet:
                   NSCharacterSet.whitespaceCharacterSet];
    if (!q.length) {
        self.shown = self.apps;
    } else {
        NSMutableArray *out = [NSMutableArray array];
        for (NSDictionary *a in self.apps) {
            NSString *name = a[@"name"], *bid = a[@"bid"];
            if ([name rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound ||
                [bid rangeOfString:q options:NSCaseInsensitiveSearch].location != NSNotFound) {
                [out addObject:a];
            }
        }
        self.shown = out;
    }
    [self.table reloadData];
}

- (BOOL)textFieldShouldReturn:(UITextField *)tf {
    [tf resignFirstResponder];
    return YES;
}

#pragma mark 表格

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.shown.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *reuse = @"jbs_pick_app";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:reuse];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:reuse];
        cell.textLabel.font = [UIFont systemFontOfSize:15.5];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11];
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        cell.backgroundColor = UIColor.clearColor;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    NSDictionary *a = self.shown[(NSUInteger)ip.row];
    cell.textLabel.text = a[@"name"];
    cell.detailTextLabel.text = a[@"bid"];
    BOOL on = [self.selected containsObject:a[@"bid"]];
    cell.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = UIColor.linkColor;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *a = self.shown[(NSUInteger)ip.row];
    NSString *bid = a[@"bid"];
    if ([self.selected containsObject:bid]) [self.selected removeObject:bid];
    else [self.selected addObject:bid];
    [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
    [self refreshButton];
}

#pragma mark 动作

- (void)save {
    NSSet *snapshot = [self.selected copy];
    void (^cb)(NSSet<NSString *> *) = self.onDone;
    [self close];
    if (cb) cb(snapshot);
}

/* 主控制器的入口类名和 bundle 里真实类名不完全一致时，Preferences 会拿
 * "bundle 里的控制器"来当入口——多出一个控制器就会被挑错。
 * 这里把认不出的消息挡掉，宁可空白也别让设置页闪退。 */
- (void)doesNotRecognizeSelector:(SEL)aSelector {
    JBSPrefsLog(@"选择器忽略未实现的方法 -%@", NSStringFromSelector(aSelector));
}

- (instancetype)initForContentSize:(CGSize)size {
    return [self init];
}

- (void)close {
    [self.search resignFirstResponder];
    [self.view removeFromSuperview];
    [self removeFromParentViewController];
    gJBSAppPicker = nil;
}

@end

/* 打开选择器。枚举不到应用时返回 NO，调用方回落到手填卡片。 */
static BOOL JBSShowAppPicker(UIViewController *page, NSArray<NSDictionary *> *apps,
                             NSSet<NSString *> *selected,
                             void (^onDone)(NSSet<NSString *> *)) {
    if (!apps.count) return NO;
    UIWindow *w = JBSHostWindow(page);
    if (!w) return NO;
    JBSCloseOverlay();

    JBSAppPickerController *picker = [JBSAppPickerController new];
    picker.apps = apps;
    picker.shown = apps;
    picker.selected = [NSMutableSet setWithSet:selected];
    picker.onDone = onDone;
    picker.view.frame = w.bounds;
    picker.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gJBSAppPicker = picker;
    [w addSubview:picker.view];

    picker.view.alpha = 0;
    [UIView animateWithDuration:0.18 animations:^{ picker.view.alpha = 1; }];
    return YES;
}

#pragma mark - 面板按钮顺序

/* 面板里能出现的动作（和 JBSActions 的 identifier 一一对应）。
 * 顺序编辑只改这个列表的先后，启用与否仍由各自动作开关控制。 */
static NSArray<NSDictionary *> *JBSActionCatalog(void) {
    /* 顺序和运行时的 JBSDefaultQuickActions 一一对应：新增动作必须在这里补一行，
     * 否则设置页排不到它（会掉到末尾），用户会以为"少了一项"。 */
    return @[
        @{@"id": @"volume", @"name": @"音量滑条", @"key": @"ActionVolume", @"sym": @"speaker.wave.2.fill"},
        @{@"id": @"brightness", @"name": @"亮度滑条", @"key": @"ActionBrightness",
          @"sym": @"sun.max.fill"},
        @{@"id": @"scan", @"name": @"扫一扫", @"key": @"ActionScan", @"sym": @"qrcode.viewfinder"},
        @{@"id": @"pay", @"name": @"付款码", @"key": @"ActionPay", @"sym": @"creditcard.fill"},
        @{@"id": @"myqr", @"name": @"收款码", @"key": @"ActionMyQR", @"sym": @"qrcode"},
        @{@"id": @"transit", @"name": @"乘车码", @"key": @"ActionTransit", @"sym": @"tram.fill"},
        @{@"id": @"clipboard", @"name": @"剪贴板", @"key": @"ActionClipboard",
          @"sym": @"doc.on.clipboard"},
        @{@"id": @"screenshot", @"name": @"截屏", @"key": @"ActionScreenshot",
          @"sym": @"camera.viewfinder"},
        @{@"id": @"longshot", @"name": @"长截图", @"key": @"ActionLongShot", @"sym": @"scroll"},
        @{@"id": @"torch", @"name": @"手电", @"key": @"ActionTorch", @"sym": @"flashlight.on.fill"},
        @{@"id": @"record", @"name": @"录屏", @"key": @"ActionRecord", @"sym": @"record.circle"},
        @{@"id": @"mute", @"name": @"静音", @"key": @"ActionMute", @"sym": @"bell.slash.fill"},
        @{@"id": @"respring", @"name": @"注销", @"key": @"ActionRespring",
          @"sym": @"arrow.triangle.2.circlepath"},
        @{@"id": @"custom1", @"name": @"自定义一", @"key": @"ActionCustom1", @"sym": @"star.circle.fill"},
        @{@"id": @"custom2", @"name": @"自定义二", @"key": @"ActionCustom2", @"sym": @"star.circle.fill"},
        @{@"id": @"custom3", @"name": @"自定义三", @"key": @"ActionCustom3", @"sym": @"star.circle.fill"},
        @{@"id": @"custom4", @"name": @"自定义四", @"key": @"ActionCustom4", @"sym": @"star.circle.fill"},
        @{@"id": @"custom5", @"name": @"自定义五", @"key": @"ActionCustom5", @"sym": @"star.circle.fill"},
    ];
}

/* 当前顺序：ActionOrder 里有的按它排，没提到的接在后面。 */
static NSMutableArray<NSDictionary *> *JBSOrderRowsFromPrefs(void) {
    NSArray<NSDictionary *> *cat = JBSActionCatalog();
    NSMutableArray<NSDictionary *> *rows = [NSMutableArray array];
    id v = JBSPrefValue(@"ActionOrder", nil);
    NSString *order = [v isKindOfClass:NSString.class] ? v : @"";
    if (order.length) {
        for (NSString *raw in [order componentsSeparatedByString:@","]) {
            NSString *t = [raw stringByTrimmingCharactersInSet:
                           NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!t.length) continue;
            for (NSDictionary *d in cat) {
                if ([d[@"id"] isEqualToString:t] && ![rows containsObject:d]) [rows addObject:d];
            }
        }
    }
    for (NSDictionary *d in cat) if (![rows containsObject:d]) [rows addObject:d];
    return rows;
}

@interface JBSOrderPickerController : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *rows;
@property(nonatomic, strong) UITableView *table;
@property(nonatomic, strong) UILabel *perPageLabel;
@property(nonatomic, copy, nullable) void (^onDone)(NSArray<NSString *> *);
@end

static JBSOrderPickerController *gJBSOrderPicker;

@implementation JBSOrderPickerController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    UIControl *mask = [[UIControl alloc] initWithFrame:self.view.bounds];
    mask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    mask.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    [mask addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:mask];

    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat cw = MIN(340.0, w - 32.0);
    CGFloat ch = MIN(560.0, h - 64.0 - 260.0);
    if (ch < 340.0) ch = MIN(340.0, h - 80.0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((w - cw) / 2, MAX(48.0, 60.0), cw, ch)];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 20;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [self.view addSubview:card];

    CGFloat pad = 16;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(pad, 14, cw - pad * 2, 22)];
    title.text = @"面板按钮顺序";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(pad, 38, cw - pad * 2, 16)];
    hint.text = @"按住右侧 ≡ 上下拖动排序，面板就按这个顺序排";
    hint.font = [UIFont systemFontOfSize:11.5];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    [card addSubview:hint];

    /* 每页行数已挪到设置页独立分组「面板分页」，这里只管排序。
     * 留一行小字告诉用户去哪儿改，免得以为调不了。 */
    UILabel *perPageLabel = [[UILabel alloc] initWithFrame:CGRectMake(pad, 58, cw - pad * 2, 16)];
    perPageLabel.text = [NSString stringWithFormat:@"每页 %ld 行（在设置页「面板分页」改）",
                         (long)JBSPanelPerPage()];
    perPageLabel.font = [UIFont systemFontOfSize:11.5];
    perPageLabel.textColor = UIColor.secondaryLabelColor;
    perPageLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:perPageLabel];
    self.perPageLabel = perPageLabel;

    CGFloat btnH = 46;
    self.table = [[UITableView alloc] initWithFrame:CGRectMake(0, 82, cw, ch - 82 - btnH)
                                              style:UITableViewStylePlain];
    self.table.backgroundColor = UIColor.clearColor;
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.rowHeight = 52;
    self.table.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
    /* 常开编辑模式：系统给每行右边一个 ≡ 把手，按住就能拖。
     * 之前用 ↑ ↓ 点按是因为怕拖拽不稳，现在需求就是"自己拖放"，
     * 走 table 自己的 reorder，不依赖 drag&drop API，在这个宿主里最稳。 */
    self.table.editing = YES;
    self.table.allowsSelectionDuringEditing = NO;
    [card addSubview:self.table];

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, ch - btnH, cw, 0.5)];
    line.backgroundColor = UIColor.separatorColor;
    [card addSubview:line];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(0, ch - btnH, cw / 2, btnH);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:16];
    [cancel addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cancel];

    UIButton *save = [UIButton buttonWithType:UIButtonTypeSystem];
    save.frame = CGRectMake(cw / 2, ch - btnH, cw / 2, btnH);
    [save setTitle:@"保存" forState:UIControlStateNormal];
    save.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [save addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:save];

    UIView *vline = [[UIView alloc] initWithFrame:CGRectMake(cw / 2, ch - btnH + 8, 0.5, btnH - 16)];
    vline.backgroundColor = UIColor.separatorColor;
    [card addSubview:vline];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *reuse = @"jbs_order_row";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:reuse];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:reuse];
        cell.textLabel.font = [UIFont systemFontOfSize:16];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11];
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        cell.backgroundColor = UIColor.clearColor;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    NSDictionary *d = self.rows[(NSUInteger)ip.row];
    cell.textLabel.text = d[@"name"];
    BOOL on = JBSPanelPrefBool(d[@"key"], YES);
    NSInteger per = JBSPanelPerPage();
    NSInteger page = (NSInteger)ip.row / MAX(per, (NSInteger)1) + 1;
    NSString *state = on ? @"显示中" : @"已关闭";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"第 %ld 页 · %@", (long)page, state];
    /* 每页第一行加一条淡分隔，拖完能立刻看出分页边界落在哪 */
    if (ip.row > 0 && (NSInteger)ip.row % MAX(per, (NSInteger)1) == 0) {
        cell.detailTextLabel.text = [NSString stringWithFormat:@"—— 第 %ld 页 ——  %@",
                                     (long)page, state];
    }

    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:15
                                                        weight:UIImageSymbolWeightSemibold];
    UIImage *sym = [UIImage systemImageNamed:d[@"sym"] withConfiguration:cfg];
    cell.imageView.image = sym ? [sym imageWithTintColor:JBSPanelAccent()
                                           renderingMode:UIImageRenderingModeAlwaysOriginal] : nil;

    return cell;
}

/* 系统在拖动完成后调这里：把内存里的顺序跟着换，保存时直接拼 CSV。 */
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip {
    return YES;
}

- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from
       toIndexPath:(NSIndexPath *)to {
    if (from.row >= (NSInteger)self.rows.count || to.row >= (NSInteger)self.rows.count) return;
    NSDictionary *d = self.rows[(NSUInteger)from.row];
    [self.rows removeObjectAtIndex:(NSUInteger)from.row];
    [self.rows insertObject:d atIndex:(NSUInteger)to.row];
    /* 页码要跟着重排，但别在系统 move 动画中间 reloadData（会把拖动状态弄乱），
     * 等动画收尾再刷一次。 */
    __weak UITableView *weakTable = tv;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakTable reloadData];
    });
    JBSPrefsLog(@"排序面板：第 %ld 行 -> 第 %ld 行", (long)from.row, (long)to.row);
}

- (void)save {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (NSDictionary *d in self.rows) [ids addObject:d[@"id"]];
    NSString *joined = [ids componentsJoinedByString:@","];
    CFPreferencesSetAppValue(CFSTR("ActionOrder"),
                             (__bridge CFPropertyListRef)(joined.length ? joined : nil),
                             (__bridge CFStringRef)kDomain);
    /* 每页行数在设置页独立分组「面板分页」里改，这里不再写它——
     * 写的话会把用户刚调好的值覆盖回 6。 */
    JBSPostChanged();
    JBSPrefsLog(@"面板按钮顺序 = %@", joined);
    void (^cb)(NSArray<NSString *> *) = self.onDone;
    [self close];
    if (cb) cb(ids);
}

- (void)close {
    [self.view removeFromSuperview];
    [self removeFromParentViewController];
    gJBSOrderPicker = nil;
}

@end

static BOOL JBSShowOrderPicker(UIViewController *page, NSArray<NSString *> *selected,
                               void (^onDone)(NSArray<NSString *> *)) {
    UIWindow *w = JBSHostWindow(page);
    if (!w) return NO;
    JBSCloseOverlay();

    JBSOrderPickerController *picker = [JBSOrderPickerController new];
    picker.rows = JBSOrderRowsFromPrefs();
    JBSPrefsLog(@"排序面板：打开 %lu 项", (unsigned long)picker.rows.count);
    picker.onDone = onDone;
    picker.view.frame = w.bounds;
    picker.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gJBSOrderPicker = picker;
    [w addSubview:picker.view];

    picker.view.alpha = 0;
    [UIView animateWithDuration:0.18 animations:^{ picker.view.alpha = 1; }];
    (void)selected;
    return YES;
}

/* 整页文字（运行日志）。白底不透明，顶部一行标题和关闭。 */
/* 读日志尾巴：整文件一次性按 UTF-8 解，只要文件里混进一个半截字节
 * （异步写队列被杀在半行、某条参数带乱码）整份就解不出来，界面就报
 * "还没有日志"——文件明明 295KB。所以按 0x0A 逐行切、逐行解，
 * 坏行丢掉，好行照显。 */
static NSString *JBSReadLogTail(NSString *path, NSUInteger cap, NSInteger maxLines) {
    NSData *data = [NSData dataWithContentsOfFile:path options:0 error:NULL];
    if (!data.length) return nil;
    if (data.length > cap) {
        NSUInteger start = data.length - cap;
        const uint8_t *b = data.bytes;
        while (start < data.length && b[start] != '\n') start++;   /* 对齐到行首 */
        data = [data subdataWithRange:NSMakeRange(start, data.length - start)];
    }
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    const uint8_t *b = data.bytes;
    NSUInteger begin = 0;
    for (NSUInteger i = 0; i <= data.length; i++) {
        if (i == data.length || b[i] == '\n') {
            if (i > begin) {
                NSData *seg = [data subdataWithRange:NSMakeRange(begin, i - begin)];
                NSString *line = [[NSString alloc] initWithData:seg encoding:NSUTF8StringEncoding];
                if (!line) line = [[NSString alloc] initWithData:seg
                                                        encoding:NSUTF16LittleEndianStringEncoding];
                if (!line) line = [[NSString alloc] initWithData:seg
                                                        encoding:NSISOLatin1StringEncoding];
                if (line.length) [lines addObject:line];
            }
            begin = i + 1;
        }
    }
    if (!lines.count) return nil;
    if (maxLines > 0 && lines.count > (NSUInteger)maxLines) {
        NSUInteger from = lines.count - (NSUInteger)maxLines;
        return [[lines subarrayWithRange:NSMakeRange(from, (NSUInteger)maxLines)]
                componentsJoinedByString:@"\n"];
    }
    return [lines componentsJoinedByString:@"\n"];
}

static void JBSShowText(UIViewController *page, NSString *title, NSString *text) {
    UIWindow *w = JBSHostWindow(page);
    if (!w) return;
    JBSCloseOverlay();

    UIControl *page0 = [[UIControl alloc] initWithFrame:w.bounds];
    page0.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    page0.backgroundColor = UIColor.systemBackgroundColor;
    [page0 addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        JBSCloseOverlay();
    }] forControlEvents:UIControlEventTouchUpInside];
    gJBSOverlay = page0;
    [w addSubview:page0];

    CGFloat top = 0;
    if (@available(iOS 11.0, *)) top = w.safeAreaInsets.top;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w.bounds.size.width, top + 44)];
    bar.backgroundColor = UIColor.secondarySystemBackgroundColor;
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [page0 addSubview:bar];

    /* 左边留出"复制"，右边留给"关闭" */
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(72, top, w.bounds.size.width - 144, 44)];
    t.text = title;
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:t];

    UIButton *copy = [UIButton buttonWithType:UIButtonTypeSystem];
    copy.frame = CGRectMake(8, top, 64, 44);
    [copy setTitle:@"复制" forState:UIControlStateNormal];
    __weak UIButton *weakCopy = copy;
    [copy addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        UIPasteboard.generalPasteboard.string = text ?: @"";
        [weakCopy setTitle:@"已复制" forState:UIControlStateNormal];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakCopy setTitle:@"复制" forState:UIControlStateNormal];
        });
    }] forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:copy];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(w.bounds.size.width - 68, top, 60, 44);
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    [close addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        JBSCloseOverlay();
    }] forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:close];

    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(10, top + 48,
                                                                  w.bounds.size.width - 20,
                                                                  w.bounds.size.height - top - 48)];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.alwaysBounceVertical = YES;
    tv.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    tv.text = text;
    [page0 addSubview:tv];
    /* 日志要看的是最后几行，直接滚到底 */
    [tv scrollRangeToVisible:NSMakeRange(text.length ? text.length - 1 : 0, 1)];
}

static void message(UIViewController *page, NSString *text) {
    JBSShowCard(page, @"季伯快捷", text, @[@"好"], nil);
}

/* ---- 激活卡的两个动作 ----
 * 1.3.33：群友日志里每次点"输入激活码"之后都会跟一条
 * `[prefs] 控制器 -initForContentSize`，也就是设置页在那台机器上会被
 * Preferences 重新建一遍，旧的控制器实例被释放。遮罩和卡片挂在 window 上
 * 不会跟着走，但按钮的 target 指向的是旧实例 —— 点下去要么没反应要么
 * 直接丢事件，表现正是"点解锁没反应、取消也取消不了"。
 * 所以这两个动作改成 C 函数：只碰全局遮罩和全局函数，不依赖 self 存活。 */
static void JBSLicenseCancelNow(void) {
    JBSPrefsLog(@"激活：点击取消");
    UITextField *field = gJBSLicenseField;
    gJBSLicenseField = nil;
    gJBSLicenseError = nil;
    if (field) [field resignFirstResponder];
    JBSCloseOverlay();
}

static void JBSLicenseConfirmNow(UIViewController *page, UIButton *ok) {
    JBSPrefsLog(@"激活：点击解锁");
    if (ok) {
        ok.enabled = NO;
        [ok setTitle:@"校验中…" forState:UIControlStateNormal];
    }
    UITextField *field = gJBSLicenseField;
    NSString *code = field.text ?: @"";
    BOOL pass = JBSLicenseCheckCode(code);
    JBSPrefsLog(@"激活：校验 码=%@ 结果=%@", code, pass ? @"通过" : @"不通过");

    if (!pass) {
        gJBSLicenseError.hidden = NO;
        gJBSLicenseError.text = code.length ? @"激活码无效，请核对后重试。"
                                            : @"请先输入激活码。";
        field.layer.borderColor = UIColor.systemRedColor.CGColor;
        UINotificationFeedbackGenerator *fb = [UINotificationFeedbackGenerator new];
        [fb notificationOccurred:UINotificationFeedbackTypeError];
        if (ok) {
            ok.enabled = YES;
            [ok setTitle:@"解锁" forState:UIControlStateNormal];
        }
        return;
    }

    gJBSLicenseField = nil;
    JBSLicenseSetUnlocked(YES);
    if (field) [field resignFirstResponder];
    /* 不管 controller 还在不在，遮罩一定要拆掉 —— 用户至少能继续用设置页 */
    JBSCloseOverlay();
    gJBSLicenseError = nil;
    JBSPrefsLog(@"激活：已写入授权并拆除卡片");
    if (page) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            message(page, @"解锁成功！注销桌面（respring）后全部功能生效。");
        });
    }
}

static NSInteger JBSIntPref(NSString *key, NSInteger fallback);
static NSDictionary *JBSCycleTable(void);
static NSDictionary *JBSSliderSpec(NSString *action);
static NSString *JBSHandleStyleName(NSInteger v);

@implementation JBSQuickPrefsController

/* ------------------------------------------------------------------
 * 这张设置页不再交给 PSListController 的表格。
 *
 * 1.0.9~1.1.1 一路卡在同一个坑：能进页面、日志显示 specifier 加载了
 * 29/32 条，但只要"用过一次功能"整页就变空白，退出重进才恢复。
 * 触发点都是任何一次表格刷新（reloadSpecifier / setSpecifiers），
 * 说明这台机器上预装的「季伯归类」等 hook 会打乱 PSListController
 * 私有的 specifier 存储。
 *
 * 所以索性不要它那套：loadView 自己建 UITableView，数据源就是
 * Root.plist 的 items（保持一份数据），点击自己分发。整页没有任何
 * 依赖 PSListController 内部状态的地方，空白问题从根上消失。
 * ------------------------------------------------------------------ */

/* 类里不放 ivar（父类只有编译期桩，见 experience/
 * prefs-no-ivars-with-stubbed-superclass.md），数据放静态变量。 */
static NSArray *gJBSSections;
static UITableView *gJBSTable;

static void JBSBuildSections(void) {
    NSMutableArray *out = [NSMutableArray array];
    NSBundle *b = panelBundle();
    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:
                          [b pathForResource:@"Root" ofType:@"plist"]];
    NSArray *items = root[@"items"];
    JBSPrefsLog(@"自绘面板读 Root.plist：%lu 条", (unsigned long)items.count);

    NSMutableDictionary *cur = nil;
    for (NSDictionary *it in items) {
        if (![it isKindOfClass:NSDictionary.class]) continue;
        NSString *cell = it[@"cell"];
        if ([cell isEqualToString:@"PSGroupCell"]) {
            cur = [@{@"header": it[@"label"] ?: @"",
                     @"footer": it[@"footerText"] ?: @"",
                     @"rows": [NSMutableArray array]} mutableCopy];
            [out addObject:cur];
            continue;
        }
        if (!cur) {
            cur = [@{@"header": @"", @"footer": @"", @"rows": [NSMutableArray array]} mutableCopy];
            [out addObject:cur];
        }
        [(NSMutableArray *)cur[@"rows"] addObject:it];
    }
    gJBSSections = out;
}

- (void)jbsDismissOverlay {
    JBSCloseOverlay();
}

/* Preferences 在 push 通用 detail 类时可能顺手塞 specifier / parent，
 * 父类换了以后这些消息会落空，留空实现接住，别让它崩。 */
- (void)setSpecifier:(id)sp {}
- (id)specifier { return nil; }
- (void)setParentController:(id)c {}
- (id)parentController { return nil; }
- (void)setRootController:(id)c {}
- (id)rootController { return nil; }

- (void)doesNotRecognizeSelector:(SEL)aSelector {
    JBSPrefsLog(@"忽略未实现的方法 -%@", NSStringFromSelector(aSelector));
}

- (instancetype)init {
    if ((self = [super init])) {
        if (!gJBSSponsorHolder) gJBSSponsorHolder = [NSMutableArray array];
        JBSPrefsLog(@"控制器 -init");
    }
    return self;
}

- (instancetype)initForContentSize:(CGSize)size {
    if ((self = [super init])) {
        if (!gJBSSponsorHolder) gJBSSponsorHolder = [NSMutableArray array];
        JBSPrefsLog(@"控制器 -initForContentSize");
    }
    return self;
}

- (void)loadView {
    UITableView *tv = [[UITableView alloc] initWithFrame:UIScreen.mainScreen.bounds
                                                   style:UITableViewStyleInsetGrouped];
    tv.dataSource = self;
    tv.delegate = self;
    tv.backgroundColor = UIColor.systemGroupedBackgroundColor;
    tv.rowHeight = 52;
    /* 这三项必须自己给：PSListController 也实现了 estimatedHeight 系列，
     * 它会去查 _specifiers —— 而本控制器根本不装 specifier，
     * 真机打开设置页就是在这里 SIGSEGV（0x38 空指针）。 */
    tv.estimatedRowHeight = 0;
    tv.estimatedSectionHeaderHeight = 0;
    tv.estimatedSectionFooterHeight = 0;
    /* iOS 15+ 才有的分组上间距，拉开卡片之间的呼吸感 */
    SEL padSel = NSSelectorFromString(@"setSectionHeaderTopPadding:");
    if ([tv respondsToSelector:padSel]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(tv, padSel, 14.0);
    }
    gJBSTable = tv;
    self.view = tv;
    JBSPrefsLog(@"loadView：自绘表格已建");
}

- (void)viewDidLoad {
    /* 故意不调 [super viewDidLoad]：PSListController 会在这时去装载
     * 它自己那套 specifier，还会把 table 换成它自己的——正是要绕开的东西。
     * UIViewController 的 viewDidLoad 默认实现是空的，不调没有副作用。 */
    JBSBuildSections();
    if (!self.title.length) self.title = @"季伯快捷";
    if (gJBSTable) {
        gJBSTable.tableHeaderView = JBSHeaderViewFor(gJBSTable.bounds.size.width);
        gJBSTable.separatorInset = UIEdgeInsetsMake(0, 16, 0, 0);
    }
    JBSPrefsLog(@"自绘面板就绪：%lu 节", (unsigned long)gJBSSections.count);

    /* 更新内容：桌面侧不弹（会被短柄窗口吃掉点击），改成进设置页弹一次。
     * 延迟一点点，等表格和导航栏铺好，卡片才有地方挂。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self jbsAutoShowUpdateNotes];
    });

    /* 万一根目录没读到，宁可显示一行能点的错误，也不要给用户看白屏 ——
     * "空白页"这个现象已经折腾了好几轮，至少让它自己说出原因。 */
    if (gJBSSections.count == 0) {
        gJBSSections = @[@{@"header": @"", @"footer": @"",
                           @"rows": @[@{@"cell": @"PSButtonCell",
                                        @"label": @"配置没读到，点这里重试",
                                        @"action": @"reloadPanel"}]}];
        JBSPrefsLog(@"Root.plist 没读到，显示兜底行");
    }
}

/* 顶部主视觉：一张跟随短柄色渐变的卡片。
 * 以前这里是"图标 + 标题 + 三行灰字"，看着像说明书；
 * 现在压成一张卡，只留名称、版本 pill 和一行当前状态。
 * 纯 frame 布局 —— 这个宿主里 Auto Layout 不可靠。 */
static NSString *JBSSymbolForAction(NSString *action, NSString *key) {
    if (action.length) {
        NSDictionary *m = @{
            @"cycleHandleLength": @"arrow.left.and.right",
            @"handleLengthSlider": @"arrow.left.and.right",
            @"handleHotWidthSlider": @"hand.point.left.fill",
            @"rowHeightSlider": @"rectangle.compress.vertical",
            @"panelPerPageSlider": @"list.number",
            @"ballSizeSlider": @"circle.circle",
            @"pickHandleStyle": @"circle.dashed",
            @"pickHandleColor": @"paintpalette.fill",
            @"pickPanelTheme": @"square.grid.2x2.fill",
            @"pickCustom1App": @"square.grid.2x2",
            @"pickRespringMode": @"arrow.clockwise.circle",
            @"pickCustom2App": @"square.grid.2x2",
            @"pickCustom3App": @"square.grid.2x2",
            @"pickCustom4App": @"square.grid.2x2",
            @"pickCustom5App": @"square.grid.2x2",
            @"editHideApps": @"eye.slash",
            @"cycleItemDiameter": @"rectangle.compress.vertical",
            @"resetHandlePosition": @"arrow.counterclockwise",
            @"openNow": @"hand.tap.fill",
            @"showLog": @"doc.text.magnifyingglass",
            @"showUpdateNotes": @"sparkles",
            @"showGuide": @"book.fill",
            @"activateLicense": @"key.fill",
            @"showSponsor": @"heart.fill",
            @"joinQQGroup": @"person.2.fill",
            @"openAuthorRepo": @"shippingbox.fill",
            @"reloadPanel": @"arrow.clockwise",
        };
        NSString *s = m[action];
        if (s.length) return s;
    }
    NSDictionary *mk = @{
        @"Enabled": @"power",
        @"HandleEdgeRight": @"sidebar.right",
        @"ActionScan": @"qrcode.viewfinder",
        @"ActionPay": @"creditcard.fill",
        @"ActionTransit": @"tram.fill",
        @"ActionClipboard": @"doc.on.clipboard",
        @"ActionScreenshot": @"camera.viewfinder",
        @"ActionLongShot": @"scroll",
        @"ActionRegion": @"crop",
        @"ActionTorch": @"flashlight.on.fill",
        @"ActionLock": @"lock.fill",
        @"ActionMute": @"bell.slash.fill",
        @"ActionSettings": @"gearshape.fill",
    };
    NSString *s = key.length ? mk[key] : nil;
    return s.length ? s : @"circle.fill";
}

/* 短柄色当设置页的主色；深灰/白这两档太暗太浅，换成一档稳的蓝紫。 */
static UIColor *JBSPanelAccent(void) {
    NSInteger idx = JBSIntPref(@"HandleColorIndex", 0);
    if (idx == 0 || idx == 1) return [UIColor colorWithRed:0.36 green:0.42 blue:1.00 alpha:1.0];
    return JBSHandleColorSwatch(idx);
}

static UIView *JBSHeaderViewFor(CGFloat width) {
    CGFloat pad = 20.0;
    CGFloat cardW = width - pad * 2;
    CGFloat cardH = 118.0;
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, cardH + 46)];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(pad, 16, cardW, cardH)];
    card.layer.cornerRadius = 22;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [h addSubview:card];

    UIColor *accent = JBSPanelAccent();
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [accent getRed:&r green:&g blue:&b alpha:&a];
    UIColor *deep = [UIColor colorWithRed:r * 0.55 green:g * 0.55 blue:b * 0.62 alpha:1.0];

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.frame = card.bounds;
    grad.colors = @[(id)accent.CGColor, (id)deep.CGColor];
    grad.startPoint = CGPointMake(0.0, 0.0);
    grad.endPoint = CGPointMake(1.0, 1.0);
    [card.layer insertSublayer:grad atIndex:0];

    /* 一层斜向高光，避免大色块显得平 */
    UIView *sheen = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cardW, cardH * 0.55)];
    CAGradientLayer *sg = [CAGradientLayer layer];
    sg.frame = sheen.bounds;
    sg.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.22].CGColor,
                  (id)[UIColor colorWithWhite:1 alpha:0.0].CGColor];
    sg.startPoint = CGPointMake(0.5, 0.0);
    sg.endPoint = CGPointMake(0.5, 1.0);
    [sheen.layer addSublayer:sg];
    sheen.userInteractionEnabled = NO;
    [card addSubview:sheen];

    UIImage *icon = [UIImage imageNamed:@"JiboQuickIcon.png"
                               inBundle:panelBundle()
          compatibleWithTraitCollection:nil];
    UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(18, 20, 48, 48)];
    iv.image = icon;
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.layer.cornerRadius = 13;
    iv.clipsToBounds = YES;
    iv.layer.borderWidth = 0.7;
    iv.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    [card addSubview:iv];

    NSString *ver = [[NSBundle bundleForClass:NSClassFromString(@"JBSQuickPrefsController")]
                     objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (!ver.length) ver = @"1.3.84";

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(78, 22, cardW - 96, 24)];
    t.text = @"季伯快捷";
    t.font = [UIFont boldSystemFontOfSize:20];
    t.textColor = UIColor.whiteColor;
    [card addSubview:t];

    UIFont *pf = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    NSString *pv = [NSString stringWithFormat:@"v%@", ver];
    CGFloat pw = [pv sizeWithAttributes:@{NSFontAttributeName: pf}].width + 16;
    UILabel *pill = [[UILabel alloc] initWithFrame:CGRectMake(78, 48, pw, 19)];
    pill.text = pv;
    pill.font = pf;
    pill.textColor = UIColor.whiteColor;
    pill.textAlignment = NSTextAlignmentCenter;
    pill.backgroundColor = [UIColor colorWithWhite:1 alpha:0.20];
    pill.layer.cornerRadius = 9.5;
    pill.clipsToBounds = YES;
    [card addSubview:pill];

    BOOL on = JBSPanelPrefBool(@"Enabled", YES);
    BOOL right = JBSPanelPrefBool(@"HandleEdgeRight", YES);
    UILabel *state = [[UILabel alloc] initWithFrame:CGRectMake(78, 74, cardW - 96, 18)];
    state.text = [NSString stringWithFormat:@"%@ · 短柄在%@边缘",
                  on ? @"已启用" : @"已停用", right ? @"右" : @"左"];
    state.font = [UIFont systemFontOfSize:12];
    state.textColor = [UIColor colorWithWhite:1 alpha:0.82];
    [card addSubview:state];

    NSString *desc = @"点短柄弹出贴边面板，长按换边，上下拖动调位置。";
    UIFont *df = [UIFont systemFontOfSize:12.5];
    UILabel *d = [[UILabel alloc] initWithFrame:CGRectMake(pad, cardH + 26, width - pad * 2, 18)];
    d.text = desc;
    d.font = df;
    d.textColor = UIColor.secondaryLabelColor;
    [h addSubview:d];

    return h;
}

#pragma mark - 数据源

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *it = gJBSSections[(NSUInteger)ip.section][@"rows"][(NSUInteger)ip.row];
    if (JBSSliderSpec(it[@"action"])) return 92.0;
    return 52.0;
}

- (CGFloat)tableView:(UITableView *)tv estimatedHeightForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *it = gJBSSections[(NSUInteger)ip.section][@"rows"][(NSUInteger)ip.row];
    if (JBSSliderSpec(it[@"action"])) return 92.0;
    return 52.0;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return (NSInteger)gJBSSections.count;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[(NSArray *)gJBSSections[(NSUInteger)section][@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    NSString *h = gJBSSections[(NSUInteger)section][@"header"];
    return h.length ? h : nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    NSString *f = gJBSSections[(NSUInteger)section][@"footer"];
    return f.length ? f : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *it = gJBSSections[(NSUInteger)ip.section][@"rows"][(NSUInteger)ip.row];
    NSDictionary *sliderSpec = JBSSliderSpec(it[@"action"]);
    if (sliderSpec) return [self jbsSliderCellInTable:tv item:it spec:sliderSpec];
    BOOL isSwitch = [it[@"cell"] isEqualToString:@"PSSwitchCell"];
    BOOL isText = [it[@"cell"] isEqualToString:@"PSEditTextCell"];
    NSString *reuse = isSwitch ? @"jbs_switch" : (isText ? @"jbs_text" : @"jbs_button");
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:reuse];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                      reuseIdentifier:reuse];
        cell.textLabel.font = [UIFont systemFontOfSize:17];
    }

    cell.textLabel.text = it[@"label"];
    cell.textLabel.font = [UIFont systemFontOfSize:16.5];
    cell.textLabel.textColor = UIColor.labelColor;

    /* 每行左边一个 SF Symbol，颜色跟着短柄色走 —— 之前全是纯文字，
     * 一屏看下去分不出哪行是干什么的。 */
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:16
                                                        weight:UIImageSymbolWeightSemibold];
    UIImage *sym = [UIImage systemImageNamed:JBSSymbolForAction(it[@"action"], it[@"key"])
                           withConfiguration:cfg];
    if (sym) {
        cell.imageView.image = [sym imageWithTintColor:JBSPanelAccent()
                                         renderingMode:UIImageRenderingModeAlwaysOriginal];
        cell.imageView.contentMode = UIViewContentModeScaleAspectFit;
    } else {
        cell.imageView.image = nil;
    }
    cell.detailTextLabel.text = nil;
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = isSwitch ? UITableViewCellSelectionStyleNone
                                   : UITableViewCellSelectionStyleDefault;

    if (isText) {
        /* 文本行：右边显示当前填的值，点一下弹输入框。
         * 自定义槽位用它填 App 名 / bundle id / URL。 */
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:15];
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        id v = JBSPrefValue(it[@"key"], nil);
        NSString *vs = [v isKindOfClass:NSString.class] ? v : @"";
        NSString *ph = it[@"placeholder"] ?: @"未填";
        cell.detailTextLabel.text = vs.length ? (vs.length > 16
            ? [[vs substringToIndex:16] stringByAppendingString:@"…"] : vs) : ph;
        return cell;
    }

    if (isSwitch) {
        UISwitch *sw = [[UISwitch alloc] init];
        sw.onTintColor = JBSPanelAccent();
        NSString *key = it[@"key"];
        sw.on = JBSPanelPrefBool(key, [it[@"default"] boolValue]);
        objc_setAssociatedObject(sw, "jbs_key", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [sw addTarget:self action:@selector(jbsSwitchChanged:)
     forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
    } else {
        /* 可点的行统一给个右箭头：以前只有蓝字，看不出能不能点 */
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.detailTextLabel.font = [UIFont systemFontOfSize:16];
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        NSDictionary *info = JBSCycleTable()[it[@"action"] ?: @""];
        if (info) {
            NSInteger v = JBSIntPref(info[@"key"], [info[@"steps"][1] integerValue]);
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld", (long)v];
        } else if ([it[@"action"] isEqualToString:@"editHideApps"]) {
            id hv = JBSPrefValue(@"HideInApps", nil);
            NSString *hs = [hv isKindOfClass:NSString.class] ? hv : @"";
            cell.detailTextLabel.text = hs.length > 18
                ? [[hs substringToIndex:18] stringByAppendingString:@"…"]
                : (hs.length ? hs : @"无");
        } else if ([it[@"action"] isEqualToString:@"pickHandleColor"]) {
            NSInteger ci = JBSIntPref(@"HandleColorIndex", 0);
            NSArray<NSString *> *cn = JBSHandleColorNames();
            if (ci >= 0 && ci < (NSInteger)cn.count) cell.detailTextLabel.text = cn[(NSUInteger)ci];
        } else if ([it[@"action"] isEqualToString:@"pickRespringMode"]) {
            cell.detailTextLabel.text = JBSRespringModeName(JBSIntPref(@"RespringMode", 0));
        } else if ([it[@"action"] isEqualToString:@"pickPanelTheme"]) {
            cell.detailTextLabel.text = JBSPanelThemeName(JBSIntPref(@"PanelTheme", 0));
        } else if ([it[@"action"] isEqualToString:@"pickHandleStyle"]) {
            cell.detailTextLabel.text = JBSHandleStyleName(JBSIntPref(@"HandleStyle", 0));
        }
    }
    return cell;
}

#pragma mark - 交互

/* 长度 / 行高：滑块。以前是"点一下切档"，档位还和真实范围对不上
 * （行高档位 44/56/68，而面板把直径夹在 36~60，选 68 只画 60），
 * 所以用户看到的数字和长度永远是两回事。现在范围就是真实可生效区间。 */
- (UITableViewCell *)jbsSliderCellInTable:(UITableView *)tv
                                     item:(NSDictionary *)it
                                     spec:(NSDictionary *)spec {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"jbs_slider"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:@"jbs_slider"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.imageView.image = nil;

        UILabel *vlab = [[UILabel alloc] init];
        vlab.tag = 9102;
        vlab.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightSemibold];
        vlab.textAlignment = NSTextAlignmentRight;
        [cell.contentView addSubview:vlab];

        UISlider *sl = [[UISlider alloc] init];
        sl.tag = 9101;
        sl.continuous = YES;
        sl.minimumTrackTintColor = JBSPanelAccent();
        [sl addTarget:self action:@selector(jbsSliderChanged:)
     forControlEvents:UIControlEventValueChanged];
        /* 松手也立刻落一次，免得拖完马上锁屏导致最后一次没写进去 */
        [sl addTarget:self action:@selector(jbsSliderTouchedUp:)
     forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                      UIControlEventTouchCancel];
        [cell.contentView addSubview:sl];
    }

    cell.textLabel.text = it[@"label"];
    cell.textLabel.font = [UIFont systemFontOfSize:16.5];
    cell.textLabel.textColor = UIColor.labelColor;

    CGFloat w = cell.contentView.bounds.size.width;
    UILabel *vlab = [cell.contentView viewWithTag:9102];
    UISlider *sl = [cell.contentView viewWithTag:9101];
    vlab.frame = CGRectMake(MAX(0, w - 96), 8, 80, 22);
    vlab.textColor = JBSPanelAccent();
    sl.frame = CGRectMake(16, 50, MAX(80, w - 32), 32);

    /* 范围以 Root.plist 为准（测试也在查它），取不到再退回内置表 */
    NSString *key = it[@"key"] ?: spec[@"key"];
    id lo = it[@"min"] ?: spec[@"min"];
    id hi = it[@"max"] ?: spec[@"max"];
    id dv = it[@"default"] ?: spec[@"def"];
    id st = it[@"step"] ?: spec[@"step"];
    NSInteger cur = JBSIntPref(key, [dv integerValue]);
    sl.minimumValue = [lo floatValue];
    sl.maximumValue = [hi floatValue];
    sl.value = (float)cur;
    objc_setAssociatedObject(sl, "jbs_key", key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(sl, "jbs_step", st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(sl, "jbs_label", vlab, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    vlab.text = [NSString stringWithFormat:@"%ld", (long)cur];
    return cell;
}

- (void)jbsSliderChanged:(UISlider *)sl {
    NSString *key = objc_getAssociatedObject(sl, "jbs_key");
    if (!key.length) return;
    NSInteger step = [objc_getAssociatedObject(sl, "jbs_step") integerValue];
    if (step < 1) step = 1;
    NSInteger v = (NSInteger)lroundf(sl.value / (float)step) * step;
    UILabel *vlab = objc_getAssociatedObject(sl, "jbs_label");
    if ([vlab isKindOfClass:UILabel.class]) vlab.text = [NSString stringWithFormat:@"%ld", (long)v];
    JBSSliderScheduleWrite(key, v);
}

- (void)jbsSliderTouchedUp:(UISlider *)sl {
    NSString *key = objc_getAssociatedObject(sl, "jbs_key");
    if (!key.length) return;
    NSInteger step = [objc_getAssociatedObject(sl, "jbs_step") integerValue];
    if (step < 1) step = 1;
    NSInteger v = (NSInteger)lroundf(sl.value / (float)step) * step;
    [gJBSSliderWriteTimer invalidate];
    gJBSSliderWriteTimer = nil;
    gJBSSliderWriteKey = key;
    gJBSSliderWriteValue = v;
    JBSSliderFlush();
    JBSPrefsLog(@"滑块 %@ = %ld", key, (long)v);
}

- (void)jbsSwitchChanged:(UISwitch *)sw {
    NSString *key = objc_getAssociatedObject(sw, "jbs_key");
    if (!key.length) return;
    JBSPrefStore(key, sw.isOn ? @YES : @NO);
    JBSPostChanged();
    JBSPrefsLog(@"开关 %@ = %d", key, sw.isOn);
}

/* 文本行输入。用系统 alert 带一个 textField：
 * Preferences 进程本身就是普通 App 环境，弹键盘安全。 */
- (void)jbsEditTextRow:(NSDictionary *)it {
    NSString *key = it[@"key"];
    if (!key.length) return;
    id cur = JBSPrefValue(key, nil);
    NSString *curStr = [cur isKindOfClass:NSString.class] ? cur : @"";
    UIAlertController *ac =
        [UIAlertController alertControllerWithTitle:it[@"label"] ?: @"输入"
                                            message:it[@"hint"]
                                     preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = curStr;
        tf.placeholder = it[@"placeholder"] ?: @"";
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消"
                                          style:UIAlertActionStyleCancel
                                        handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存"
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *a) {
        NSString *v = ac.textFields.firstObject.text ?: @"";
        JBSPrefStore(key, v);
        JBSPrefsLog(@"文本行 %@ = %@", key, v);
        [gJBSTable reloadData];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *it = gJBSSections[(NSUInteger)ip.section][@"rows"][(NSUInteger)ip.row];
    NSString *action = it[@"action"];

    /* 文本行的 specifier 不带 action，以前放在 action 判空之后，
     * 结果是"开关能开、自定义那几行点了没反应"。先认 cell 类型再判 action。 */
    if ([it[@"cell"] isEqualToString:@"PSEditTextCell"]) {
        [self jbsEditTextRow:it];
        return;
    }
    if (!action.length) return;

    JBSPrefsLog(@"点击 action=%@", action);
    if (JBSSliderSpec(action)) return;   /* 滑块行：点行不改值，拖那条 */
    if (JBSCycleTable()[action]) {
        [self cycleValueForAction:action];
        [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }

    SEL sel = NSSelectorFromString([action stringByAppendingString:@":"]);
    if (![self respondsToSelector:sel]) {
        JBSPrefsLog(@"没有实现 -%@:（按钮没接上）", action);
        message(self, [NSString stringWithFormat:@"按钮「%@」还没接上，已记进运行日志。",
                       it[@"label"] ?: action]);
        return;
    }
    @try {
        ((void (*)(id, SEL, id))objc_msgSend)(self, sel, nil);
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 %@ 抛异常：%@ %@", action, e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@", e.reason ?: @"未知原因"]);
    }
}

#pragma mark - 档位按钮（滑杆在此 Preferences 里拖不动，改成点一下切档）

static NSInteger JBSIntPref(NSString *key, NSInteger fallback) {
    id v = JBSPrefValue(key, nil);
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return fallback;
}

static void JBSSetIntPref(NSString *key, NSInteger value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)@(value),
                             (__bridge CFStringRef)kDomain);
    JBSPostChanged();
}

/* action 名 → (偏好键, 中文名, 档位) */
static NSDictionary *JBSCycleTable(void) {
    static NSDictionary *table;
    if (!table) {
        table = @{
            @"cycleHandleLength": @{@"key": @"HandleLength", @"name": @"短柄长度",
                                    @"steps": @[@(90), @(140), @(200)]},
            @"cycleRingRadius":   @{@"key": @"RingRadius", @"name": @"环半径",
                                    @"steps": @[@(72), @(86), @(110)]},
            @"cycleItemDiameter": @{@"key": @"RingItemDiameter", @"name": @"行高",
                                    @"steps": @[@(44), @(56), @(68)]},
            @"cycleClipMax":      @{@"key": @"ClipMaxEntries", @"name": @"保留条数上限",
                                    @"steps": @[@(100), @(200), @(500)]},
        };
    }
    return table;
}

/* 滑块规格：范围直接取 SpringBoard 侧的夹取范围，
 * 这样"数字=真实长度"，滑块两端就是能生效的极限，不会再出现
 * 拨到 68 实际只画 60、或 140 和 200 一样长这种假档位。 */
static NSDictionary *JBSSliderSpec(NSString *action) {
    if ([action isEqualToString:@"handleLengthSlider"])
        return @{@"key": @"HandleLength", @"min": @24, @"max": @220, @"step": @2, @"def": @140};
    if ([action isEqualToString:@"handleHotWidthSlider"])
        return @{@"key": @"HandleHotWidth", @"min": @12, @"max": @96, @"step": @4, @"def": @24};
    if ([action isEqualToString:@"rowHeightSlider"])
        return @{@"key": @"RingItemDiameter", @"min": @36, @"max": @60, @"step": @1, @"def": @46};
    if ([action isEqualToString:@"panelPerPageSlider"])
        return @{@"key": @"PanelPerPage", @"min": @4, @"max": @20, @"step": @1, @"def": @6};
    if ([action isEqualToString:@"ballSizeSlider"])
        return @{@"key": @"BallSize", @"min": @28, @"max": @64, @"step": @2, @"def": @44};
    return nil;
}

/* 拖动时不写盘：每帧写一次偏好 + 发一次 Darwin 通知，桌面会被重排几十次。
 * 停手 0.15 秒才真正写，短柄/面板松手即变。 */
static NSTimer *gJBSSliderWriteTimer;
static NSString *gJBSSliderWriteKey;
static NSInteger gJBSSliderWriteValue;
static void JBSSliderFlush(void) {
    if (!gJBSSliderWriteKey.length) return;
    JBSSetIntPref(gJBSSliderWriteKey, gJBSSliderWriteValue);
    gJBSSliderWriteKey = nil;
}
static void JBSSliderScheduleWrite(NSString *key, NSInteger value) {
    gJBSSliderWriteKey = key;
    gJBSSliderWriteValue = value;
    [gJBSSliderWriteTimer invalidate];
    gJBSSliderWriteTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:NO
                                                             block:^(NSTimer *t) {
        (void)t;
        JBSSliderFlush();
    }];
}

- (void)cycleValueForAction:(NSString *)action {
    NSDictionary *info = JBSCycleTable()[action];
    if (!info) return;
    NSArray *steps = info[@"steps"];
    NSInteger cur = JBSIntPref(info[@"key"], [steps[1] integerValue]);
    NSUInteger idx = 0;
    for (NSUInteger i = 0; i < steps.count; i++) {
        if ([steps[i] integerValue] == cur) { idx = i; break; }
    }
    NSInteger next = [steps[(idx + 1) % steps.count] integerValue];
    JBSSetIntPref(info[@"key"], next);
    JBSPrefsLog(@"档位 %@ → %ld", info[@"key"], (long)next);
}

- (void)reloadPanel:(id)sender {
    JBSPrefsLog(@"兜底行被点：重新读配置");
    JBSBuildSections();
    [(UITableView *)self.view reloadData];
}

/* 短柄颜色：六个色块弹层。
 * 和 SpringBoard 侧 JBSHandleUIColor() 一一对应，改这里必须同步那边。 */
static NSArray<NSString *> *JBSHandleColorNames(void) {
    return @[@"深灰", @"白色", @"蓝色", @"绿色", @"橙色", @"粉色", @"紫色", @"红色",
             @"蓝紫", @"青蓝"];
}

static UIColor *JBSHandleColorSwatch(NSInteger i) {
    switch (i) {
        case 1: return [UIColor colorWithWhite:1 alpha:0.95];
        case 2: return UIColor.systemBlueColor;
        case 3: return UIColor.systemGreenColor;
        case 4: return UIColor.systemOrangeColor;
        case 5: return UIColor.systemPinkColor;
        case 6: return UIColor.systemPurpleColor;
        case 7: return UIColor.systemRedColor;
        case 8: return [UIColor colorWithRed:0.36 green:0.42 blue:1.00 alpha:1.0];
        case 9: return [UIColor colorWithRed:0.20 green:0.78 blue:0.86 alpha:1.0];
        default: return [UIColor colorWithWhite:0.16 alpha:1.0];
    }
}

/* 渐变档的第二个颜色；纯色档返回 nil。 */
static UIColor *JBSHandleColorSwatch2(NSInteger i) {
    switch (i) {
        case 8: return [UIColor colorWithRed:0.62 green:0.30 blue:0.95 alpha:1.0];
        case 9: return [UIColor colorWithRed:0.22 green:0.45 blue:0.95 alpha:1.0];
        default: return nil;
    }
}

- (void)jbsImpl_pickHandleColor:(id)sender {
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(self, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);

    CGFloat pad = 18, y = pad;
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cw - pad * 2, 22)];
    t.text = @"短柄颜色";
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 22 + 16;

    NSInteger cur = JBSIntPref(@"HandleColorIndex", 0);
    CGFloat side = 44, gap = 14, cellH = 68;
    CGFloat totalW = side * 4 + gap * 3;
    CGFloat x0 = (cw - totalW) / 2;
    NSArray<NSString *> *names = JBSHandleColorNames();
    NSInteger rows = ((NSInteger)names.count + 3) / 4;   /* 10 档 = 3 行 */
    for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
        CGFloat bx = x0 + (i % 4) * (side + gap);
        CGFloat by = y + (i / 4) * cellH;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(bx, by, side, side);
        UIColor *c1 = JBSHandleColorSwatch(i);
        UIColor *c2 = JBSHandleColorSwatch2(i);
        b.backgroundColor = c1;
        b.layer.cornerRadius = 13;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        if (c2) {
            /* 渐变档：色块本身也画成渐变，用户一眼能看出是"两个色在过渡" */
            CAGradientLayer *g = [CAGradientLayer layer];
            g.frame = CGRectMake(0, 0, side, side);
            g.colors = @[(id)c1.CGColor, (id)c2.CGColor];
            g.startPoint = CGPointMake(0.2, 0.0);
            g.endPoint = CGPointMake(0.8, 1.0);
            g.cornerRadius = 13;
            g.cornerCurve = kCACornerCurveContinuous;
            [b.layer insertSublayer:g atIndex:0];
        }
        b.layer.borderWidth = (i == cur) ? 2.5 : 1.0;
        b.layer.borderColor = (i == cur) ? UIColor.labelColor.CGColor
                                         : [UIColor separatorColor].CGColor;
        b.tag = i;
        [b addTarget:self action:@selector(jbsColorPicked:)
    forControlEvents:UIControlEventTouchUpInside];
        if (i == cur) {
            UIImageView *tick = [[UIImageView alloc]
                initWithImage:[UIImage systemImageNamed:@"checkmark"]];
            tick.tintColor = (i == 0) ? UIColor.blackColor : UIColor.whiteColor;
            tick.frame = CGRectMake((side - 20) / 2, (side - 20) / 2, 20, 20);
            tick.userInteractionEnabled = NO;
            [b addSubview:tick];
        }
        [card addSubview:b];

        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(bx - 8, by + side + 4, side + 16, 16)];
        name.text = names[(NSUInteger)i];
        name.font = [UIFont systemFontOfSize:11.5];
        name.textColor = (i == cur) ? UIColor.labelColor : UIColor.secondaryLabelColor;
        name.textAlignment = NSTextAlignmentCenter;
        [card addSubview:name];
    }
    y += cellH * rows + 4;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(pad, y, cw - pad * 2, 40);
    [close setTitle:@"取消" forState:UIControlStateNormal];
    [close addTarget:self action:@selector(jbsDismissOverlay)
    forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    JBSCardFinish(card, y + 44);
}

/* 面板主题：9 款列表，点一条立刻写偏好，回桌面下次呼出就变。 */
/* 呼出样式：短柄（原来的竖条）/ 悬浮球。只改外形，点击、轻扫、上下拖动、
 * 长按换边这些交互完全走同一套代码，用户不用重新学。 */
static NSString *JBSHandleStyleName(NSInteger v) {
    return (v == 1) ? @"悬浮球（贴边半隐）" : @"短柄（竖条）";
}

- (void)jbsImpl_pickHandleStyle:(id)sender {
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(self, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);

    CGFloat pad = 18, y = pad;
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cw - pad * 2, 22)];
    t.text = @"呼出样式";
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 26;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cw - pad * 2, 16)];
    sub.text = @"只换外形，点击 / 轻扫 / 拖动 / 换边都一样";
    sub.font = [UIFont systemFontOfSize:12];
    sub.textColor = UIColor.secondaryLabelColor;
    sub.textAlignment = NSTextAlignmentCenter;
    [card addSubview:sub];
    y += 24;

    NSInteger cur = JBSIntPref(@"HandleStyle", 0);
    CGFloat rowH = 46;
    for (NSInteger i = 0; i < 2; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(pad, y + i * rowH, cw - pad * 2, rowH - 6);
        b.tag = i;
        b.backgroundColor = (i == cur) ? [UIColor tertiarySystemFillColor] : UIColor.clearColor;
        b.layer.cornerRadius = 9;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        [b setTitle:JBSHandleStyleName(i) forState:UIControlStateNormal];
        [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15
                                             weight:(i == cur) ? UIFontWeightSemibold
                                                               : UIFontWeightRegular];
        if (i == cur) {
            UIImageView *tick = [[UIImageView alloc] initWithImage:
                                 [UIImage systemImageNamed:@"checkmark"]];
            tick.tintColor = UIColor.systemBlueColor;
            tick.frame = CGRectMake(b.bounds.size.width - 30,
                                    (b.bounds.size.height - 18) / 2, 18, 18);
            tick.userInteractionEnabled = NO;
            [b addSubview:tick];
        }
        [b addTarget:self action:@selector(jbsHandleStylePicked:)
    forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:b];
    }
    y += rowH * 2 + 6;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(pad, y, cw - pad * 2, 40);
    [close setTitle:@"取消" forState:UIControlStateNormal];
    [close addTarget:self action:@selector(jbsDismissOverlay)
    forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    JBSCardFinish(card, y + 44);
}

- (void)jbsHandleStylePicked:(UIButton *)sender {
    NSInteger idx = sender.tag;
    JBSSetIntPref(@"HandleStyle", idx);
    JBSPrefsLog(@"呼出样式 -> %ld（%@）", (long)idx, JBSHandleStyleName(idx));
    [self jbsDismissOverlay];
    if (gJBSTable) [gJBSTable reloadData];
}

- (void)pickHandleStyle:(id)sender {
    JBSPrefsLog(@"动作 pickHandleStyle 开始");
    @try {
        [self jbsImpl_pickHandleStyle:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 pickHandleStyle 抛异常：%@ %@", e.name, e.reason);
    }
}

- (void)jbsImpl_pickPanelTheme:(id)sender {
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(self, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);

    CGFloat pad = 18, y = pad;
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cw - pad * 2, 22)];
    t.text = @"面板主题";
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 26;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cw - pad * 2, 16)];
    sub.text = @"选完回桌面，下次呼出就是新样子";
    sub.font = [UIFont systemFontOfSize:12];
    sub.textColor = UIColor.secondaryLabelColor;
    sub.textAlignment = NSTextAlignmentCenter;
    [card addSubview:sub];
    y += 24;

    NSInteger cur = JBSIntPref(@"PanelTheme", 0);
    CGFloat rowH = 40;
    for (NSInteger i = 0; i < 9; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(pad, y + i * rowH, cw - pad * 2, rowH - 4);
        b.tag = i;
        b.backgroundColor = (i == cur) ? [UIColor tertiarySystemFillColor] : UIColor.clearColor;
        b.layer.cornerRadius = 9;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        [b setTitle:JBSPanelThemeName(i) forState:UIControlStateNormal];
        [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15
                                             weight:(i == cur) ? UIFontWeightSemibold
                                                               : UIFontWeightRegular];
        if (i == cur) {
            UIImageView *tick = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"]];
            tick.tintColor = UIColor.systemBlueColor;
            tick.frame = CGRectMake(b.bounds.size.width - 30, (b.bounds.size.height - 18) / 2, 18, 18);
            tick.userInteractionEnabled = NO;
            [b addSubview:tick];
        }
        [b addTarget:self action:@selector(jbsPanelThemePicked:)
    forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:b];
    }
    y += rowH * 9 + 6;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(pad, y, cw - pad * 2, 40);
    [close setTitle:@"取消" forState:UIControlStateNormal];
    [close addTarget:self action:@selector(jbsDismissOverlay)
    forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    JBSCardFinish(card, y + 44);
}

- (void)jbsPanelThemePicked:(UIButton *)sender {
    NSInteger idx = sender.tag;
    JBSSetIntPref(@"PanelTheme", idx);
    JBSPrefsLog(@"面板主题 → %ld（%@）", (long)idx, JBSPanelThemeName(idx));
    JBSCloseOverlay();
    if (gJBSTable) [gJBSTable reloadData];
    message(self, [NSString stringWithFormat:@"面板主题已换成「%@」，回桌面呼出看看。",
                   JBSPanelThemeName(idx)]);
}

- (void)jbsColorPicked:(UIButton *)sender {
    NSInteger idx = sender.tag;
    JBSSetIntPref(@"HandleColorIndex", idx);
    JBSPostChanged();
    JBSPrefsLog(@"短柄颜色 → %ld", (long)idx);
    JBSCloseOverlay();
    NSString *name = JBSHandleColorNames()[(NSUInteger)MAX(0, MIN((NSInteger)JBSHandleColorNames().count - 1, idx))];
    message(self, [NSString stringWithFormat:@"短柄已换成%@，回桌面就能看到。", name]);
}

- (void)cycleHandleLength:(id)sender { [self cycleValueForAction:@"cycleHandleLength"]; }
- (void)cycleRingRadius:(id)sender   { [self cycleValueForAction:@"cycleRingRadius"]; }
- (void)cycleItemDiameter:(id)sender { [self cycleValueForAction:@"cycleItemDiameter"]; }
- (void)cycleClipMax:(id)sender      { [self cycleValueForAction:@"cycleClipMax"]; }

#pragma mark - 按钮动作

/* PSButtonCell 的 action 是字符串，Preferences 会转成
 * [target performSelector:NSSelectorFromString(action)]。
 * 所以方法名必须和 Root.plist 里的 action 完全一致，且在运行时可见。 */
- (void)jbsImpl_clearClipboard:(id)sender {
    NSInteger n = JBSClipRowCount();
    if (n == 0) { message(self, @"剪贴板历史已经是空的。"); return; }
    JBSShowCard(self, @"清空剪贴板历史",
                [NSString stringWithFormat:@"将删除 %ld 条记录，无法恢复。固定的条目也会一起删。", (long)n],
                @[@"取消", @"清空"], ^(NSInteger index) {
        if (index != 1) return;
        if (JBSClipDeleteAll()) {
            message(self, @"已清空。");
        } else {
            message(self, @"清空失败：数据库不可写。可以回桌面点环里的剪贴板，在面板里删。");
        }
    });
}

- (void)jbsImpl_showStats:(id)sender {
    NSInteger n = JBSClipRowCount();
    unsigned long long bytes = JBSClipDiskBytes();
    message(self, [NSString stringWithFormat:@"共 %ld 条，占用 %.1f KB。\n当前上限 %ld 条 / 2 MB，超出后自动淘汰最老的。",
                   (long)n, bytes / 1024.0, (long)JBSIntPref(@"ClipMaxEntries", 200)]);
}

- (void)jbsImpl_showLog:(id)sender {
    NSString *path = @"/var/mobile/Library/JiboQuick/quick.log";
    NSString *content = JBSReadLogTail(path, 128 * 1024, 120);
    if (!content.length) {
        /* 以前这里只说"还没有日志"，没法判断是"插件没跑"还是"读不到"。
         * 把目录与文件状态一起摆出来，一眼就能分辨。 */
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *dir = @"/var/mobile/Library/JiboQuick";
        BOOL dirExists = [fm fileExistsAtPath:dir];
        NSDictionary *attr = [fm attributesOfItemAtPath:path error:NULL];
        unsigned long long size = [attr[NSFileSize] unsignedLongLongValue];
        NSArray *names = dirExists ? [fm contentsOfDirectoryAtPath:dir error:NULL] : nil;
        NSString *diag = [NSString stringWithFormat:
            @"还没有日志。\n\n目录 %@\n目录存在：%@\n日志文件：%@（%llu 字节）\n目录内容：%@\n\n"
             "文件有大小却读不出内容，说明里面混了半截字节；"
             "文件是 0 字节或不存在，才是插件这一版没跑起来，先注销桌面一次再看。",
            dir, dirExists ? @"是" : @"否（插件从没写成功过）",
            attr ? @"有" : @"没有", size,
            names.count ? [names componentsJoinedByString:@", "] : @"（空）"];
        JBSShowText(self, @"运行日志", diag);
        return;
    }
    /* 整份日志手机上看不完，只取最后 60 行 */
    NSArray<NSString *> *lines = [content componentsSeparatedByString:@"\n"];
    NSUInteger from = lines.count > 60 ? lines.count - 60 : 0;
    NSString *tail = [[lines subarrayWithRange:NSMakeRange(from, lines.count - from)]
                      componentsJoinedByString:@"\n"];
    NSDictionary *sa = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
    unsigned long long total = [sa[NSFileSize] unsignedLongLongValue];
    NSString *title = total ? [NSString stringWithFormat:@"运行日志（%.0f KB，末尾 120 行）",
                               total / 1024.0] : @"运行日志";
    JBSShowText(self, title, tail);
}

/* 自定义槽「从应用列表选」：点一条就把 bundle id 写进槽里，
 * 名字行空着（或是"自定义一/二"）就顺手填成 App 名，
 * 面板那边靠 bundle id 取真实图标。 */
- (void)jbsImpl_pickCustomAppForIndex:(NSInteger)i {
    NSString *tKey = [NSString stringWithFormat:@"Custom%ldTarget", (long)i];
    NSString *nKey = [NSString stringWithFormat:@"Custom%ldTitle", (long)i];
    id curv = JBSPrefValue(tKey, nil);
    NSString *cur = [curv isKindOfClass:NSString.class] ? curv : @"";

    NSArray<NSDictionary *> *apps = JBSInstalledAllApps();
    if (!apps.count) {
        message(self, @"这台机器上枚举不到应用列表，请用上面的文本框手填 bundle id。");
        return;
    }

    NSMutableSet<NSString *> *sel = [NSMutableSet set];
    if (cur.length && [cur containsString:@"."] && ![cur containsString:@"://"]) [sel addObject:cur];

    __weak typeof(self) weakSelf = self;
    void (^apply)(NSSet<NSString *> *) = ^(NSSet<NSString *> *picked) {
        NSString *bid = picked.anyObject;
        if (!bid.length) return;
        NSString *name = nil;
        for (NSDictionary *d in apps) {
            if ([(NSString *)d[@"bid"] isEqualToString:bid]) { name = d[@"name"]; break; }
        }
        CFPreferencesSetAppValue((__bridge CFStringRef)tKey,
                                 (__bridge CFPropertyListRef)bid,
                                 (__bridge CFStringRef)kDomain);
        id oldv = JBSPrefValue(nKey, nil);
        NSString *oldTitle = [oldv isKindOfClass:NSString.class] ? oldv : @"";
        NSString *defName = (i == 1) ? @"自定义一" : @"自定义二";
        if (name.length && (!oldTitle.length || [oldTitle isEqualToString:defName])) {
            CFPreferencesSetAppValue((__bridge CFStringRef)nKey,
                                     (__bridge CFPropertyListRef)name,
                                     (__bridge CFStringRef)kDomain);
        }
        JBSPostChanged();
        JBSPrefsLog(@"自定义槽%ld 选定 %@（%@）", (long)i, name ?: bid, bid);
        if (gJBSTable) [gJBSTable reloadData];
        message(weakSelf, [NSString stringWithFormat:
                           @"自定义%ld 已设为「%@」，面板里会直接显示它的图标。", (long)i, name ?: bid]);
    };

    if (JBSShowAppPicker(self, apps, sel, apply)) return;
    message(self, @"应用列表打不开，请用上面的文本框手填。");
}

- (void)jbsImpl_editHideApps:(id)sender {
    NSString *cur = @"";
    id v = JBSPrefValue(@"HideInApps", nil);
    if ([v isKindOfClass:NSString.class]) cur = v;

    NSMutableSet<NSString *> *selected = [NSMutableSet set];
    for (NSString *raw in [cur componentsSeparatedByString:@","]) {
        NSString *t = [raw stringByTrimmingCharactersInSet:
                       NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [selected addObject:t];
    }

    __weak typeof(self) weakSelf = self;
    void (^apply)(NSSet<NSString *> *) = ^(NSSet<NSString *> *picked) {
        NSArray<NSString *> *sorted =
            [[picked allObjects] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
        NSString *joined = [sorted componentsJoinedByString:@","];
        CFPreferencesSetAppValue(CFSTR("HideInApps"),
                                 (__bridge CFPropertyListRef)(joined.length ? joined : nil),
                                 (__bridge CFStringRef)kDomain);
        JBSPostChanged();
        JBSPrefsLog(@"隐藏短柄的应用 = %@", joined.length ? joined : @"（空）");
        [weakSelf refreshHideAppsRow];
        message(weakSelf, joined.length
                ? [NSString stringWithFormat:@"已保存 %lu 个应用，回到桌面即时生效。",
                   (unsigned long)sorted.count]
                : @"已清空，短柄在任何应用里都显示。");
    };

    /* 首选：直接从已装应用里勾选，不用记 Bundle ID */
    if (JBSShowAppPicker(self, JBSInstalledUserApps(), selected, apply)) return;

    /* 枚举不到应用（极少见）才退回手填 */
    JBSShowInput(self, @"隐藏短柄的应用",
                 @"填 Bundle ID，多个用英文逗号分开。指到的应用在前台时短柄自动收起。"
                 @"默认 com.apple.camera（相机取景框）。",
                 cur, @"com.apple.camera, com.apple.mobileslideshow",
                 ^(NSString *text) {
        NSString *clean = [text stringByTrimmingCharactersInSet:
                           NSCharacterSet.whitespaceAndNewlineCharacterSet];
        clean = [clean stringByReplacingOccurrencesOfString:@"，" withString:@","];
        clean = [clean stringByReplacingOccurrencesOfString:@" " withString:@","];
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSString *raw in [clean componentsSeparatedByString:@","]) {
            NSString *t = [raw stringByTrimmingCharactersInSet:
                           NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (t.length) [parts addObject:t];
        }
        apply([NSSet setWithArray:parts]);
    });
}

/* 保存后只更新这一行的右侧文字，不整表 reload（整表 reload 会把页面刷空）。 */
- (void)refreshHideAppsRow {
    UITableView *tv = gJBSTable;
    if (!tv) return;
    for (NSInteger s = 0; s < (NSInteger)gJBSSections.count; s++) {
        NSArray *rows = gJBSSections[(NSUInteger)s][@"rows"];
        for (NSInteger r = 0; r < (NSInteger)rows.count; r++) {
            NSDictionary *it = rows[(NSUInteger)r];
            if (![it[@"action"] isEqualToString:@"editHideApps"]) continue;
            UITableViewCell *cell = [tv cellForRowAtIndexPath:
                                     [NSIndexPath indexPathForRow:r inSection:s]];
            if (!cell) return;
            id hv = JBSPrefValue(@"HideInApps", nil);
            NSString *hs = [hv isKindOfClass:NSString.class] ? hv : @"";
            cell.detailTextLabel.text = hs.length > 18
                ? [[hs substringToIndex:18] stringByAppendingString:@"…"]
                : (hs.length ? hs : @"无");
            return;
        }
    }
}

/* 面板按钮顺序：上下移 + 保存到 ActionOrder，SpringBoard 侧下次构建动作集时生效。 */
- (void)jbsImpl_editOrder:(id)sender {
    __weak typeof(self) weakSelf = self;
    BOOL ok = JBSShowOrderPicker(self, nil, ^(NSArray<NSString *> *ids) {
        message(weakSelf, [NSString stringWithFormat:@"已保存 %lu 个按钮的顺序，回桌面点短柄就能看到。",
                           (unsigned long)ids.count]);
    });
    if (!ok) message(self, @"打不开排序面板，已记进运行日志。");
}

- (void)jbsImpl_resetHandlePosition:(id)sender {
    CFPreferencesSetAppValue(CFSTR("HandleCenterY"), NULL, (__bridge CFStringRef)kDomain);
    CFPreferencesSetAppValue(CFSTR("HandleEdgeRight"), (__bridge CFPropertyListRef)@YES,
                             (__bridge CFStringRef)kDomain);
    JBSPostChanged();
    message(self, @"已恢复到右边缘、竖向 46% 的位置。");
}

- (void)jbsImpl_openNow:(id)sender {
    /* 让 SpringBoard 侧直接展开环，不需要去划短柄 */
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.jiboteng.quick/open"), NULL, NULL, true);
    /* 环由 SpringBoard 那一层画，设置页在前台时被盖住。告诉用户去哪儿看，
     * 否则点了"立即弹出"却什么都没发生一样。 */
    message(self, @"已经让桌面展开环形菜单。\n返回桌面（或划掉设置）就能看到它。");
}

#pragma mark - 赞助与帮助

- (void)jbsImpl_activateLicense:(id)sender {
    if (JBSLicenseIsUnlocked()) {
        message(self, @"已解锁，全部功能已启用。\n重装或换设备后再次输入激活码即可。");
        return;
    }
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(self, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);

    CGFloat pad = 18, inner = cw - pad * 2, y = pad;

    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 22)];
    t.text = @"赞助解锁";
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 22 + 10;

    NSString *hintText = @"赞助后向作者领取激活码，输入即可启用全部功能，\n注销桌面一次后生效。";
    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 0)];
    hint.text = hintText;
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    CGFloat hh = JBSLabelHeight(hintText, inner, hint.font);
    hint.frame = CGRectMake(pad, y, inner, hh);
    [card addSubview:hint];
    y += hh + 14;

    gJBSLicenseField = [[UITextField alloc] initWithFrame:CGRectMake(pad, y, inner, 44)];
    gJBSLicenseField.placeholder = @"JIBO-XXXX-XXXX-XXXX";
    gJBSLicenseField.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    gJBSLicenseField.autocorrectionType = UITextAutocorrectionTypeNo;
    gJBSLicenseField.borderStyle = UITextBorderStyleRoundedRect;
    gJBSLicenseField.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightRegular];
    gJBSLicenseField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 8, 0)];
    gJBSLicenseField.leftViewMode = UITextFieldViewModeAlways;
    [card addSubview:gJBSLicenseField];
    y += 44 + 6;

    gJBSLicenseError = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, inner, 18)];
    gJBSLicenseError.text = @"";
    gJBSLicenseError.font = [UIFont systemFontOfSize:12.5];
    gJBSLicenseError.textColor = UIColor.systemRedColor;
    gJBSLicenseError.hidden = YES;
    [card addSubview:gJBSLicenseError];
    y += 18 + 10;

    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y, cw, 0.5)];
    line.backgroundColor = UIColor.separatorColor;
    [card addSubview:line];

    CGFloat bw = cw / 2;
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(0, y, bw, 46);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:16];
    [cancel addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        JBSLicenseCancelNow();
    }] forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cancel];

    UIButton *ok = [UIButton buttonWithType:UIButtonTypeSystem];
    ok.frame = CGRectMake(bw, y, bw, 46);
    [ok setTitle:@"解锁" forState:UIControlStateNormal];
    ok.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [ok addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        (void)ok;
        /* 不用 weak self：controller 可能已经被 Preferences 重建掉，
         * 这里只做"校验 + 拆卡"，page 丢失只影响那句成功提示。 */
        JBSLicenseConfirmNow(nil, ok);
    }] forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:ok];

    UIView *div = [[UIView alloc] initWithFrame:CGRectMake(bw, y + 8, 0.5, 30)];
    div.backgroundColor = UIColor.separatorColor;
    [card addSubview:div];

    JBSCardFinish(card, y + 46);
    /* 1.3.32：这里原来会自动 becomeFirstResponder 弹键盘。
     * 群友反馈"点解锁没反应、取消也取消不了"，最像的就是第三方键盘
     * （搜狗/百度）首次加载把主线程卡住，键盘一直没起来、整屏点不动。
     * 现在不主动弹键盘，用户点输入框才弹，按钮始终可点。 */
    JBSPrefsLog(@"激活：卡片已弹出（不自动弹键盘）");
}

- (void)jbsLicenseConfirm:(UIButton *)sender {
    JBSLicenseConfirmNow(self, sender);
}

- (void)jbsLicenseCheckNow:(UIButton *)sender {
    CFTimeInterval t0 = CACurrentMediaTime();
    UITextField *field = gJBSLicenseField;
    NSString *code = field.text ?: @"";
    BOOL pass = JBSLicenseCheckCode(code);
    CFTimeInterval t1 = CACurrentMediaTime();
    JBSPrefsLog(@"激活：校验 %.1fms 码=%@ 结果=%@", (t1 - t0) * 1000.0, code,
                pass ? @"通过" : @"不通过");

    if (!pass) {
        gJBSLicenseError.hidden = NO;
        gJBSLicenseError.text = code.length ? @"激活码无效，请核对后重试。"
                                            : @"请先输入激活码。";
        field.layer.borderColor = UIColor.systemRedColor.CGColor;
        /* 明确反馈：红字 + 震动，避免"点了没反应"的错觉 */
        UINotificationFeedbackGenerator *fb = [UINotificationFeedbackGenerator new];
        [fb notificationOccurred:UINotificationFeedbackTypeError];
        sender.enabled = YES;
        [sender setTitle:@"解锁" forState:UIControlStateNormal];
        return;
    }

    /* 关键：先摘掉静态引用，避免键盘还在收的时候用户又点一次"解锁"重入。 */
    gJBSLicenseField = nil;

    /* 写授权只碰内存缓存，真正的 CFPreferences 写盘在 JBSLicense.m 里丢到
     * 后台队列 —— 这一步以前是主线程同步 XPC 到 cfprefsd，设置页在这一下
     * 是硬卡的（越狱机上 cfprefsd 正被一堆插件读，偶尔要等几百毫秒）。 */
    JBSLicenseSetUnlocked(YES);
    CFTimeInterval t2 = CACurrentMediaTime();
    JBSPrefsLog(@"激活：写授权 %.1fms", (t2 - t1) * 1000.0);

    /* 收键盘只做一次。以前 resignFirstResponder + endEditing:YES 连着来，
     * 第三方键盘（搜狗/百度）会跑两遍收起动画、两次跨进程通知，
     * 真机上就是"点完解锁整个屏幕冻住一两秒"。 */
    [field resignFirstResponder];

    /* 拆旧卡、建"解锁成功"提示卡再往后推一拍：这一帧主线程要处理键盘的
     * 跨进程消息，同时再拆一层全屏遮罩、建一层新的，UIKit 会重排好几次，
     * 触摸事件全排在后面，表现就是点了没反应。推到下一 RunLoop 就顺了。 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        CFTimeInterval t3 = CACurrentMediaTime();
        JBSCloseOverlay();
        gJBSLicenseError = nil;
        message(self, @"解锁成功！注销桌面（respring）后全部功能生效。");
        JBSPrefsLog(@"激活：拆卡+提示 %.1fms 总耗时 %.1fms（校验后）",
                    (CACurrentMediaTime() - t3) * 1000.0, (CACurrentMediaTime() - t1) * 1000.0);
    });
}

/* 取消：直接拆遮罩，顺手清掉静态引用。不走通用 dismiss，
 * 保证键盘弹着的时候点一下也能关掉。 */
- (void)jbsLicenseCancel:(id)sender {
    JBSPrefsLog(@"激活：点击取消");
    UITextField *field = gJBSLicenseField;
    gJBSLicenseField = nil;
    gJBSLicenseError = nil;
    if (field) [field resignFirstResponder];
    [self.view endEditing:YES];
    JBSCloseOverlay();
}

/* 赞助面板：沿用原来那套"蒙层 + 圆角卡片 + 约束"的结构，
 * 唯一的差别是不用 presentViewController —— 这个宿主里 present 出来的
 * 东西不显示（1.0.x 已经踩过），所以最后还是挂到自己的窗口上。 */
- (void)jbsImpl_showSponsor:(id)sender {
    JBSPrefsLog(@"赞助面板：文字版");
    UIWindow *w = JBSHostWindow(self);
    if (!w) { message(self, @"打不开面板（找不到窗口）。"); return; }
    JBSCloseOverlay();

    UIViewController *vc = [UIViewController new];
    vc.view.frame = w.bounds;
    vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    gJBSOverlay = vc.view;

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = UIColor.clearColor;
    [backdrop addTarget:self action:@selector(closeSponsorPanel)
       forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemBackgroundColor;
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [UILabel new];
    title.text = @"支持季伯快捷";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIImage *qrImg = [UIImage imageNamed:@"SponsorQR.png"
                               inBundle:panelBundle()
          compatibleWithTraitCollection:nil];
    UIImageView *qr = [[UIImageView alloc] initWithImage:qrImg];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 10.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    if (qrImg) [card addSubview:qr];

    UILabel *hint = [UILabel new];
    BOOL unlocked = JBSLicenseIsUnlocked();
    hint.text = unlocked
        ? @"当前状态：已解锁，全部功能已启用。\n感谢支持，插件不收集任何数据。"
        : @"此为赞助插件，进群找群主获取激活码，不限赞助金额，随意即可。\n"
          "扫码赞助后凭截图找群主领取；插件不收集任何数据。";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *copy = [UIButton buttonWithType:UIButtonTypeSystem];
    [copy setTitle:@"复制群号" forState:UIControlStateNormal];
    copy.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    copy.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:0.14];
    copy.layer.cornerRadius = 11;
    copy.translatesAutoresizingMaskIntoConstraints = NO;
    [copy addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        UIPasteboard.generalPasteboard.string = @"934601686";
    }] forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:copy];

    UIButton *open = [UIButton buttonWithType:UIButtonTypeSystem];
    [open setTitle:@"打开 QQ 群" forState:UIControlStateNormal];
    [open setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    open.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    open.backgroundColor = UIColor.systemBlueColor;
    open.layer.cornerRadius = 11;
    open.translatesAutoresizingMaskIntoConstraints = NO;
    __weak typeof(self) weak = self;
    [open addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
        typeof(self) s = weak;
        if (s) [s jbsImpl_openQQGroup];
    }] forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:open];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(closeSponsorPanel)
    forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:18.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [hint.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

        [qr.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:186.0],
        [qr.heightAnchor constraintEqualToConstant:252.0],
        [copy.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:14.0],
        [copy.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18.0],
        [copy.heightAnchor constraintEqualToConstant:44.0],

        [open.topAnchor constraintEqualToAnchor:copy.topAnchor],
        [open.leadingAnchor constraintEqualToAnchor:copy.trailingAnchor constant:10.0],
        [open.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18.0],
        [open.widthAnchor constraintEqualToAnchor:copy.widthAnchor],
        [open.heightAnchor constraintEqualToConstant:44.0],

        [close.topAnchor constraintEqualToAnchor:copy.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8.0],
    ]];

    [w addSubview:vc.view];
    [gJBSSponsorHolder addObject:vc];   /* 留住控制器，不然 view 会被一起释放 */
}

/* 加群：先试 QQ 群名片深链，失败再去 QQ 群网页。 */
- (void)jbsImpl_openQQGroup {
    JBSCloseOverlay();
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal"
                                     @"&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (qq) {
        [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
            if (!ok) {
                NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
                if (web) [[UIApplication sharedApplication] openURL:web options:@{} completionHandler:nil];
            }
        }];
        return;
    }
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://qun.qq.com/"]
                                       options:@{} completionHandler:nil];
}

- (void)closeSponsorPanel {
    [gJBSSponsorHolder removeAllObjects];
    JBSCloseOverlay();
}

/* ---- 收款码图片 ----
 * 用户从相册挑一张收款码，点面板里的「收款码」就全屏亮出来给客人扫：
 * 不打开微信、不受微信版本影响、不用等冷启动。
 *
 * 路径必须和 SpringBoard 侧读的完全对齐：
 *   普通越狱 → /var/mobile/Library/JiboQuick/myqr.png
 *   roothide → SpringBoard 里这个路径会被 libroot 重定向到
 *              /.jbroot-<hash>/var/mobile/Library/JiboQuick/
 *              而设置页进程不链 libroot，看到/写到的是真实路径。
 * 所以保存时把图同时写进真实目录和每一个 .jbroot-* 目录，两边都读得到；
 * 删除时也两边一起删，避免"设置页删了、桌面还在弹"。 */
/* 隐根设备的真身目录在 /var/containers/Bundle/Application/.jbroot-XXXX 下
 * （不在 / 下），所以两处都要枚举；/var/mobile/... 这条给无根和已重定向的情况。 */
static NSArray<NSString *> *JBSMyQRImageDirs(void) {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    [dirs addObject:@"/var/mobile/Library/JiboQuick"];
    for (NSString *root in @[@"/var/containers/Bundle/Application", @"/"]) {
        NSArray<NSString *> *names = [NSFileManager.defaultManager
                                      contentsOfDirectoryAtPath:root error:NULL];
        for (NSString *n in names) {
            if (![n hasPrefix:@".jbroot-"]) continue;
            NSString *d = [root stringByAppendingPathComponent:
                           [n stringByAppendingPathComponent:@"var/mobile/Library/JiboQuick"]];
            if (![dirs containsObject:d]) [dirs addObject:d];
        }
    }
    return dirs;
}

static NSArray<NSString *> *JBSMyQRImageNames(void) {
    return @[@"myqr.png", @"myqr.jpg", @"myqr.jpeg", @"收款码.png", @"收款码.jpg"];
}

static NSString *JBSMyQRImageExistingPath(void) {
    for (NSString *d in JBSMyQRImageDirs()) {
        for (NSString *n in JBSMyQRImageNames()) {
            NSString *p = [d stringByAppendingPathComponent:n];
            if ([NSFileManager.defaultManager fileExistsAtPath:p]) return p;
        }
    }
    return nil;
}

static BOOL JBSSaveMyQRImage(UIImage *img) {
    if (!img) return NO;
    NSData *png = UIImagePNGRepresentation(img);
    if (!png) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL any = NO;
    for (NSString *d in JBSMyQRImageDirs()) {
        [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:NULL];
        for (NSString *n in JBSMyQRImageNames()) {
            if ([n isEqualToString:@"myqr.png"]) continue;      /* 旧的其它格式先清掉 */
            [fm removeItemAtPath:[d stringByAppendingPathComponent:n] error:NULL];
        }
        NSString *p = [d stringByAppendingPathComponent:@"myqr.png"];
        if ([png writeToFile:p atomically:YES]) any = YES;
    }
    return any;
}

static BOOL JBSRemoveMyQRImage(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL any = NO;
    for (NSString *d in JBSMyQRImageDirs()) {
        for (NSString *n in JBSMyQRImageNames()) {
            NSString *p = [d stringByAppendingPathComponent:n];
            if ([fm fileExistsAtPath:p] && [fm removeItemAtPath:p error:NULL]) any = YES;
        }
    }
    return any;
}

/* ---- 配置导入导出 ----
 * 群友之间分享一套调好的配置时，最烦的就是"截图 + 一项项对"。
 * 这里把整个偏好域打成一个短字符串（JQCFG1: + base64 JSON）放进剪贴板，
 * 对方粘回来就还原。激活状态和赞助提示不跟着走，避免白送解锁。 */
static NSString *const kJBSConfigPrefix = @"JQCFG1:";

- (void)jbsImpl_copyConfig:(id)sender {
    NSDictionary *all = (__bridge_transfer NSDictionary *)CFPreferencesCopyMultiple(
        NULL, (__bridge CFStringRef)kDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    NSMutableDictionary *d = [all mutableCopy] ?: [NSMutableDictionary dictionary];
    [d removeObjectForKey:@"Unlocked"];
    [d removeObjectForKey:@"SponsorNoticeShown"];
    NSError *err = nil;
    NSData *js = [NSJSONSerialization dataWithJSONObject:d options:0 error:&err];
    if (!js) {
        message(self, [NSString stringWithFormat:@"打包失败：%@", err.localizedDescription ?: @"未知"]);
        return;
    }
    NSString *payload = [kJBSConfigPrefix stringByAppendingString:
                         [js base64EncodedStringWithOptions:0]];
    UIPasteboard.generalPasteboard.string = payload;
    JBSPrefsLog(@"导出配置：%lu 项，%lu 字符",
                (unsigned long)d.count, (unsigned long)payload.length);
    message(self, [NSString stringWithFormat:
                   @"配置已复制（%lu 项）。粘给对方，他在「导入配置」里粘上就行。",
                   (unsigned long)d.count]);
}

- (void)jbsImpl_importConfig:(id)sender {
    NSString *payload = UIPasteboard.generalPasteboard.string;
    payload = [payload stringByTrimmingCharactersInSet:
               NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![payload hasPrefix:kJBSConfigPrefix]) {
        message(self, @"剪贴板里没有配置文本。先让对方点「导出配置」，再把那段粘过来。");
        return;
    }
    NSString *b64 = [payload substringFromIndex:kJBSConfigPrefix.length];
    NSData *js = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    if (!js) { message(self, @"这段配置不完整，让人重发一次。"); return; }
    id obj = [NSJSONSerialization JSONObjectWithData:js options:0 error:NULL];
    if (![obj isKindOfClass:NSDictionary.class]) {
        message(self, @"这段配置解不开，可能被截断或改坏了。");
        return;
    }
    NSDictionary *d = obj;
    NSUInteger n = 0;
    for (NSString *k in d) {
        if (![k isKindOfClass:NSString.class]) continue;
        if ([k isEqualToString:@"Unlocked"] || [k isEqualToString:@"SponsorNoticeShown"]) continue;
        id v = d[k];
        if ([v isKindOfClass:NSNull.class]) continue;
        JBSPrefStore(k, v);      /* 内部会按类型写盘并 post 通知 */
        n++;
    }
    JBSPrefsLog(@"导入配置：写入 %lu 项", (unsigned long)n);
    [gJBSTable reloadData];
    message(self, [NSString stringWithFormat:
                   @"已导入 %lu 项配置，桌面会立刻刷新短柄。", (unsigned long)n]);
}

- (void)jbsImpl_showGuide:(id)sender {
    message(self, @"【短柄】\n"
                  @"① 桌面边缘有一根短柄（默认右边缘、竖向 46% 位置）。\n"
                  @"② 点一下 = 弹出贴边快捷面板（默认就是这个）。\n"
                  @"③ 打开设置里的「轻扫呼出」后改成：从屏幕边缘往里一划才弹出，"
                  @"点按不再呼出，防边缘误触。\n"
                  @"④ 长按短柄 = 换到另一边；上下拖 = 调高度。\n"
                  @"⑤ 面板里点到哪个执行哪个，点空白处收起。\n"
                  @"⑥ 手电开着、已静音、正在录屏时，面板里对应那行会亮一个小圆点，"
                  @"图标也不再压暗——不用猜现在是什么状态。\n"
                  @"⑦ 长按面板里的「截屏」= 直接进区域截屏；长按「剪贴板」= 清空历史"
                  @"（不用再进设置里清）。\n"
                  @"⑧ 「注销」= 点一下直接注销，没有确认框：屏幕会黑一下转个圈再回来，"
                  @"插件按新配置重新载入；SpringBoard 进程不退出、App 不关、日志不断，"
                  @"改完设置想立刻见效就用它。\n"
                  @"⑨ 设置里可开两个「自定义槽位」，填 App 显示名（微信）、bundle id"
                  @"（com.tencent.xin）或一段 URL / shortcuts://run-shortcut?name=名字。\n"
                  @"⑩ 面板可选「居中显示」，横屏和 iPad 上比贴边顺手。\n"
                  @"⑪ 手指离短柄偏一点就点不中？「呼出触摸宽度」调的是从屏幕边缘往里多少 pt"
                  @"算点中短柄（默认 24，范围 12–96）：往大调更好点中，往小调不挡 App 贴边按钮。\n"
                  @"⑫ 「面板主题」有 9 款：深色玻璃 / 液态玻璃 / 纯黑 OLED / 浅色磨砂 / "
                  @"跟随短柄色 / 霓虹描边 / 日落琥珀 / 雾紫星夜 / 穿越火线怀旧频道。"
                  @"选完回桌面，下次呼出就是新样子。\n"
                  @"⑬ 自定义槽填的是 App 显示名时，首次会后台把名字解析成 bundle id"
                  @"（面板一展开就开始解析），之后每次点都是直接拉起，不再卡；"
                  @"填 bundle id 或链接则一直是秒开。\n\n"
                  @"【剪贴板】\n"
                  @"① 复制过的文字会自动进历史（图片/文件、密码类不记）。\n"
                  @"② 面板里点一条 = 直接粘到当前输入框；长按一条 = 只复制不粘贴。\n"
                  @"③ 左滑一条可固定或删除；顶部可在「全部 / 收藏」之间切换。\n"
                  @"④ 每条下面会标来源 App（微信、Safari…）和时间，翻旧记录好认。\n\n"
                  @"【截图与录屏】\n"
                  @"① 「截屏」走系统截屏；长按「截屏」= 区域截屏，在屏幕上划一个框，"
                  @"抬手即截，✕ 取消，框太小会提示重划。\n"
                  @"② 「录屏」走系统录屏（等同控制中心那个按钮），再点一次停止，"
                  @"视频直接进相册。\n\n"
                  @"【震动】\n"
                  @"「快捷面板样式」里有「震动反馈」开关，默认开。关掉后面板展开、"
                  @"选中、长按、清空都不再震，省电也安静。\n\n"
                  @"【其他】\n"
                  @"扫码/付款/乘车都走各应用自己的 URL scheme，对应应用没装就没反应，属正常。\n"
                  @"一套调好的配置可以在「导出配置」里复制成一段文本，对方用"
                  @"「导入配置」粘回来就还原（激活状态不会跟着走）。\n"
                  @"装完或升级后如果行为不对，先在面板里点一次「注销」（重载插件）；"
                  @"换了新版注入的 App 也需要杀进程重开才生效。");
}

- (void)jbsImpl_joinQQGroup:(id)sender {
    /* 点这一行就直接把 QQ 拉到群名片，不再先弹一句提示。 */
    [self jbsImpl_openQQGroup];
}

#pragma mark - 状态

- (id)readPreferenceValue:(id)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return [specifier propertyForKey:@"default"];
    return JBSPrefValue(key, [specifier propertyForKey:@"default"]);
}

- (void)setPreferenceValue:(id)value specifier:(id)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key.length) return;
    JBSPrefStore(key, value);
    JBSPostChanged();
}


#pragma mark - 异常保护包装

/* 注销方式：三选一，选完立刻生效（桌面侧下次点「注销」就按这个走）。 */
- (void)jbsImpl_pickRespringMode:(id)sender {
    CGFloat cw = 0;
    UIView *card = JBSCardBegin(self, &cw);
    if (!card) return;
    card.bounds = CGRectMake(0, 0, cw, 10);

    CGFloat pad = 18, y = pad;
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cw - pad * 2, 22)];
    t.text = @"注销方式";
    t.font = [UIFont boldSystemFontOfSize:17];
    t.textAlignment = NSTextAlignmentCenter;
    [card addSubview:t];
    y += 26;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(pad, y, cw - pad * 2, 16)];
    sub.text = @"面板里点「注销」时按这个走";
    sub.font = [UIFont systemFontOfSize:12];
    sub.textColor = UIColor.secondaryLabelColor;
    sub.textAlignment = NSTextAlignmentCenter;
    [card addSubview:sub];
    y += 24;

    NSInteger cur = JBSIntPref(@"RespringMode", 0);
    CGFloat rowH = 44;
    NSArray<NSString *> *names = JBSRespringModeNames();
    for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(pad, y + i * rowH, cw - pad * 2, rowH - 4);
        b.tag = i;
        b.backgroundColor = (i == cur) ? [UIColor tertiarySystemFillColor] : UIColor.clearColor;
        b.layer.cornerRadius = 9;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        [b setTitle:JBSRespringModeName(i) forState:UIControlStateNormal];
        [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15
                                             weight:(i == cur) ? UIFontWeightSemibold
                                                               : UIFontWeightRegular];
        if (i == cur) {
            UIImageView *tick = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"]];
            tick.tintColor = UIColor.systemBlueColor;
            tick.frame = CGRectMake(b.bounds.size.width - 30, (b.bounds.size.height - 18) / 2, 18, 18);
            tick.userInteractionEnabled = NO;
            [b addSubview:tick];
        }
        [b addTarget:self action:@selector(jbsRespringModePicked:)
    forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:b];
    }
    y += rowH * names.count + 6;

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(pad, y, cw - pad * 2, 40);
    [close setTitle:@"取消" forState:UIControlStateNormal];
    [close addTarget:self action:@selector(jbsDismissOverlay)
    forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    JBSCardFinish(card, y + 44);
}

- (void)jbsRespringModePicked:(UIButton *)sender {
    NSInteger idx = sender.tag;
    JBSSetIntPref(@"RespringMode", idx);
    JBSPostChanged();
    JBSPrefsLog(@"注销方式 → %ld（%@）", (long)idx, JBSRespringModeName(idx));
    JBSCloseOverlay();
    if (gJBSTable) [gJBSTable reloadData];
    message(self, [NSString stringWithFormat:@"注销方式已设为「%@」。", JBSRespringModeName(idx)]);
}

- (void)pickRespringMode:(id)sender {
    @try { [self jbsImpl_pickRespringMode:sender]; }
    @catch (NSException *e) { JBSPrefsLog(@"注销方式面板抛异常：%@ %@", e.name, e.reason); }
}

- (void)pickCustom1App:(id)sender {
    @try { [self jbsImpl_pickCustomAppForIndex:1]; }
    @catch (NSException *e) { JBSPrefsLog(@"自定义一选应用抛异常：%@ %@", e.name, e.reason); }
}

- (void)pickCustom2App:(id)sender {
    @try { [self jbsImpl_pickCustomAppForIndex:2]; }
    @catch (NSException *e) { JBSPrefsLog(@"自定义二选应用抛异常：%@ %@", e.name, e.reason); }
}

/* 版本变了就弹一次本版更新内容；弹过就记 LastSeenVersion，之后不再打扰。 */
- (void)jbsAutoShowUpdateNotes {
    NSString *cur = JBSChangelogVersion();
    NSString *seen = JBSPrefValue(@"LastSeenVersion", @"");
    if ([seen isKindOfClass:NSString.class] && [seen isEqualToString:cur]) return;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *d in JBSChangelogTable()) {
        if (![d[@"v"] isEqualToString:cur]) continue;
        [lines addObject:d[@"v"]];
        for (NSString *l in (NSArray *)d[@"n"]) {
            [lines addObject:[@"· " stringByAppendingString:l]];
        }
    }
    if (!lines.count) [lines addObject:cur];
    /* 先落盘再弹：用户直接点卡片外面关掉时按钮回调不会走，
     * 那样每次进设置页都会重弹同一版内容。 */
    JBSPrefStore(@"LastSeenVersion", cur);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDomain);
    JBSPrefsLog(@"[prefs] 更新内容弹窗 %@（上次 %@）%lu 行，已记 LastSeenVersion",
                cur, seen.length ? seen : @"无记录", (unsigned long)lines.count);
    JBSShowCard(self, [@"季伯快捷 " stringByAppendingString:cur],
                [lines componentsJoinedByString:@"\n"], @[@"知道了"],
                ^(NSInteger idx) {
        JBSPrefsLog(@"[prefs] 更新说明已确认 %@", cur);
    });
}

- (void)showUpdateNotes:(id)sender {
    /* 只在设置页进程里弹，不碰主插件符号（Preferences 链不到那些全局函数）。 */
    JBSPrefsLog(@"[prefs] 动作 showUpdateNotes");
    NSString *cur = JBSChangelogVersion();
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSDictionary *d in JBSChangelogTable()) {
        if (![d[@"v"] isEqualToString:cur]) continue;
        [lines addObject:d[@"v"]];
        for (NSString *l in (NSArray *)d[@"n"]) {
            [lines addObject:[@"· " stringByAppendingString:l]];
        }
    }
    if (!lines.count) [lines addObject:cur];
    message(self, [lines componentsJoinedByString:@"\n"]);
}

- (void)pickCustom3App:(id)sender {
    @try { [self jbsImpl_pickCustomAppForIndex:3]; }
    @catch (NSException *e) { JBSPrefsLog(@"自定义三选应用抛异常：%@ %@", e.name, e.reason); }
}

- (void)pickCustom4App:(id)sender {
    @try { [self jbsImpl_pickCustomAppForIndex:4]; }
    @catch (NSException *e) { JBSPrefsLog(@"自定义四选应用抛异常：%@ %@", e.name, e.reason); }
}

- (void)pickCustom5App:(id)sender {
    @try { [self jbsImpl_pickCustomAppForIndex:5]; }
    @catch (NSException *e) { JBSPrefsLog(@"自定义五选应用抛异常：%@ %@", e.name, e.reason); }
}

- (void)pickPanelTheme:(id)sender {
    JBSPrefsLog(@"动作 pickPanelTheme 开始");
    @try {
        [self jbsImpl_pickPanelTheme:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 pickPanelTheme 抛异常：%@ %@", e.name, e.reason);
    }
}

- (void)pickHandleColor:(id)sender {
    JBSPrefsLog(@"动作 pickHandleColor 开始");
    @try {
        [self jbsImpl_pickHandleColor:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 pickHandleColor 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)clearClipboard:(id)sender {
    JBSPrefsLog(@"动作 clearClipboard 开始");
    @try {
        [self jbsImpl_clearClipboard:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 clearClipboard 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showStats:(id)sender {
    JBSPrefsLog(@"动作 showStats 开始");
    @try {
        [self jbsImpl_showStats:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showStats 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showLog:(id)sender {
    JBSPrefsLog(@"动作 showLog 开始");
    @try {
        [self jbsImpl_showLog:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showLog 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)editHideApps:(id)sender {
    JBSPrefsLog(@"动作 editHideApps 开始");
    @try {
        [self jbsImpl_editHideApps:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 editHideApps 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)editOrder:(id)sender {
    JBSPrefsLog(@"动作 editOrder 开始");
    @try {
        [self jbsImpl_editOrder:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 editOrder 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)resetHandlePosition:(id)sender {
    JBSPrefsLog(@"动作 resetHandlePosition 开始");
    @try {
        [self jbsImpl_resetHandlePosition:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 resetHandlePosition 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)openNow:(id)sender {
    JBSPrefsLog(@"动作 openNow 开始");
    @try {
        [self jbsImpl_openNow:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 openNow 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showSponsor:(id)sender {
    JBSPrefsLog(@"动作 showSponsor 开始");
    @try {
        [self jbsImpl_showSponsor:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showSponsor 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)showGuide:(id)sender {
    JBSPrefsLog(@"动作 showGuide 开始");
    @try {
        [self jbsImpl_showGuide:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 showGuide 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)joinQQGroup:(id)sender {
    JBSPrefsLog(@"动作 joinQQGroup 开始");
    @try {
        [self jbsImpl_joinQQGroup:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 joinQQGroup 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

/* 作者源：一点直接交给装的越狱商店去添加，用户不用自己敲地址。
 * Sileo 认 sileo://source/<地址>，Zebra 认 zbra://sources/add/<地址>，
 * Cydia 只认分享链。三个挨个试，谁装了谁接住。
 * 注意不能用 canOpenURL 判断：Preferences 进程没声明 scheme 白名单，它会一律返回 NO，
 * 所以直接发，靠 openURL 的完成回调知道到底成没成。 */
- (void)openAuthorRepo:(id)sender {
    JBSPrefsLog(@"动作 openAuthorRepo 开始");
    NSString *repo = @"https://xiaohuoche1.github.io/jibo-repo/";
    NSArray<NSString *> *links = @[
        [@"sileo://source/" stringByAppendingString:repo],
        [@"zbra://sources/add/" stringByAppendingString:repo],
        [@"cydia://url/https://cydia.saurik.com/api/share#?source=" stringByAppendingString:repo],
    ];
    [self jbsTryStoreLink:links index:0 repo:repo];
}

- (void)jbsTryStoreLink:(NSArray<NSString *> *)links index:(NSInteger)i repo:(NSString *)repo {
    UIApplication *app = UIApplication.sharedApplication;
    if (i >= (NSInteger)links.count || !app) {
        JBSPrefsLog(@"作者源：没找到能接这个链接的商店");
        message(self, [@"这台机上没找到 Sileo / Zebra / Cydia。\n源地址：\n"
                       stringByAppendingString:repo]);
        return;
    }
    NSString *link = links[i];
    NSURL *url = [NSURL URLWithString:link];
    SEL open = sel_registerName("openURL:options:completionHandler:");
    if (!url || ![app respondsToSelector:open]) return;
    JBSPrefsLog(@"作者源：试 %@", [link componentsSeparatedByString:@":"].firstObject);
    __weak typeof(self) weakSelf = self;
    ((void (*)(id, SEL, id, id, id))objc_msgSend)(app, open, url, @{},
        ^(BOOL ok) {
            if (ok) {
                JBSPrefsLog(@"作者源：已交给商店添加");
                return;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf jbsTryStoreLink:links index:i + 1 repo:repo];
            });
        });
}

/* 配置导入导出：真正干活的是 jbsImpl_copyConfig: / jbsImpl_importConfig:，
 * 但点击分发找的是「action + ":"」这个名字（copyConfig: / importConfig:）。
 * 1.3.69 之前的日志就是「没有实现 -importConfig:（按钮没接上）」——
 * 少写的这两层包装，两行都没接上，不是配置功能本身的问题。 */
/* 选图：PHPicker（iOS 14+，不需要相册权限，图只在用户在 App 里点了才给）。
 * 设置页进程里拿不到 SDWebImage 之类的东西，全程 objc_msgSend 动态调，
 * 不引 PhotosUI 头文件，省得链接期再多个框架依赖。 */
/* PHPicker 起不来时的兜底：UIImagePickerController 走的是另一条 IPC，
 * 在 Preferences 进程里通常还能用（代价是第一次会弹一次照片权限）。 */
- (BOOL)presentLegacyImagePicker {
    @try {
        Class ipCls = NSClassFromString(@"UIImagePickerController");
        if (!ipCls) return NO;
        NSInteger type = 0; /* UIImagePickerControllerSourceTypePhotoLibrary */
        SEL avail = sel_registerName("isSourceTypeAvailable:");
        if ([(id)ipCls respondsToSelector:avail]) {
            BOOL ok = ((BOOL (*)(id, SEL, NSInteger))objc_msgSend)((id)ipCls, avail, type);
            if (!ok) type = 1; /* savedPhotosAlbum */
        }
        id ip = ((id (*)(id, SEL))objc_msgSend)((id)ipCls, sel_registerName("alloc"));
        ip = ((id (*)(id, SEL))objc_msgSend)(ip, sel_registerName("init"));
        if (!ip) return NO;
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(ip, sel_registerName("setSourceType:"), type);
        ((void (*)(id, SEL, id))objc_msgSend)(ip, sel_registerName("setDelegate:"), self);
        [self presentViewController:ip animated:YES completion:nil];
        JBSPrefsLog(@"收款码：已弹出老式选图（type=%ld）", (long)type);
        return YES;
    } @catch (NSException *e) {
        JBSPrefsLog(@"收款码：老式选图也失败 %@ %@", e.name, e.reason);
        return NO;
    }
}

/* UIImagePickerController 回调 */
- (void)imagePickerController:(id)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *img = nil;
    @try {
        id key = @"UIImagePickerControllerOriginalImage";
        img = [info isKindOfClass:NSDictionary.class] ? info[key] : nil;
        if (![img isKindOfClass:UIImage.class]) img = nil;
    } @catch (NSException *e) { img = nil; }
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(picker,
        sel_registerName("dismissViewControllerAnimated:completion:"), YES, nil);
    if (!img) {
        message(self, @"这张图读不出来，换一张试试。");
        return;
    }
    BOOL ok = JBSSaveMyQRImage(img);
    JBSPrefsLog(@"收款码：老式选图保存 ok=%d", ok);
    message(self, ok ? @"收款码图片已保存。回桌面点面板里的「收款码」就会全屏亮出这张图。"
                     : @"保存失败，检查 /var/mobile/Library/JiboQuick 的权限。");
    JBSPostChanged();
}

- (void)imagePickerControllerDidCancel:(id)picker {
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(picker,
        sel_registerName("dismissViewControllerAnimated:completion:"), YES, nil);
}

- (void)pickMyQRImage:(id)sender {
    JBSPrefsLog(@"动作 pickMyQRImage 开始");
    dlopen("/System/Library/Frameworks/PhotosUI.framework/PhotosUI", RTLD_NOW);
    Class pickerCls = NSClassFromString(@"PHPickerViewController");
    Class cfgCls = NSClassFromString(@"PHPickerConfiguration");
    if (!pickerCls || !cfgCls) {
        message(self, @"这台系统上的选图组件不可用（PHPicker 缺失）。"
                       "可以改用 Filza 把收款码图片放进 /var/mobile/Library/JiboQuick/myqr.png");
        return;
    }
    @try {
        /* 1.3.71 在这里崩过：initWithPhotoLibrary: 传 nil 会踩 PhotoFoundation 的
         * 断言（PFAssertionPolicyAbort → abort，崩溃日志里 faulting thread 就是
         * -[PHPickerConfiguration initWithPhotoLibrary:]），Preferences 直接闪退。
         * 必须给一个真的 PHPhotoLibrary；拿不到就别硬调，改走剪贴板导入。 */
        dlopen("/System/Library/Frameworks/Photos.framework/Photos", RTLD_NOW);
        Class phCls = NSClassFromString(@"PHPhotoLibrary");
        id lib = nil;
        SEL sharedLib = sel_registerName("sharedPhotoLibrary");
        if (phCls && [(id)phCls respondsToSelector:sharedLib]) {
            lib = ((id (*)(id, SEL))objc_msgSend)((id)phCls, sharedLib);
        }
        if (!lib) {
            JBSPrefsLog(@"收款码：拿不到 PHPhotoLibrary，改走 UIImagePickerController");
            if ([self presentLegacyImagePicker]) return;
            message(self, @"相册组件在这台机上起不来。\n可以：相册里打开收款码图片 → 拷贝 → "
                           "回来点「从剪贴板导入收款码」。");
            return;
        }
        id cfg = ((id (*)(id, SEL))objc_msgSend)((id)cfgCls, sel_registerName("alloc"));
        cfg = ((id (*)(id, SEL, id))objc_msgSend)(cfg,
                sel_registerName("initWithPhotoLibrary:"), lib);
        if (!cfg) return;
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(cfg,
            sel_registerName("setSelectionLimit:"), 1);
        Class filterCls = NSClassFromString(@"PHPickerFilter");
        if (filterCls) {
            SEL imgs = sel_registerName("imagesFilter");
            if ([(id)filterCls respondsToSelector:imgs]) {
                id filter = ((id (*)(id, SEL))objc_msgSend)((id)filterCls, imgs);
                if (filter) {
                    ((void (*)(id, SEL, id))objc_msgSend)(cfg, sel_registerName("setFilter:"),
                                                          filter);
                }
            }
        }
        id picker = ((id (*)(id, SEL))objc_msgSend)((id)pickerCls, sel_registerName("alloc"));
        picker = ((id (*)(id, SEL, id))objc_msgSend)(picker,
                    sel_registerName("initWithConfiguration:"), cfg);
        if (!picker) {
            if ([self presentLegacyImagePicker]) return;
            return;
        }
        ((void (*)(id, SEL, id))objc_msgSend)(picker, sel_registerName("setDelegate:"), self);
        [self presentViewController:picker animated:YES completion:nil];
        JBSPrefsLog(@"收款码：已弹出相册选图");
    } @catch (NSException *e) {
        JBSPrefsLog(@"收款码：选图抛异常 %@ %@", e.name, e.reason);
        message(self, @"相册选图打不开，可以用 Filza 把图放到 "
                       "/var/mobile/Library/JiboQuick/myqr.png");
    }
}

/* PHPicker 的回调（按名字被 runtime 调，不依赖 PhotosUI 头） */
- (void)picker:(id)picker didFinishPicking:(NSArray *)results {
    if ([picker respondsToSelector:sel_registerName("dismissViewControllerAnimated:completion:")]) {
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(picker,
            sel_registerName("dismissViewControllerAnimated:completion:"), YES, nil);
    }
    id result = [results isKindOfClass:NSArray.class] ? results.firstObject : nil;
    id provider = result ? ((id (*)(id, SEL))objc_msgSend)(result,
                          sel_registerName("itemProvider")) : nil;
    if (!provider) return;
    JBSPrefsLog(@"收款码：已选图，开始读取");
    SEL load = sel_registerName("loadObjectOfClass:completionHandler:");
    if (![provider respondsToSelector:load]) return;
    __weak typeof(self) weakSelf = self;
    ((void (*)(id, SEL, Class, id))objc_msgSend)(provider, load, UIImage.class,
        ^(id obj, NSError *err) {
            UIImage *img = [obj isKindOfClass:UIImage.class] ? (UIImage *)obj : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!img) {
                    JBSPrefsLog(@"收款码：读图失败 %@", err.localizedDescription);
                    if (weakSelf) message(weakSelf, @"这张图读不出来，换一张试试。");
                    return;
                }
                BOOL ok = JBSSaveMyQRImage(img);
                JBSPrefsLog(@"收款码：保存 %@ (%.0fx%.0f) ok=%d",
                            ok ? @"成功" : @"失败", img.size.width, img.size.height, ok);
                if (weakSelf) {
                    message(weakSelf, ok ? @"收款码图片已保存。回桌面点面板里的「收款码」就会全屏亮出这张图。"
                                         : @"保存失败，检查 /var/mobile/Library/JiboQuick 的权限。");
                }
                JBSPostChanged();
            });
        });
}

- (void)clearMyQRImage:(id)sender {
    JBSPrefsLog(@"动作 clearMyQRImage 开始");
    BOOL had = JBSMyQRImageExistingPath() != nil;
    BOOL ok = JBSRemoveMyQRImage();
    JBSPrefsLog(@"收款码：删除 had=%d ok=%d", had, ok);
    message(self, had ? (ok ? @"已删除收款码图片。" : @"删除失败，可能没有写权限。")
                      : @"现在还没有收款码图片。");
    JBSPostChanged();
}

/* 剪贴板导入：相册里长按收款码图片 → 拷贝 → 回设置页点这一行。
 * 这条路完全不碰 PHPicker 和相册权限，PHPicker 在这台机上出问题时就是它兜底。 */
- (void)pasteMyQRImage:(id)sender {
    JBSPrefsLog(@"动作 pasteMyQRImage 开始");
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    UIImage *img = nil;
    @try {
        img = pb.image;
        if (!img) {
            NSData *d = [pb dataForPasteboardType:@"public.png"];
            if (!d) d = [pb dataForPasteboardType:@"public.jpeg"];
            if (!d) d = [pb dataForPasteboardType:@"public.heic"];
            if (d) img = [UIImage imageWithData:d];
        }
    } @catch (NSException *e) {
        JBSPrefsLog(@"收款码：读剪贴板抛异常 %@ %@", e.name, e.reason);
    }
    if (!img) {
        JBSPrefsLog(@"收款码：剪贴板里没有图片");
        message(self, @"剪贴板里没有图片。\n先在相册里打开收款码图片，长按选「拷贝」，再回这里点一次。");
        return;
    }
    BOOL ok = JBSSaveMyQRImage(img);
    JBSPrefsLog(@"收款码：剪贴板导入 %@ (%.0fx%.0f)",
                ok ? @"成功" : @"失败", img.size.width, img.size.height);
    message(self, ok ? @"收款码图片已保存。回桌面点面板里的「收款码」就会全屏亮出这张图。"
                     : @"保存失败，检查 /var/mobile/Library/JiboQuick 的写权限。");
    JBSPostChanged();
}

- (void)checkMyQRImage:(id)sender {
    NSString *p = JBSMyQRImageExistingPath();
    UIImage *img = p.length ? [UIImage imageWithContentsOfFile:p] : nil;
    if (img) {
        NSString *size = [NSString stringWithFormat:@"%.0f×%.0f", img.size.width, img.size.height];
        JBSPrefsLog(@"收款码：检查 -> 有图 %@ %@", p, size);
        message(self, [NSString stringWithFormat:
                       @"已设置收款码图片：%@（%@）。\n回桌面点面板里的「收款码」，会全屏亮出这张图。",
                       p.lastPathComponent, size]);
        return;
    }
    JBSPrefsLog(@"收款码：检查 -> 没有图（扫了 %lu 个目录）",
                (unsigned long)JBSMyQRImageDirs().count);
    message(self, @"还没有收款码图片。点「选一张收款码图片」从相册挑一张即可。");
}

- (void)copyConfig:(id)sender {
    JBSPrefsLog(@"动作 copyConfig 开始");
    @try {
        [self jbsImpl_copyConfig:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 copyConfig 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)importConfig:(id)sender {
    JBSPrefsLog(@"动作 importConfig 开始");
    @try {
        [self jbsImpl_importConfig:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 importConfig 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

- (void)activateLicense:(id)sender {
    JBSPrefsLog(@"动作 activateLicense 开始");
    @try {
        [self jbsImpl_activateLicense:sender];
    } @catch (NSException *e) {
        JBSPrefsLog(@"动作 activateLicense 抛异常：%@ %@", e.name, e.reason);
        message(self, [NSString stringWithFormat:@"这个操作出错了：%@\n（已写进运行日志）",
                       e.reason ?: @"未知原因"]);
    }
}

@end

/* ------------------------------------------------------------------
 * 真正的入口类。
 *
 * Info.plist 的 NSPrincipalClass 和 Root.plist 的 detail 一直写的是
 * JiboQuickPrefsController，但代码里只有 JBSQuickPrefsController ——
 * 名字对不上时 Preferences 只能自己"猜"bundle 里哪个控制器是入口。
 * 1.2.x 里 bundle 只此一个控制器，猜也算猜对；1.3.1 加进应用选择器
 * （又一个 UIViewController 子类）之后就被猜错，点设置项直接
 * unrecognized selector → 设置闪退。
 *
 * 所以把这个名字实打实实现出来：继承主控制器，行为完全一致。
 * ------------------------------------------------------------------ */
@interface JiboQuickPrefsController : JBSQuickPrefsController
@end

@implementation JiboQuickPrefsController
@end

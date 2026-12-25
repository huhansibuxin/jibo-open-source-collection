//
//  CamReplacePrefListController.m —— 拍照替换 设置页
//
//  页面分四组：
//    基础     总开关
//    替换素材  选视频 / 选图片（图片自动转 5 秒视频）、清除素材，组脚注显示当前素材
//    替换内容  拍照替换、录像/扫码替换、填充方式、空闲灌帧
//    关于     赞助（弹收款码）、加入 QQ 群、添加作者源（点一下跳 Sileo 加源）、恢复默认
//
//  说明：这个页面跑在 Preferences 进程里，不链接主 dylib 的任何符号；
//  素材写到 /var/mobile/Library/JiboCamReplace，并同步写进每个 /.jbroot-* 目录
//  （隐根下设置页与注入进程看到的 /var/mobile 不是同一份）。
//

#import "CamReplacePrefListController.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreMedia/CoreMedia.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>

static NSString *const kJBCamDomain = @"com.jiboteng.camreplace";
static NSString *const kJBCamMediaDir = @"/var/mobile/Library/JiboCamReplace";
static NSString *const kJBCamDefaultName = @"source.mov";
static NSString *const kJBCamChangedNote = @"com.jiboteng.camreplace.prefs.changed";

#pragma mark - 偏好 / 目录工具

static NSUserDefaults *JBCamPrefs(void) {
    return [[NSUserDefaults alloc] initWithSuiteName:kJBCamDomain];
}

static void JBCamPostChanged(void) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kJBCamChangedNote,
                                         NULL, NULL, true);
}

/// 真实的 / 加上所有 /.jbroot-xxxx（无根机器通常只有 "/"）
static NSArray<NSString *> *JBCamRoots(void) {
    NSMutableArray *roots = [NSMutableArray arrayWithObject:@"/"];
    NSArray *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/" error:NULL];
    for (NSString *n in entries) {
        if ([n hasPrefix:@".jbroot-"]) [roots addObject:[@"/" stringByAppendingString:n]];
    }
    return roots;
}

static NSString *JBCamPathUnderRoot(NSString *root, NSString *path) {
    if ([root isEqual:@"/"]) return path;
    NSString *rel = [path hasPrefix:@"/"] ? [path substringFromIndex:1] : path;
    return [root stringByAppendingPathComponent:rel];
}

static NSString *JBCamDirForRoot(NSString *root) {
    return JBCamPathUnderRoot(root, kJBCamMediaDir);
}

static void JBCamRemoveAllMediaNamed(NSString *name) {
    for (NSString *root in JBCamRoots()) {
        NSString *dir = JBCamDirForRoot(root);
        NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *f in files) {
            // 同名、以及同源但扩展名不同的历史文件（source.mp4 / source.MOV 等）一并清掉
            if ([f hasPrefix:@"source."] || [f isEqual:name]) {
                [[NSFileManager defaultManager] removeItemAtPath:[dir stringByAppendingPathComponent:f]
                                                           error:NULL];
            }
        }
    }
}

/// 把 src 复制成 name，写到真实根 + 每个 jbroot；返回成功写入的第一个绝对路径
static NSString *JBCamInstallFile(NSURL *src, NSString *name, NSError **outErr) {
    NSString *firstPath = nil;
    BOOL anyOK = NO;
    for (NSString *root in JBCamRoots()) {
        NSString *dir = JBCamDirForRoot(root);
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *dst = [dir stringByAppendingPathComponent:name];
        [[NSFileManager defaultManager] removeItemAtPath:dst error:NULL];
        NSError *e = nil;
        if ([[NSFileManager defaultManager] copyItemAtURL:src toURL:[NSURL fileURLWithPath:dst] error:&e]) {
            anyOK = YES;
            if (!firstPath) firstPath = [kJBCamMediaDir stringByAppendingPathComponent:name];
        } else if (outErr) {
            *outErr = e;
        }
        // 目录权限：保证注入进程（同样是 mobile 用户）能读
        [[NSFileManager defaultManager] setAttributes:@{ NSFilePosixPermissions : @(0755) }
                                         ofItemAtPath:dir error:NULL];
    }
    return anyOK ? firstPath : nil;
}

static NSString *JBCamSizeText(NSString *path) {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    unsigned long long bytes = [attrs fileSize];
    if (bytes <= 0) return @"";
    if (bytes < 1024ULL * 1024ULL) return [NSString stringWithFormat:@"%.0f KB", bytes / 1024.0];
    return [NSString stringWithFormat:@"%.1f MB", bytes / (1024.0 * 1024.0)];
}

/// 当前素材描述（脚注用）：优先偏好里记的路径，其次默认 source.mov
static NSString *JBCamCurrentMediaText(void) {
    NSUserDefaults *d = JBCamPrefs();
    NSString *p = [d stringForKey:@"MediaPath"];
    NSArray<NSString *> *roots = JBCamRoots();
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    if (p.length) [cands addObject:p];
    [cands addObject:[kJBCamMediaDir stringByAppendingPathComponent:kJBCamDefaultName]];

    for (NSString *c in cands) {
        for (NSString *root in roots) {
            NSString *full = JBCamPathUnderRoot(root, c);
            if ([[NSFileManager defaultManager] fileExistsAtPath:full]) {
                NSString *size = JBCamSizeText(full);
                return size.length
                    ? [NSString stringWithFormat:@"当前素材：%@（%@）", full.lastPathComponent, size]
                    : [NSString stringWithFormat:@"当前素材：%@", full.lastPathComponent];
            }
        }
    }
    return @"当前素材：未选择（先点上面「选择视频 / 图片」）";
}

#pragma mark - 图片转视频（AVAssetWriter，5 秒 30fps）

static BOOL JBCamWriteStillAsMovie(UIImage *image, NSString *outPath) {
    if (!image) return NO;
    CGSize src = image.size;
    if (src.width < 4 || src.height < 4) return NO;

    CGFloat scale = MIN(1.0, 1280.0 / MAX(src.width, src.height));
    NSInteger w = ((NSInteger)lround(src.width * scale)) & ~1;
    NSInteger h = ((NSInteger)lround(src.height * scale)) & ~1;
    if (w < 16 || h < 16) return NO;

    // 先把 UIImage 归一化成不带宽高方向的正图
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h)];
    UIImage *flat = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [image drawInRect:CGRectMake(0, 0, w, h)];
    }];
    CGImageRef cg = flat.CGImage;
    if (!cg) return NO;

    [[NSFileManager defaultManager] removeItemAtPath:outPath error:NULL];
    NSError *err = nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:outPath]
                                                     fileType:AVFileTypeQuickTimeMovie error:&err];
    if (!writer) return NO;

    NSDictionary *settings = @{
        AVVideoCodecKey : AVVideoCodecTypeH264,
        AVVideoWidthKey : @(w),
        AVVideoHeightKey : @(h),
        AVVideoCompressionPropertiesKey : @{ AVVideoAverageBitRateKey : @((NSInteger)(w * h * 3)) },
    };
    AVAssetWriterInput *input =
        [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    input.expectsMediaDataInRealTime = NO;

    NSDictionary *attrs = @{
        (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
        (id)kCVPixelBufferWidthKey : @(w),
        (id)kCVPixelBufferHeightKey : @(h),
    };
    AVAssetWriterInputPixelBufferAdaptor *adaptor =
        [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
                                                                         sourcePixelBufferAttributes:attrs];
    if (![writer canAddInput:input]) return NO;
    [writer addInput:input];
    if (![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:kCMTimeZero];

    const int fps = 30, frames = 150;   // 5 秒
    __block BOOL failed = NO;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);

    [input requestMediaDataWhenReadyOnQueue:dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0)
                                usingBlock:^{
        int f = 0;
        while (f < frames) {
            if (!input.isReadyForMoreMediaData) { [NSThread sleepForTimeInterval:0.004]; continue; }
            CVPixelBufferRef pb = NULL;
            if (adaptor.pixelBufferPool) {
                CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &pb);
            }
            if (!pb) { failed = YES; break; }

            CVPixelBufferLockBaseAddress(pb, 0);
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(pb), w, h, 8,
                                                     CVPixelBufferGetBytesPerRow(pb), cs,
                                                     kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
            if (ctx) {
                // CG 原点在左下，视频帧在左上：翻转一次再画
                CGContextTranslateCTM(ctx, 0, h);
                CGContextScaleCTM(ctx, 1, -1);
                CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
                CGContextRelease(ctx);
            }
            CGColorSpaceRelease(cs);
            CVPixelBufferUnlockBaseAddress(pb, 0);

            if (![adaptor appendPixelBuffer:pb withPresentationTime:CMTimeMake(f, fps)]) failed = YES;
            CVPixelBufferRelease(pb);
            if (failed) break;
            f++;
        }
        [input markAsFinished];
        [writer finishWritingWithCompletionHandler:^{
            dispatch_semaphore_signal(sem);
        }];
    }];

    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)));
    BOOL ok = (!failed && writer.status == AVAssetWriterStatusCompleted);
    if (!ok) {
        NSLog(@"[拍照替换设置] 图片转视频失败 status=%ld err=%@", (long)writer.status, writer.error);
        [[NSFileManager defaultManager] removeItemAtPath:outPath error:NULL];
    }
    return ok;
}

#pragma mark - 控制器

@interface CamReplacePrefListController ()
@property (nonatomic, strong) UIView *jbBusyOverlay;
- (void)jb_refreshMediaFooter;
- (void)jb_showBusy:(NSString *)text;
- (void)jb_hideBusy;
- (void)jb_message:(NSString *)text;
- (void)jb_openURLList:(NSArray<NSString *> *)urls index:(NSUInteger)index;
- (void)jb_reloadAll;
- (void)jb_presentPicker;
- (void)jb_presentLegacyPicker;
- (void)jb_importItemProvider:(id)provider;
- (void)jb_handleImportResult:(NSString *)path error:(NSError *)err;
- (void)jb_convertAndSaveStill:(UIImage *)img;
@end

@implementation CamReplacePrefListController

- (id)specifiers {
    if (_specifiers == nil) {
        _specifiers = [[self loadSpecifiersFromPlistName:@"Root" target:self] mutableCopy];
    }
    return _specifiers;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self jb_refreshMediaFooter];
}

- (void)jb_refreshMediaFooter {
    PSSpecifier *group = [self specifierForID:@"mediaGroup"];
    if (!group) return;
    [group setProperty:JBCamCurrentMediaText() forKey:@"footerText"];
    @try { [self reloadSpecifier:group]; } @catch (NSException *e) {}
}

#pragma mark 素材选择

- (void)selectMedia {
    [self jb_presentPicker];
}

- (void)jb_presentPicker {
    Class pickerCls = NSClassFromString(@"PHPickerViewController");
    Class cfgCls = NSClassFromString(@"PHPickerConfiguration");
    if (!pickerCls || !cfgCls) {
        [self jb_presentLegacyPicker];
        return;
    }
    @try {
        // initWithPhotoLibrary: 传 nil 会踩 PhotoFoundation 断言（Preferences 直接闪退），必须给真库
        dlopen("/System/Library/Frameworks/Photos.framework/Photos", RTLD_NOW);
        Class phCls = NSClassFromString(@"PHPhotoLibrary");
        id lib = nil;
        SEL sharedLib = sel_registerName("sharedPhotoLibrary");
        if (phCls && [(id)phCls respondsToSelector:sharedLib]) {
            lib = ((id (*)(id, SEL))objc_msgSend)((id)phCls, sharedLib);
        }
        if (!lib) { [self jb_presentLegacyPicker]; return; }

        id cfg = ((id (*)(id, SEL))objc_msgSend)((id)cfgCls, sel_registerName("alloc"));
        cfg = ((id (*)(id, SEL, id))objc_msgSend)(cfg, sel_registerName("initWithPhotoLibrary:"), lib);
        if (!cfg) return;
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(cfg, sel_registerName("setSelectionLimit:"), 1);

        // 视频 + 图片都要能选
        Class filterCls = NSClassFromString(@"PHPickerFilter");
        if (filterCls) {
            SEL imgSel = sel_registerName("imagesFilter");
            SEL movSel = sel_registerName("videosFilter");
            id imgF = [(id)filterCls respondsToSelector:imgSel]
                          ? ((id (*)(id, SEL))objc_msgSend)((id)filterCls, imgSel) : nil;
            id movF = [(id)filterCls respondsToSelector:movSel]
                          ? ((id (*)(id, SEL))objc_msgSend)((id)filterCls, movSel) : nil;
            id filter = nil;
            if (imgF && movF) {
                SEL any = sel_registerName("anyFilterMatchingSubfilters:");
                if ([(id)filterCls respondsToSelector:any]) {
                    filter = ((id (*)(id, SEL, id))objc_msgSend)((id)filterCls, any, @[imgF, movF]);
                }
            }
            if (!filter) filter = imgF ?: movF;
            if (filter) ((void (*)(id, SEL, id))objc_msgSend)(cfg, sel_registerName("setFilter:"), filter);
        }

        id picker = ((id (*)(id, SEL))objc_msgSend)((id)pickerCls, sel_registerName("alloc"));
        picker = ((id (*)(id, SEL, id))objc_msgSend)(picker, sel_registerName("initWithConfiguration:"), cfg);
        if (!picker) { [self jb_presentLegacyPicker]; return; }
        ((void (*)(id, SEL, id))objc_msgSend)(picker, sel_registerName("setDelegate:"), self);
        [self presentViewController:picker animated:YES completion:nil];
    } @catch (NSException *e) {
        NSLog(@"[拍照替换设置] PHPicker 异常 %@ %@", e.name, e.reason);
        [self jb_presentLegacyPicker];
    }
}

/// 兜底：老式选图/选视频（第一次会要一次相册权限）
- (void)jb_presentLegacyPicker {
    Class ipCls = NSClassFromString(@"UIImagePickerController");
    if (!ipCls) {
        [self jb_message:@"这台机器上的相册选择组件起不来。\n可以用 Filza 把视频放到 /var/mobile/Library/JiboCamReplace/source.mov 再回来开总开关。"];
        return;
    }
    @try {
        NSInteger type = 0;  // photoLibrary
        SEL avail = sel_registerName("isSourceTypeAvailable:");
        if ([(id)ipCls respondsToSelector:avail]) {
            if (!((BOOL (*)(id, SEL, NSInteger))objc_msgSend)((id)ipCls, avail, type)) type = 1;  // savedPhotos
        }
        id ip = ((id (*)(id, SEL))objc_msgSend)((id)ipCls, sel_registerName("alloc"));
        ip = ((id (*)(id, SEL))objc_msgSend)(ip, sel_registerName("init"));
        if (!ip) return;
        ((void (*)(id, SEL, NSInteger))objc_msgSend)(ip, sel_registerName("setSourceType:"), type);
        SEL setTypes = sel_registerName("setMediaTypes:");
        if ([(id)ip respondsToSelector:setTypes]) {
            ((void (*)(id, SEL, id))objc_msgSend)(ip, setTypes, @[@"public.movie", @"public.image"]);
        }
        ((void (*)(id, SEL, id))objc_msgSend)(ip, sel_registerName("setDelegate:"), self);
        [self presentViewController:ip animated:YES completion:nil];
    } @catch (NSException *e) {
        [self jb_message:@"相册选择打不开。可以用 Filza 把视频放到 /var/mobile/Library/JiboCamReplace/source.mov。"];
    }
}

/// PHPicker 回调
- (void)picker:(id)picker didFinishPicking:(NSArray *)results {
    SEL dismiss = sel_registerName("dismissViewControllerAnimated:completion:");
    if ([picker respondsToSelector:dismiss]) {
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(picker, dismiss, YES, nil);
    }
    id result = [results isKindOfClass:NSArray.class] ? results.firstObject : nil;
    id provider = result ? ((id (*)(id, SEL))objc_msgSend)(result, sel_registerName("itemProvider")) : nil;
    if (!provider) return;
    [self jb_importItemProvider:provider];
}

/// UIImagePickerController 回调
- (void)imagePickerController:(id)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    SEL dismiss = sel_registerName("dismissViewControllerAnimated:completion:");
    if ([picker respondsToSelector:dismiss]) {
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(picker, dismiss, YES, nil);
    }
    if (![info isKindOfClass:NSDictionary.class]) return;

    id url = info[@"UIImagePickerControllerMediaURL"];
    if ([url isKindOfClass:NSURL.class]) {
        [self jb_showBusy:@"正在导入视频…"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSError *err = nil;
            NSString *ext = [((NSURL *)url).pathExtension lowercaseString];
            if (!ext.length) ext = @"mov";
            NSString *path = JBCamInstallFile((NSURL *)url,
                                             [@"source." stringByAppendingString:ext], &err);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self jb_hideBusy];
                [self jb_handleImportResult:path error:err];
            });
        });
        return;
    }
    UIImage *img = info[@"UIImagePickerControllerOriginalImage"];
    if ([img isKindOfClass:UIImage.class]) {
        [self jb_convertAndSaveStill:img];
    }
}

/// 从 itemProvider 里拿视频或图片
- (void)jb_importItemProvider:(id)provider {
    SEL hasSel = sel_registerName("hasItemConformingToTypeIdentifier:");
    BOOL hasMovie = NO, hasImage = NO;
    if ([provider respondsToSelector:hasSel]) {
        hasMovie = ((BOOL (*)(id, SEL, id))objc_msgSend)(provider, hasSel, @"public.movie");
        hasImage = ((BOOL (*)(id, SEL, id))objc_msgSend)(provider, hasSel, @"public.image");
    }

    if (hasMovie) {
        SEL loadFile = sel_registerName("loadFileRepresentationForTypeIdentifier:completionHandler:");
        if ([provider respondsToSelector:loadFile]) {
            [self jb_showBusy:@"正在导入视频…"];
            ((void (*)(id, SEL, id, id))objc_msgSend)(provider, loadFile, @"public.movie",
                ^(NSURL *url, NSError *error) {
                // 这个 url 是临时文件，回调和返回后即失效：必须先复制成自己的副本
                NSString *tmpCopy = nil;
                if ([url isKindOfClass:NSURL.class]) {
                    NSString *ext = [url.pathExtension lowercaseString];
                    if (!ext.length) ext = @"mov";
                    tmpCopy = [NSTemporaryDirectory() stringByAppendingPathComponent:
                                  [NSString stringWithFormat:@"jbcam_src_%@.%@",
                                   [[NSUUID UUID] UUIDString], ext]];
                    [[NSFileManager defaultManager] copyItemAtURL:url
                                                            toURL:[NSURL fileURLWithPath:tmpCopy]
                                                            error:NULL];
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!tmpCopy) {
                        [self jb_hideBusy];
                        [self jb_message:@"这段视频读不出来，换一段试试。"];
                        return;
                    }
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                        NSError *err = nil;
                        NSString *ext = [tmpCopy pathExtension];
                        NSString *name = [@"source." stringByAppendingString:
                                              (ext.length ? ext : @"mov")];
                        NSString *path = JBCamInstallFile([NSURL fileURLWithPath:tmpCopy], name, &err);
                        [[NSFileManager defaultManager] removeItemAtPath:tmpCopy error:NULL];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [self jb_hideBusy];
                            [self jb_handleImportResult:path error:err];
                        });
                    });
                });
            });
            return;
        }
    }

    if (hasImage) {
        SEL loadObj = sel_registerName("loadObjectOfClass:completionHandler:");
        if ([provider respondsToSelector:loadObj]) {
            [self jb_showBusy:@"正在处理图片…"];
            ((void (*)(id, SEL, Class, id))objc_msgSend)(provider, loadObj, UIImage.class,
                ^(id obj, NSError *err) {
                UIImage *img = [obj isKindOfClass:UIImage.class] ? (UIImage *)obj : nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!img) {
                        [self jb_hideBusy];
                        [self jb_message:@"这张图读不出来，换一张试试。"];
                        return;
                    }
                    [self jb_convertAndSaveStill:img];
                });
            });
            return;
        }
    }

    [self jb_message:@"没拿到可用的素材，换一个再试。"];
}

/// 图片 → 5 秒视频 → 写盘
- (void)jb_convertAndSaveStill:(UIImage *)img {
    [self jb_showBusy:@"正在把图片转成视频…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"jbcam_%@.mov", [[NSUUID UUID] UUIDString]]];
        BOOL converted = JBCamWriteStillAsMovie(img, tmp);
        NSString *path = nil;
        NSError *err = nil;
        if (converted) {
            path = JBCamInstallFile([NSURL fileURLWithPath:tmp], kJBCamDefaultName, &err);
        }
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self jb_hideBusy];
            if (!converted) {
                [self jb_message:@"图片转视频失败（这台机器的编码器没接受）。改选一段视频试试。"];
                return;
            }
            [self jb_handleImportResult:path error:err];
        });
    });
}

/// 落盘完成后：写偏好、清旧文件、通知注入侧、刷脚注
- (void)jb_handleImportResult:(NSString *)path error:(NSError *)err {
    if (!path.length) {
        [self jb_message:err
            ? [NSString stringWithFormat:@"素材保存失败：%@", err.localizedDescription]
            : @"素材保存失败，检查 /var/mobile/Library/JiboCamReplace 的权限。"];
        return;
    }
    NSUserDefaults *d = JBCamPrefs();
    // 换素材了：旧扩展名的文件先清掉，避免两个 source.* 同时存在
    NSString *keep = path.lastPathComponent;
    for (NSString *root in JBCamRoots()) {
        NSString *dir = JBCamDirForRoot(root);
        for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
            if ([f hasPrefix:@"source."] && ![f isEqual:keep]) {
                [[NSFileManager defaultManager] removeItemAtPath:[dir stringByAppendingPathComponent:f]
                                                           error:NULL];
            }
        }
    }
    [d setObject:path forKey:@"MediaPath"];
    [d synchronize];
    JBCamPostChanged();
    [self jb_refreshMediaFooter];
    [self jb_message:@"素材已保存。回到微信 / 相机 App 打开摄像头，取景框和拍出来的照片就会是这段画面。"];
}

- (void)clearMedia {
    JBCamRemoveAllMediaNamed(kJBCamDefaultName);
    NSUserDefaults *d = JBCamPrefs();
    [d removeObjectForKey:@"MediaPath"];
    [d synchronize];
    JBCamPostChanged();
    [self jb_refreshMediaFooter];
    [self jb_message:@"已清除素材。注入侧现在不会替换画面。"];
}

#pragma mark 赞助 / QQ 群 / 作者源

- (void)showSponsor {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [backdrop addTarget:self action:@selector(closeSponsorPanel)
       forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"赞助一下（喝杯饮料）";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIImage *qrImage = [UIImage imageNamed:@"SponsorQR.png"
                                  inBundle:[NSBundle bundleForClass:[self class]]
             compatibleWithTraitCollection:nil];
    UIImageView *qr = [[UIImageView alloc] initWithImage:qrImage];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 8.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] init];
    hint.text = qrImage ? @"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款"
                        : @"收款码图片缺失，请重新安装插件后再试";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(closeSponsorPanel)
    forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    // 收款码 504×537：按真实宽高比给高度，别硬套 272 让图片上下留白
    CGFloat qrW = 200.0;
    CGFloat qrH = qrImage.size.width > 0 ? qrW * qrImage.size.height / qrImage.size.width : 272.0;
    if (qrH < 120.0) qrH = 120.0;
    if (qrH > 320.0) qrH = 320.0;

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],

        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],

        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:qrW],
        [qr.heightAnchor constraintEqualToConstant:qrH],

        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [self presentViewController:vc animated:YES completion:nil];
}

- (void)closeSponsorPanel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

/// 添加作者源：优先 Sileo，其次 Zebra，最后退回网页
- (void)openRepo {
    NSString *repo = @"https://xiaohuoche1.github.io/jibo-repo/";
    NSArray<NSString *> *candidates = @[
        [NSString stringWithFormat:@"sileo://source/%@", repo],
        [NSString stringWithFormat:@"zbra://sources/add/%@", repo],
        repo
    ];
    [self jb_openURLList:candidates index:0];
}

- (void)jb_openURLList:(NSArray<NSString *> *)urls index:(NSUInteger)index {
    if (index >= urls.count) return;
    NSURL *u = [NSURL URLWithString:urls[index]];
    if (!u) { [self jb_openURLList:urls index:index + 1]; return; }
    [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:^(BOOL ok) {
        if (!ok) [self jb_openURLList:urls index:index + 1];
    }];
}

/// 加入 QQ 群：优先群名片深链，失败退回网页
- (void)joinQQGroup {
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal"
                                     @"&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (qq) {
        [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
            if (!ok) {
                NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
                if (web) [[UIApplication sharedApplication] openURL:web
                                                            options:@{}
                                                  completionHandler:nil];
            }
        }];
    }
}

- (void)resetDefaults:(id)sender {
    NSUserDefaults *d = JBCamPrefs();
    for (NSString *key in @[@"Enabled", @"ReplacePhoto", @"ReplaceVideo",
                            @"FillMode", @"PumpWhenIdle", @"MediaPath", @"FrameInterval"]) {
        [d removeObjectForKey:key];
    }
    [d synchronize];
    JBCamPostChanged();
    [self jb_refreshMediaFooter];
    [self jb_reloadAll];
    [self jb_message:@"已恢复默认设置（已选素材文件保留）。"];
}

#pragma mark 小工具

- (void)jb_showBusy:(NSString *)text {
    if (self.jbBusyOverlay) return;
    UIView *overlay = [[UIView alloc] initWithFrame:self.view.bounds];
    overlay.backgroundColor = [UIColor colorWithWhite:0 alpha:0.12];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 200, 88)];
    box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.78];
    box.layer.cornerRadius = 12.0;
    box.layer.masksToBounds = YES;
    box.center = CGPointMake(CGRectGetMidX(overlay.bounds), CGRectGetMidY(overlay.bounds));
    box.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                           UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;

    UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc]
        initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    sp.color = [UIColor whiteColor];
    sp.center = CGPointMake(100, 30);
    [sp startAnimating];
    [box addSubview:sp];

    UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(10, 50, 180, 30)];
    lab.text = text;
    lab.textColor = [UIColor whiteColor];
    lab.font = [UIFont systemFontOfSize:13];
    lab.textAlignment = NSTextAlignmentCenter;
    lab.tag = 1001;
    [box addSubview:lab];

    [overlay addSubview:box];
    [self.view addSubview:overlay];
    self.jbBusyOverlay = overlay;
}

- (void)jb_hideBusy {
    [self.jbBusyOverlay removeFromSuperview];
    self.jbBusyOverlay = nil;
}

- (void)jb_message:(NSString *)text {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"拍照替换"
                                                               message:text
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

/// 让 PSListController 重新读一遍偏好（恢复默认后刷新表格上的开关）
- (void)jb_reloadAll {
    _specifiers = nil;
    [self reloadSpecifiers];
}

@end

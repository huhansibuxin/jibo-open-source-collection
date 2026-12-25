// 拍照替换 —— 用相册素材替换摄像头画面（预览 / 录像 / 拍照）
// 依赖：AVFoundation、CoreMedia、CoreVideo、QuartzCore、CoreImage、ImageIO、UIKit
// 不使用 libsubstrate：所有 hook 走 method_setImplementation / class_addMethod，
// 这样 rootless（/var/jb）与 roothide（.jbroot-*）下都不会因为 substrate 库路径差异加载失败。

#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>

#import "JBCamReplace.h"

#pragma mark - 全局状态

static NSFileManager              *g_fileMgr      = nil;
static AVSampleBufferDisplayLayer *g_fakeLayer    = nil;
static AVAssetReader              *g_reader       = nil;
static AVAssetReaderTrackOutput   *g_outARGB      = nil;
static AVAssetReaderTrackOutput   *g_outV024      = nil;
static AVAssetReaderTrackOutput   *g_outF024      = nil;
static CMSampleBufferRef           g_cachedFrame  = NULL;
static BOOL                        g_replacing    = NO;
static CFTimeInterval              g_readerBuiltAt= 0;
static BOOL                        g_readerReady  = NO;
static NSString                   *g_mediaPath    = nil;   // 解析后的素材绝对路径
static double                      g_sessionStart = 0;
static BOOL                        g_sessionRunning = NO;
static NSTimeInterval              g_lastFrameTime = 0;
static NSInteger                   g_lastPosition  = -1;

static NSMutableSet *g_hookedPhotoDelegateClasses  = nil;
static NSMutableSet *g_hookedSampleDelegateClasses = nil;

static NSMutableDictionary<NSString *, NSValue *> *g_origPhotoPD = nil;
static NSMutableDictionary<NSString *, NSValue *> *g_origPhotoSB = nil;
static NSMutableDictionary<NSString *, NSValue *> *g_origSample   = nil;

static dispatch_source_t g_pumpTimer = nil;
static __weak CALayer   *g_pumpHost  = nil;

static JBCamReplaceConfig *g_cfg = nil;

#define kJBFourCC_v024 ((FourCharCode)0x76303234)   /* 'v024' */
#define kJBFourCC_f024 ((FourCharCode)0x66303234)   /* 'f024' */

#pragma mark - hook 注入（替代 MSHookMessageEx）

/// 把 cls 上的 sel 换成 hook，返回原实现。
/// 方法来自父类时用 class_addMethod 在子类上建一个覆盖实现，避免改到父类（原版 MSHookMessageEx 同样语义）。
static IMP JBHook(Class cls, SEL sel, IMP hook) {
    if (!cls || !sel || !hook) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) {
        // 类上完全没有这个方法：补一个（参数签名按通用 objc 方法处理有风险，直接放弃）
        return NULL;
    }
    IMP cur = method_getImplementation(m);
    const char *types = method_getTypeEncoding(m);
    if (class_addMethod(cls, sel, hook, types)) {
        // 说明方法继承自父类，class_addMethod 成功 = 子类新实现已生效，原实现是父类那份
        return cur;
    }
    return method_setImplementation(m, hook);
}

#pragma mark - 素材路径（rootless / roothide 双视野）

/// 当前进程能看到的候选根：真实的 /，以及所有 /.jbroot-xxxx
static NSArray<NSString *> *JBRoots(void) {
    NSMutableArray *roots = [NSMutableArray arrayWithObject:@"/"];
    NSArray *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@"/" error:NULL];
    for (NSString *n in entries) {
        if ([n hasPrefix:@".jbroot-"]) {
            [roots addObject:[@"/" stringByAppendingString:n]];
        }
    }
    return roots;
}

/// 把 path 换成某个根下的对应路径（"/var/a" → "/.jbroot-xx/var/a"）
static NSString *JBPathUnderRoot(NSString *root, NSString *path) {
    if ([root isEqual:@"/"]) return path;
    NSString *rel = [path hasPrefix:@"/"] ? [path substringFromIndex:1] : path;
    return [root stringByAppendingPathComponent:rel];
}

/// 在真实根与每个 jbroot 里找素材：命中哪个就用哪个
static NSString *JBResolveMediaPath(NSString *prefPath) {
    NSString *candidates[2];
    NSUInteger count = 0;
    if (prefPath.length) candidates[count++] = prefPath;
    candidates[count++] = [kJBMediaDir stringByAppendingPathComponent:kJBDefaultMediaName];

    NSArray *roots = JBRoots();
    for (NSUInteger i = 0; i < count; i++) {
        NSString *p = candidates[i];
        for (NSString *root in roots) {
            NSString *full = JBPathUnderRoot(root, p);
            if ([[NSFileManager defaultManager] fileExistsAtPath:full]) return full;
        }
    }
    return nil;
}

static void JBRefreshConfig(void) {
    g_cfg = [JBCamReplaceConfig loadFromDisk];
    g_mediaPath = JBResolveMediaPath(g_cfg.mediaPath);
}

static BOOL JBReplacementActive(void) {
    if (!g_cfg) JBRefreshConfig();
    if (!g_cfg.enabled) return NO;
    if (!g_mediaPath) { g_mediaPath = JBResolveMediaPath(g_cfg.mediaPath); }
    if (!g_mediaPath) return NO;
    if (!g_fileMgr) g_fileMgr = [NSFileManager defaultManager];
    return [g_fileMgr fileExistsAtPath:g_mediaPath];
}

#pragma mark - 几何

static void JBApplyGeometry(AVSampleBufferDisplayLayer *layer, CALayer *host,
                            CGSize videoSize, NSInteger orientation) {
    if (!layer || !host) return;
    CGRect bounds = host.bounds;
    layer.frame = bounds;
    if (!g_cfg) JBRefreshConfig();
    if (g_cfg.fillMode == JBCamFillStretch) {
        layer.videoGravity = AVLayerVideoGravityResize;
        layer.transform = CATransform3DIdentity;
        return;
    }
    layer.videoGravity = AVLayerVideoGravityResizeAspectFill;

    CGFloat vw = MAX(videoSize.width, 1), vh = MAX(videoSize.height, 1);
    CGFloat bw = MAX(bounds.size.width, 1), bh = MAX(bounds.size.height, 1);
    BOOL videoWider = (vw / vh) > (bw / bh);
    CGFloat scale = videoWider ? (bh / vh) : (bw / vw);
    if (scale < 0.0001 || scale > 1000) scale = 1;

    CATransform3D rot = CATransform3DIdentity;
    switch (orientation) {
        case 2: rot = CATransform3DMakeRotation(-M_PI_2, 0, 0, 1); break;
        case 3: rot = CATransform3DMakeRotation( M_PI_2, 0, 0, 1); break;
        case 4: rot = host.transform; break;
        default: break;
    }
    CATransform3D s = CATransform3DMakeScale(scale, scale, 1);
    layer.transform = CATransform3DConcat(rot, s);
}

#pragma mark - reader

static void JBBuildReader(void) {
    if (!JBReplacementActive()) { g_readerReady = NO; return; }
    if (g_readerReady && (CACurrentMediaTime() - g_readerBuiltAt) < 3.0) return;

    @try {
        AVURLAsset *asset = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:g_mediaPath]];
        NSError *err = nil;
        AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:asset error:&err];
        if (err || !reader) { NSLog(@"[拍照替换] reader 创建失败 %@", err); g_readerReady = NO; return; }

        AVAssetTrack *track = [[asset tracksWithMediaType:AVMediaTypeVideo] firstObject];
        if (!track) { NSLog(@"[拍照替换] 素材里没有视频轨道：%@", g_mediaPath); g_readerReady = NO; return; }

        g_outARGB = [AVAssetReaderTrackOutput
            assetReaderTrackOutputWithTrack:track
                             outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey :
                                               @(kCVPixelFormatType_32ARGB) }];
        g_outV024 = [AVAssetReaderTrackOutput
            assetReaderTrackOutputWithTrack:track
                             outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey : @(kJBFourCC_v024) }];
        g_outF024 = [AVAssetReaderTrackOutput
            assetReaderTrackOutputWithTrack:track
                             outputSettings:@{ (id)kCVPixelBufferPixelFormatTypeKey : @(kJBFourCC_f024) }];

        for (AVAssetReaderTrackOutput *o in @[g_outARGB, g_outV024, g_outF024]) {
            if (o && [reader canAddOutput:o]) { [reader addOutput:o]; o.alwaysCopiesSampleData = NO; }
        }
        if (![reader startReading]) { NSLog(@"[拍照替换] startReading 失败 %@", reader.error); g_readerReady = NO; return; }

        g_reader = reader;
        g_readerReady = YES;
        g_readerBuiltAt = CACurrentMediaTime();
    } @catch (NSException *e) {
        NSLog(@"[拍照替换] 建 reader 异常：%@", e);
        g_readerReady = NO;
    }
}

static void JBTearDownReader(void) {
    @try { if (g_reader && g_reader.status == AVAssetReaderStatusReading) [g_reader cancelReading]; }
    @catch (NSException *e) {}
    g_reader = nil; g_outARGB = nil; g_outV024 = nil; g_outF024 = nil;
    g_readerReady = NO;
    if (g_cachedFrame) { CFRelease(g_cachedFrame); g_cachedFrame = NULL; }
}

#pragma mark - 取假帧

static CMSampleBufferRef JBFetchFrame(BOOL wantFresh) {
    if (!JBReplacementActive()) return NULL;

    if (!wantFresh && g_cachedFrame && CMSampleBufferIsValid(g_cachedFrame)) {
        if (CACurrentMediaTime() - g_lastFrameTime < 3.0) return g_cachedFrame;
    }

    if (!g_readerReady) {
        JBBuildReader();
        if (!g_reader) return g_cachedFrame;
    }

    AVAssetReaderTrackOutput *out = g_outARGB;
    if (g_cachedFrame) {
        CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(g_cachedFrame);
        if (fmt) {
            FourCharCode sub = CMFormatDescriptionGetMediaSubType(fmt);
            if (sub == kJBFourCC_v024) out = g_outV024;
            else if (sub == kJBFourCC_f024) out = g_outF024;
        }
    }

    CMSampleBufferRef raw = NULL;
    @try { raw = [out copyNextSampleBuffer]; } @catch (NSException *e) { raw = NULL; }

    if (!raw) {
        // 片尾 → 重建 reader 循环播放
        JBTearDownReader();
        JBBuildReader();
        @try { raw = [g_outARGB copyNextSampleBuffer]; } @catch (NSException *e) { raw = NULL; }
        if (!raw) return g_cachedFrame;
    }

    CMSampleBufferRef copy = NULL;
    if (CMSampleBufferCreateCopy(kCFAllocatorDefault, raw, &copy) != noErr) copy = NULL;
    CFRelease(raw);
    if (!copy) return g_cachedFrame;

    if (g_cachedFrame) CFRelease(g_cachedFrame);
    g_cachedFrame = (CMSampleBufferRef)CFRetain(copy);
    CFRelease(copy);
    g_lastFrameTime = CACurrentMediaTime();

    return g_cachedFrame;
}

#pragma mark - 帧泵

static void JBPumpTick(void) {
    if (!JBReplacementActive()) return;
    if (!g_cfg) JBRefreshConfig();
    if (!g_sessionRunning && !g_cfg.pumpWhenIdle) return;

    AVSampleBufferDisplayLayer *layer = g_fakeLayer;
    if (!layer) return;
    if (!layer.superlayer && g_pumpHost) {
        @try { [g_pumpHost addSublayer:layer]; } @catch (NSException *e) {}
    }
    if (!layer.isReadyForMoreMediaData) return;

    CMSampleBufferRef f = JBFetchFrame(NO);
    if (!f) return;

    double iv = g_cfg.frameInterval > 0.001 ? g_cfg.frameInterval : 0.030;
    if (CACurrentMediaTime() - g_lastFrameTime < iv * 0.5) return;

    @try {
        [layer flush];
        [layer enqueueSampleBuffer:f];
    } @catch (NSException *e) {}
}

static void JBStartPump(void) {
    if (g_pumpTimer) return;
    if (!g_cfg) JBRefreshConfig();
    dispatch_queue_t q = dispatch_get_main_queue();
    g_pumpTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
    double iv = g_cfg.frameInterval > 0.001 ? g_cfg.frameInterval : 0.030;
    dispatch_source_set_timer(g_pumpTimer,
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(iv * NSEC_PER_SEC)),
        (uint64_t)(iv * NSEC_PER_SEC),
        (uint64_t)(iv * 0.1 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(g_pumpTimer, ^{ JBPumpTick(); });
    dispatch_resume(g_pumpTimer);
}

static void JBStopPump(void) {
    if (!g_pumpTimer) return;
    dispatch_source_cancel(g_pumpTimer);
    g_pumpTimer = nil;
}

#pragma mark - 通路一：预览层

static IMP orig_addSublayer = NULL;

static void jb_addSublayer(id self, SEL _cmd, CALayer *layer) {
    if (orig_addSublayer) ((void (*)(id, SEL, CALayer *))orig_addSublayer)(self, _cmd, layer);

    if (![self isKindOfClass:objc_getClass("AVCaptureVideoPreviewLayer")]) return;
    if (!JBReplacementActive()) return;

    if (!g_fakeLayer) {
        Class cls = objc_getClass("AVSampleBufferDisplayLayer");
        g_fakeLayer = [[cls alloc] init];
        [g_fakeLayer setBackgroundColor:UIColor.blackColor.CGColor];
        [g_fakeLayer setOpacity:1.0f];
    }
    g_pumpHost = (CALayer *)self;

    NSArray *subs = [(CALayer *)self sublayers];
    if (![subs containsObject:g_fakeLayer]) {
        @try {
            [(CALayer *)self insertSublayer:g_fakeLayer above:layer];
        } @catch (NSException *e) {
            [(CALayer *)self addSublayer:g_fakeLayer];
        }
    }

    CGSize vsize = CGSizeZero;
    CMFormatDescriptionRef f = g_cachedFrame ? CMSampleBufferGetFormatDescription(g_cachedFrame) : NULL;
    if (f) {
        CMVideoDimensions d = CMVideoFormatDescriptionGetDimensions(f);
        vsize = CGSizeMake(d.width, d.height);
    }
    NSInteger orient = g_lastPosition == 1 ? 3 : 2;
    JBApplyGeometry(g_fakeLayer, (CALayer *)self, vsize, orient);

    dispatch_async(dispatch_get_main_queue(), ^{
        JBBuildReader();
        JBStartPump();
    });
}

#pragma mark - 通路二：录像 / 帧回调

static IMP orig_setSampleBufferDelegate = NULL;

static void jb_setSampleBufferDelegate(id self, SEL _cmd, id delegate, dispatch_queue_t q) {
    if (orig_setSampleBufferDelegate)
        ((void (*)(id, SEL, id, dispatch_queue_t))orig_setSampleBufferDelegate)(self, _cmd, delegate, q);
    if (!JBReplacementActive() || !delegate) return;
    if (!g_cfg) JBRefreshConfig();
    if (!g_cfg.replaceVideo) return;

    Class cls = object_getClass(delegate);        // 元类：hook 的是“类方法表”，不是实例
    NSString *name = NSStringFromClass(cls);
    if (!g_hookedSampleDelegateClasses) g_hookedSampleDelegateClasses = [NSMutableSet set];
    if ([g_hookedSampleDelegateClasses containsObject:name]) return;   // 去重，防 hook 环
    [g_hookedSampleDelegateClasses addObject:name];

    if (!g_origSample) g_origSample = [NSMutableDictionary dictionary];

    SEL sel = @selector(captureOutput:didOutputSampleBuffer:fromConnection:);
    IMP orig = NULL;
    IMP hook = imp_implementationWithBlock(^(id _s, AVCaptureOutput *output,
                                             CMSampleBufferRef sb, AVCaptureConnection *conn) {
        CMSampleBufferRef use = sb;
        if (JBReplacementActive()) {
            CMSampleBufferRef fake = JBFetchFrame(NO);
            if (fake) { use = fake; g_replacing = YES; }
        }
        NSValue *v = g_origSample[name];
        if (v) {
            void (*fn)(id, SEL, AVCaptureOutput *, CMSampleBufferRef, AVCaptureConnection *) =
                (void (*)(id, SEL, AVCaptureOutput *, CMSampleBufferRef, AVCaptureConnection *))[v pointerValue];
            fn(_s, sel, output, use, conn);
        }
        g_replacing = NO;
    });
    orig = JBHook(cls, sel, hook);
    if (orig) g_origSample[name] = [NSValue valueWithPointer:(void *)orig];
}

#pragma mark - 通路三：拍照

static IMP orig_captureStill = NULL;

static void jb_captureStill(id self, SEL _cmd, AVCaptureConnection *conn,
                            void (^handler)(CMSampleBufferRef, NSError *)) {
    if (!JBReplacementActive() || !g_cfg.replacePhoto || !handler) {
        if (orig_captureStill)
            ((void (*)(id, SEL, AVCaptureConnection *, void (^)(CMSampleBufferRef, NSError *)))orig_captureStill)(self, _cmd, conn, handler);
        return;
    }
    g_replacing = YES;
    void (^wrapped)(CMSampleBufferRef, NSError *) = ^(CMSampleBufferRef sb, NSError *e) {
        CMSampleBufferRef fake = JBFetchFrame(YES);
        handler(fake ? fake : sb, e);
        g_replacing = NO;
    };
    if (orig_captureStill)
        ((void (*)(id, SEL, AVCaptureConnection *, void (^)(CMSampleBufferRef, NSError *)))orig_captureStill)(self, _cmd, conn, wrapped);
}

static UIImage *JBImageFromBuffer(CMSampleBufferRef buf, CGFloat scale, CGImagePropertyOrientation orient) {
    CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(buf);
    if (!pb) return nil;
    CIImage *ci = [CIImage imageWithCVPixelBuffer:pb];
    if (!ci) return nil;
    CIImage *rot = [ci imageByApplyingCGOrientation:orient];
    return [UIImage imageWithCIImage:rot scale:scale orientation:UIImageOrientationUp];
}

static IMP orig_jpegStill = NULL;

static NSData *jb_jpegStill(id self, SEL _cmd, CMSampleBufferRef sb) {
    if (JBReplacementActive() && g_cfg.replacePhoto) {
        CMSampleBufferRef fake = JBFetchFrame(YES);
        if (fake) {
            UIImage *img = JBImageFromBuffer(fake, 2.0, kCGImagePropertyOrientationLeft);
            if (img) return UIImageJPEGRepresentation(img, 1.0);
        }
    }
    return orig_jpegStill
        ? ((NSData *(*)(id, SEL, CMSampleBufferRef))orig_jpegStill)(self, _cmd, sb) : nil;
}

static IMP orig_capturePhoto = NULL;

static void jb_capturePhoto(id self, SEL _cmd, AVCapturePhotoSettings *settings, id delegate) {
    if (orig_capturePhoto)
        ((void (*)(id, SEL, AVCapturePhotoSettings *, id))orig_capturePhoto)(self, _cmd, settings, delegate);
    if (!JBReplacementActive() || !g_cfg.replacePhoto || !delegate) return;

    Class cls = object_getClass(delegate);
    NSString *name = NSStringFromClass(cls);
    if (!g_hookedPhotoDelegateClasses) g_hookedPhotoDelegateClasses = [NSMutableSet set];
    if ([g_hookedPhotoDelegateClasses containsObject:name]) return;
    [g_hookedPhotoDelegateClasses addObject:name];

    if (!g_origPhotoPD) g_origPhotoPD = [NSMutableDictionary dictionary];
    if (!g_origPhotoSB) g_origPhotoSB = [NSMutableDictionary dictionary];

    // (a) 老 API
    SEL s1 = @selector(captureOutput:didFinishProcessingPhotoSampleBuffer:previewPhotoSampleBuffer:resolvedSettings:bracketSettings:error:);
    IMP o1 = JBHook(cls, s1, imp_implementationWithBlock(^(id _s, AVCaptureOutput *o, CMSampleBufferRef sb,
                                      CMSampleBufferRef prev, AVCaptureResolvedPhotoSettings *rs,
                                      AVCaptureBracketedStillImageSettings *bs, NSError *err) {
        CMSampleBufferRef use = sb;
        if (JBReplacementActive()) {
            CMSampleBufferRef fake = JBFetchFrame(YES);
            if (fake) { use = fake; g_replacing = YES; }
        }
        NSValue *v = g_origPhotoSB[name];
        if (v) {
            void (*fn)(id, SEL, AVCaptureOutput *, CMSampleBufferRef, CMSampleBufferRef,
                       AVCaptureResolvedPhotoSettings *, AVCaptureBracketedStillImageSettings *, NSError *) =
                (void (*)(id, SEL, AVCaptureOutput *, CMSampleBufferRef, CMSampleBufferRef,
                          AVCaptureResolvedPhotoSettings *, AVCaptureBracketedStillImageSettings *, NSError *))[v pointerValue];
            fn(_s, s1, o, use, prev, rs, bs, err);
        }
        g_replacing = NO;
    }));
    if (o1) g_origPhotoSB[name] = [NSValue valueWithPointer:(void *)o1];

    // (b) iOS 11+ API
    SEL s2 = @selector(captureOutput:didFinishProcessingPhoto:error:);
    IMP o2 = JBHook(cls, s2, imp_implementationWithBlock(^(id _s, AVCaptureOutput *o, AVCapturePhoto *photo, NSError *err) {
        if (JBReplacementActive()) g_replacing = YES;
        NSValue *v = g_origPhotoPD[name];
        if (v) {
            void (*fn)(id, SEL, AVCaptureOutput *, AVCapturePhoto *, NSError *) =
                (void (*)(id, SEL, AVCaptureOutput *, AVCapturePhoto *, NSError *))[v pointerValue];
            fn(_s, s2, o, photo, err);
        }
        g_replacing = NO;
    }));
    if (o2) g_origPhotoPD[name] = [NSValue valueWithPointer:(void *)o2];
}

static IMP orig_photoDataCustomizer = NULL;
static NSData *jb_photoDataCustomizer(id self, SEL _cmd, id customizer) {
    if (JBReplacementActive() && g_cfg.replacePhoto) {
        CMSampleBufferRef f = JBFetchFrame(YES);
        if (f) {
            UIImage *img = JBImageFromBuffer(f, 2.0, kCGImagePropertyOrientationLeft);
            if (img) return UIImageJPEGRepresentation(img, 1.0);
        }
    }
    return orig_photoDataCustomizer
        ? ((NSData *(*)(id, SEL, id))orig_photoDataCustomizer)(self, _cmd, customizer) : nil;
}

static IMP orig_previewPixelBuffer = NULL;
static CVPixelBufferRef jb_previewPixelBuffer(id self, SEL _cmd) {
    if (JBReplacementActive() && g_cfg.replacePhoto) {
        CMSampleBufferRef f = JBFetchFrame(YES);
        if (f) { CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(f); if (pb) return pb; }
    }
    return orig_previewPixelBuffer
        ? ((CVPixelBufferRef (*)(id, SEL))orig_previewPixelBuffer)(self, _cmd) : NULL;
}

static void JBHookPhotoClass(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class c = objc_getClass("AVCapturePhoto");
        if (!c) return;
        orig_photoDataCustomizer = JBHook(c, @selector(fileDataRepresentationWithCustomizer:),
                                          (IMP)jb_photoDataCustomizer);
        orig_previewPixelBuffer  = JBHook(c, @selector(previewPixelBuffer), (IMP)jb_previewPixelBuffer);
        NSLog(@"[拍照替换] AVCapturePhoto 已挂钩");
    });
}

#pragma mark - 会话生命周期

static IMP orig_startRunning = NULL;
static void jb_startRunning(id self, SEL _cmd) {
    g_sessionRunning = YES;
    g_sessionStart = [[NSDate date] timeIntervalSince1970] * 1000.0;
    if (orig_startRunning) ((void (*)(id, SEL))orig_startRunning)(self, _cmd);
    if (JBReplacementActive()) JBBuildReader();
}

static IMP orig_stopRunning = NULL;
static void jb_stopRunning(id self, SEL _cmd) {
    g_sessionRunning = NO;
    if (orig_stopRunning) ((void (*)(id, SEL))orig_stopRunning)(self, _cmd);
}

static IMP orig_addInput = NULL;
static void jb_addInput(id self, SEL _cmd, AVCaptureInput *input) {
    if ([input isKindOfClass:objc_getClass("AVCaptureDeviceInput")]) {
        AVCaptureDevice *dev = [(AVCaptureDeviceInput *)input device];
        @try { g_lastPosition = dev.position; } @catch (NSException *e) {}
    }
    if (orig_addInput) ((void (*)(id, SEL, AVCaptureInput *))orig_addInput)(self, _cmd, input);
}

static IMP orig_addOutput = NULL;
static void jb_addOutput(id self, SEL _cmd, AVCaptureOutput *out) {
    if ([out isKindOfClass:objc_getClass("AVCapturePhotoOutput")]) JBHookPhotoClass();
    if (orig_addOutput) ((void (*)(id, SEL, AVCaptureOutput *))orig_addOutput)(self, _cmd, out);
}

#pragma mark - 偏好变化：设置页一改，注入侧立刻跟上

static void JBOnPrefsChanged(CFNotificationCenterRef center, void *observer,
                             CFStringRef name, const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        JBTearDownReader();
        JBRefreshConfig();
        if (JBReplacementActive()) {
            JBBuildReader();
            JBStartPump();
        } else {
            JBStopPump();
            if (g_fakeLayer) {
                @try { [g_fakeLayer flush]; [g_fakeLayer removeFromSuperlayer]; } @catch (NSException *e) {}
                g_fakeLayer = nil;
            }
        }
    });
}

static void JBInstallPrefsObserver(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                        JBOnPrefsChanged,
                                        CFSTR("com.jiboteng.camreplace.prefs.changed"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorCoalesce);
    });
}

#pragma mark - 对外 API

@implementation JBCamReplace

+ (void)load {
    JBRefreshConfig();
    JBInstallPrefsObserver();

    // 回前台时再对一次配置，防止 Darwin 通知在某些系统版本上被合并丢失
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *n) {
        if (!g_cfg) return;
        BOOL wasActive = g_mediaPath != nil;
        JBRefreshConfig();
        if (wasActive && !g_cfg.enabled) {
            JBStopPump();
            JBTearDownReader();
        }
    }];

    Class c0 = objc_getClass("AVCaptureVideoPreviewLayer");
    Class c1 = objc_getClass("AVCaptureSession");
    Class c2 = objc_getClass("AVCaptureStillImageOutput");
    Class c3 = objc_getClass("AVCapturePhotoOutput");
    Class c4 = objc_getClass("AVCaptureVideoDataOutput");

    orig_addSublayer = JBHook(c0, @selector(addSublayer:), (IMP)jb_addSublayer);
    orig_startRunning = JBHook(c1, @selector(startRunning), (IMP)jb_startRunning);
    orig_stopRunning = JBHook(c1, @selector(stopRunning), (IMP)jb_stopRunning);
    orig_addInput = JBHook(c1, @selector(addInput:), (IMP)jb_addInput);
    orig_addOutput = JBHook(c1, @selector(addOutput:), (IMP)jb_addOutput);
    orig_captureStill = JBHook(c2, @selector(captureStillImageAsynchronouslyFromConnection:completionHandler:), (IMP)jb_captureStill);
    orig_jpegStill = JBHook(c2, @selector(jpegStillImageNSDataRepresentation:), (IMP)jb_jpegStill);
    orig_capturePhoto = JBHook(c3, @selector(capturePhotoWithSettings:delegate:), (IMP)jb_capturePhoto);
    orig_setSampleBufferDelegate = JBHook(c4, @selector(setSampleBufferDelegate:queue:), (IMP)jb_setSampleBufferDelegate);

    NSLog(@"[拍照替换] 载入成功，开关=%d 素材=%@", (int)g_cfg.enabled, g_mediaPath ?: @"（未选择）");
}

+ (void)reload {
    JBTearDownReader();
    JBRefreshConfig();
    if (JBReplacementActive()) { JBBuildReader(); JBStartPump(); } else { JBStopPump(); }
}

+ (void)stopReplacement {
    JBStopPump();
    JBTearDownReader();
    if (g_fakeLayer) {
        @try { [g_fakeLayer flush]; [g_fakeLayer removeFromSuperlayer]; } @catch (NSException *e) {}
        g_fakeLayer = nil;
    }
    g_hookedPhotoDelegateClasses  = nil;
    g_hookedSampleDelegateClasses = nil;
}

@end

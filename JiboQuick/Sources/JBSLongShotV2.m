/* JBSLongShotV2.m — 长截图（JiboLongShot 算法层 + 季伯快捷入口）
 *
 * 算法层来自用户写的 JiboLongShot 1.0.0（Sources/ls 下的纯 C 文件，离线 162 项测试通过），
 * 这里只负责三件事：
 *   1. 出横幅、倒计时、完成/取消
 *   2. 抓屏取帧（CARenderServerRenderDisplay → RGBA）喂给 JLSQueue
 *   3. 结束帧编码 PNG、存相册、弹提醒
 *
 * 为什么抓屏而不是 ReplayKit：真机实测 SpringBoard 里 startCapture 能"成功"
 * 但永远 0 帧（1.8 秒 watchdog 必切），抓屏才是唯一实际能出图的通道。
 * ReplayKit 只在开录时探一次记日志，不往队列送帧，避免两条通道互相覆盖。
 */

#import "JBSQuick.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <IOSurface/IOSurfaceRef.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#include <math.h>
#include <stdlib.h>
void JBSToastShow(NSString *text);

/* 采集钩子：JLSStitchCore.c（C 文件）里 extern 调用 */
extern void JLSHostCaptureStart(void);
extern void JLSHostCaptureStop(void);

#include "JLSStitchCore.h"
#include "JLSQueue.h"
#include "JLSFrame.h"
#include "JLSConfig.h"

double JLSMonotonic(void) {
    return (double)CFAbsoluteTimeGetCurrent() - kCFAbsoluteTimeIntervalSince1970;
}

#pragma mark 抓屏（CARenderServerRenderDisplay，5 参数）

static void *JBLS2RenderFn(void) {
    static void *fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = dlsym(RTLD_DEFAULT, "CARenderServerRenderDisplay");
        if (!fn) JBSQuickLog(@"长截图2：找不到 CARenderServerRenderDisplay");
    }
    return fn;
}

static uint32_t JBLS2RenderPort(void) {
    static uint32_t port = 0;
    if (port) return port;
    void *pf = dlsym(RTLD_DEFAULT, "CARenderServerGetServerPort");
    if (pf) port = ((uint32_t (*)(void *))pf)(NULL);
    return port;
}

static CGImageRef JBLS2GrabScreen(void) {
    void *renderFn = JBLS2RenderFn();
    if (!renderFn) return NULL;
    CGSize pt = UIScreen.mainScreen.bounds.size;
    CGFloat scale = UIScreen.mainScreen.scale > 0 ? UIScreen.mainScreen.scale : 3.0;
    size_t w = (size_t)lround(pt.width * scale);
    size_t h = (size_t)lround(pt.height * scale);
    if (w < 16 || h < 16) return NULL;

    NSDictionary *attrs = @{(__bridge NSString *)kIOSurfaceWidth: @(w),
                            (__bridge NSString *)kIOSurfaceHeight: @(h),
                            (__bridge NSString *)kIOSurfaceBytesPerElement: @4,
                            (__bridge NSString *)kIOSurfacePixelFormat: @(0x42475241)};
    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)attrs);
    if (!surf) return NULL;

    ((void (*)(uint32_t, CFStringRef, IOSurfaceRef, int, int))renderFn)(
        JBLS2RenderPort(), CFSTR("LCD"), surf, 0, 0);

    size_t sw = IOSurfaceGetWidth(surf), sh = IOSurfaceGetHeight(surf);
    size_t stride = IOSurfaceGetBytesPerRow(surf);
    CGImageRef img = NULL;
    IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL);
    void *base = IOSurfaceGetBaseAddress(surf);
    if (base && sw >= 16 && sh >= 16 && stride >= sw * 4) {
        size_t len = stride * sh;
        NSMutableData *d = [NSMutableData dataWithLength:len];
        if (d) {
            memcpy(d.mutableBytes, base, len);
            CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
            if (prov) {
                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                img = CGImageCreate(sw, sh, 8, 32, stride, cs,
                                    kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little,
                                    prov, NULL, false, kCGRenderingIntentDefault);
                CGColorSpaceRelease(cs);
                CGDataProviderRelease(prov);
            }
        }
    }
    IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
    CFRelease(surf);
    return img;
}

#pragma mark CGImage → JLSRGBA（降采样到 720 宽，行 0 = 图像顶部）

static int JBLS2RGBAFromCGImage(CGImageRef img, JLSRGBA *out) {
    if (!img || !out) return -1;
    size_t w0 = CGImageGetWidth(img), h0 = CGImageGetHeight(img);
    if (w0 < 16 || h0 < 16) return -1;
    int tw = 720;
    int th = (int)lround((double)h0 * (double)tw / (double)w0);
    if (th < 32) return -1;

    uint8_t *buf = (uint8_t *)malloc((size_t)tw * (size_t)th * 4u);
    if (!buf) return -1;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)tw, (size_t)th, 8,
                                             (size_t)tw * 4u, cs,
                                             kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    if (!ctx) {
        free(buf);
        CGColorSpaceRelease(cs);
        return -1;
    }
    /* 不翻转 CTM：iOS 的 CGBitmapContext 缓冲是自上而下的，
     * 直接 DrawImage 出来第 0 行就是屏幕顶部。1.3.82 首版多翻了一次，
     * 真机出来的长图整张上下颠倒（用户截图证实），这里去掉。 */
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)tw, (CGFloat)th), img);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);

    out->px = buf;
    out->w = tw;
    out->h = th;
    out->stride = tw * 4;
    out->t = 0;
    return 0;
}

#pragma mark 会话

@interface JBSLS2Session : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UILabel *tip;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UIButton *doneBtn;
@property (nonatomic, assign) JLSStitchCore *core;
@property (nonatomic, strong) dispatch_queue_t q;
@property (nonatomic, strong) dispatch_source_t src;
@property (nonatomic, assign) BOOL capturing;
@property (nonatomic, assign) NSInteger pushed;
@property (nonatomic, assign) NSInteger emptyGrab;
@property (nonatomic, assign) NSInteger rgbaFail;
@property (nonatomic, assign) NSTimeInterval recStart;
@property (nonatomic, assign) NSInteger mode;   /* 1=录屏 2=抓屏 */
@property (nonatomic, assign) BOOL recSeen;
@property (nonatomic, assign) NSTimeInterval lastBeatLog;
@property (nonatomic, assign) NSInteger beats;
@property (nonatomic, assign) BOOL tickIn;
@property (nonatomic, assign) BOOL grabInFlight;
@property (nonatomic, assign) int lastRows;
@property (nonatomic, assign) NSTimeInterval lastRowsT;
@property (nonatomic, assign) NSTimeInterval lastTickDone;
@property (nonatomic, assign) BOOL finishing;
@end

static JBSLS2Session *gLS2 = nil;

@implementation JBSLS2Session

- (void)start {
    self.q = dispatch_queue_create("com.jiboteng.quick.longshot2", DISPATCH_QUEUE_SERIAL);
    self.core = (JLSStitchCore *)calloc(1, sizeof(JLSStitchCore));
    if (!self.core) { JBSQuickLog(@"长截图2：core 分配失败"); return; }
    JLSStitchCoreInit(self.core);

    /* 抓屏是 720 宽，帧高按屏比换算；顶部 7.5% 盖住状态栏和横幅，底部 3.5% 盖住 Home 条 */
    CGSize pt = UIScreen.mainScreen.bounds.size;
    int fh = (int)lround(720.0 * pt.height / MAX(pt.width, 1.0));
    /* 顶部 11.5%：横幅(54pt) + 状态栏都要落进裁掉区，否则横幅上的倒计时、
     * "请滑动页面"这些字每帧都在变，diff 永远判定"画面在动"，滑完不停 */
    /* 底部 10%：微信这类页面的输入栏（文件/照片/拍摄…+安全区）是**固定**的，
     * 不随滚动，只裁 4.5% 会把它当内容一遍遍拼进去（长图下半截全是重复输入栏），
     * 而且每帧都"新增"内容，静止判定永远不成立。 */
    JLSStitchCoreSetInsets(self.core, (int)lround(fh * 0.115), (int)lround(fh * 0.10));

    self.lastRows = -1;
    self.lastRowsT = JLSMonotonic();
    [self buildBar];
    JLSStitchCoreBegin(self.core, JLSMonotonic());
    [self updateTip];

    /* 抓屏必须跑在主线程：CARenderServerRenderDisplay 从后台线程调会死等
     * 渲染服务器（1.3.82 首版就是这样，开录后一拍都不再返回，会话永远挂着）。
     * 主线程只做"抓屏 + 缩到 720 宽"，重活（灰度/位移估计/拼接）丢给 self.q。 */
    /* 驱动不能用 NSTimer：它挂在主线程 runloop 的 default mode 上，
     * SpringBoard 主线程一进 tracking/eventTracking 模式就停摆 ——
     * 现象就是"滑动时抓屏停、滑完也不判静止、横幅一直挂着"。
     * 改成 dispatch_source 定时器：自己带队列，主线程忙不忙都照点。 */
    self.src = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.q);
    dispatch_source_set_timer(self.src,
                              dispatch_time(DISPATCH_TIME_NOW, 0),
                              (uint64_t)(80 * NSEC_PER_MSEC),
                              (uint64_t)(30 * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(self.src, ^{ [self pulseOnQueue]; });
    dispatch_resume(self.src);
    JBSQuickLog(@"长截图2：启动（算法层 JiboLongShot 1.0.0，帧源=主线程抓屏 720 宽）");
}

- (void)buildBar {
    /* 必须挂在当前前台活跃的 UIWindowScene 上：只 init 一个无 scene 的 UIWindow，
     * 在 iOS 16 的 SpringBoard 里 hidden=NO 也不会出现在屏幕上（就是"点了没提示"）。 */
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState != UISceneActivationStateForegroundActive) continue;
        scene = (UIWindowScene *)s;
        break;
    }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene]
                        : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.windowLevel = UIWindowLevelAlert - 10.0;
    w.backgroundColor = UIColor.clearColor;

    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    UIView *host = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    host.backgroundColor = UIColor.clearColor;
    root.view = host;
    w.rootViewController = root;

    CGFloat sw = UIScreen.mainScreen.bounds.size.width;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sw, 54)];
    bar.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    [host addSubview:bar];

    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, 46, 54)];
    count.textColor = [UIColor colorWithRed:0.25 green:0.75 blue:0.95 alpha:1.0];
    count.font = [UIFont monospacedDigitSystemFontOfSize:26 weight:UIFontWeightBold];
    count.textAlignment = NSTextAlignmentCenter;
    count.text = @"2";
    [bar addSubview:count];

    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(64, 4, sw - 64 - 126, 46)];
    tip.numberOfLines = 2;
    tip.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    tip.textColor = UIColor.whiteColor;
    tip.text = @"长截图准备中，倒计时后开始";
    [bar addSubview:tip];

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    done.frame = CGRectMake(sw - 118, 0, 56, 54);
    [done setTitle:@"完成" forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [done setTitleColor:[UIColor colorWithRed:0.25 green:0.75 blue:0.95 alpha:1.0]
               forState:UIControlStateNormal];
    [done addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:done];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(sw - 60, 0, 54, 54);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:13];
    [cancel setTitleColor:[UIColor colorWithWhite:0.72 alpha:1.0] forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:cancel];

    w.hidden = NO;
    self.window = w;
    self.bar = bar;
    self.countLabel = count;
    self.tip = tip;
    self.doneBtn = done;
}

- (void)cancelTapped {
    JBSQuickLog(@"长截图2：用户取消");
    if (self.core) {
        self.finishing = YES;
        JLSStitchCoreCancel(self.core);
        JLSStitchCoreFree(self.core);
        free(self.core);
        self.core = NULL;
    }
    [self closeUI];
    gLS2 = nil;
    JBSToastShow(@"长截图已取消");
}

- (void)closeUI {
    if (self.src) { dispatch_source_cancel(self.src); self.src = nil; }
    dispatch_async(dispatch_get_main_queue(), ^{
        self.window.hidden = YES;
        self.window = nil;
        self.bar = nil;
        self.countLabel = nil;
        self.tip = nil;
        self.doneBtn = nil;
    });
}

/* 跑在 self.q 上：只做"派活"，抓屏必须回主线程，算法也在 self.q 里顺序跑 */
- (void)pulseOnQueue {
    if (self.finishing || !self.core) return;

    if (self.core->flow.state == JLSStateCountdown) {
        int cd = JLSFlowCountdownInt(&self.core->flow, JLSMonotonic());
        NSString *cdText = cd > 0 ? [NSString stringWithFormat:@"%d", cd] : @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.finishing || !self.countLabel) return;
            self.countLabel.text = cdText;
            self.countLabel.hidden = (cdText.length == 0);
        });
        [self tickOnQueue];
        return;
    }

    /* 帧源：抓屏为主。ReplayKit 照常在独立队列试跑，但帧不入队 */
    if (self.mode != 2) {
        self.mode = 2;
        JLSCaptureSetPushEnabled(0);
        JBSQuickLog(@"长截图2：帧源=抓屏（720 宽），ReplayKit 并行试跑不入队");
    }

    if (!self.grabInFlight) {
        self.grabInFlight = YES;
        dispatch_async(dispatch_get_main_queue(), ^{ [self grabOnMain]; });
    }
    [self tickOnQueue];
}

/* 主线程抓屏：CARenderServerRenderDisplay 只能主线程调 */
- (void)grabOnMain {
    self.grabInFlight = NO;
    if (self.finishing || !self.core) return;
    if (self.core->flow.state == JLSStateCountdown) return;

    CGImageRef cg = JBLS2GrabScreen();
    if (!cg) {
        self.emptyGrab += 1;
        if (self.emptyGrab <= 2) JBSQuickLog(@"长截图2：抓屏拿不到图（第 %ld 次）", (long)self.emptyGrab);
        return;
    }
    JLSRGBA f;
    memset(&f, 0, sizeof f);
    if (JBLS2RGBAFromCGImage(cg, &f) == 0) {
        JLSQueuePushLatest(&f);
        self.pushed += 1;
    } else {
        self.rgbaFail += 1;
        if (self.rgbaFail <= 2) JBSQuickLog(@"长截图2：CGImage 转 RGBA 失败");
    }
    CGImageRelease(cg);

    if (self.recStart > 0 && self.core->capture.frameCount > 0 && !self.recSeen) {
        self.recSeen = YES;
        JBSQuickLog(@"长截图2：ReplayKit 也来了帧（%ld 帧 %dx%d），仍用抓屏拼接",
                    (long)self.core->capture.frameCount,
                    self.core->capture.lastW, self.core->capture.lastH);
    }
}

- (void)tickOnQueue {
    if (self.finishing || !self.core) return;
    double now = JLSMonotonic();
    self.beats += 1;

    self.tickIn = NO;
    self.lastTickDone = now;
    int rowsBefore = self.core ? self.core->stitcher.rows : 0;
    int done = JLSStitchCoreTick(self.core, now);
    if (self.core && self.core->stitcher.rows != rowsBefore) {
        JBSQuickLog(@"长截图2：接进 %d 行（累计 %d 行，画布宽 %d）",
                    self.core->stitcher.rows - rowsBefore,
                    self.core->stitcher.rows, self.core->stitcher.w);
    }
    [self updateTip];

    /* 每秒打一条心跳：状态/帧数/已拼行/画面差，卡住时一眼看出卡在哪一步 */
    if (now - self.lastBeatLog >= 1.0) {
        self.lastBeatLog = now;
        JBSQuickLog(@"长截图2：拍=%ld 状态=%d 帧源=%ld 录屏帧=%ld 推帧=%ld 空抓=%ld 拼=%d 行",
                    (long)self.beats, self.core ? (int)self.core->flow.state : -1,
                    (long)self.mode,
                    (long)(self.core ? self.core->capture.frameCount : 0),
                    (long)self.pushed, (long)self.emptyGrab,
                    self.core ? self.core->stitcher.rows : 0);
        if (self.core) {
            JBSQuickLog(@"长截图2：  diff=%.2f 静止=%.1fs 动过=%d 帧入=%d",
                        self.core->lastDiff, self.core->flow.stillAccum,
                        self.core->flow.seenMotion, self.core->stitcher.framesIn);
        }
    }

    if (done) { [self finishWithCore]; return; }

    /* 兜底 0：画布连续 3 秒没有新增行 = 用户已经滑到底停手。
     * 不依赖 diff（固定区域、动画、模糊都可能把 diff 顶高），只看"还有没有新内容" */
    if (self.core && self.core->flow.state == JLSStateRecording) {
        int rows = self.core->stitcher.rows;
        if (rows != self.lastRows) {
            self.lastRows = rows;
            self.lastRowsT = now;
        } else if (now - self.lastRowsT > 3.0) {
            JBSQuickLog(@"长截图2：画布 3 秒没新增（停在 %d 行），按滑完自动收尾", rows);
            self.lastRowsT = now;
            JLSStitchCoreStopNow(self.core, now);
            [self finishWithCore];
            return;
        }
    }

    /* 兜底 1：开录后 8 秒一帧都没拼进画布 → 说明通道没通，别挂在那儿 */
    if (self.recStart > 0) {
        double el = now - self.recStart;
        if (self.core && self.core->stitcher.rows == 0 && el > 8.0) {
            JBSQuickLog(@"长截图2：开录 %.0fs 一帧都没接进画布（推帧=%ld 空抓=%ld），收工",
                        el, (long)self.pushed, (long)self.emptyGrab);
            JLSStitchCoreStopNow(self.core, now);
            [self finishWithCore];
            return;
        }
        /* 兜底 2：总时长 45 秒强制收尾，绝不允许挂在会话里 */
        if (el > 45.0) {
            JBSQuickLog(@"长截图2：超过 45 秒，强制收尾（拼 %d 行）",
                        self.core ? self.core->stitcher.rows : 0);
            JLSStitchCoreStopNow(self.core, now);
            [self finishWithCore];
            return;
        }
    }
}

- (void)updateTip {
    if (!self.core) return;
    const char *s = JLSStitchCoreStatus(self.core, JLSMonotonic());
    NSString *txt = s ? @(s) : @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.finishing || !self.tip) return;
        self.tip.text = txt.length ? txt : @"长截图准备中";
    });
}

- (void)doneTapped {
    JBSQuickLog(@"长截图2：用户点完成（已推 %ld 帧）", (long)self.pushed);
    /* 走"结算"而不是"取消"：取消会把画布释放掉，等于白滑 */
    if (self.core) JLSStitchCoreStopNow(self.core, JLSMonotonic());
    [self finishWithCore];
}

- (void)finishWithCore {
    if (self.finishing) return;
    self.finishing = YES;
    [self closeUI];
    JLSHostCaptureStop();

    JLSStitchCore *c = self.core;
    self.core = NULL;
    gLS2 = nil;

    if (!c) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        uint8_t *png = NULL;
        size_t len = 0;
        int ok = JLSStitchCoreEncodePNG(c, &png, &len);
        int rows = c->stitcher.rows;
        int w = c->stitcher.w;
        NSString *path = nil;
        BOOL wrote = NO;
        if (ok == 0 && png && len) {
            NSString *dir = @"/var/mobile/Library/JiboQuick/shots";
            [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                     attributes:nil error:NULL];
            NSDateFormatter *f = [NSDateFormatter new];
            f.dateFormat = @"yyyyMMdd-HHmmss";
            path = [dir stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"long-%@.png", [f stringFromDate:NSDate.date]]];
            NSData *data = [NSData dataWithBytes:png length:len];
            wrote = [data writeToFile:path atomically:YES];
            UIImage *img = [UIImage imageWithData:data];
            if (img) UIImageWriteToSavedPhotosAlbum(img, nil, NULL, NULL);
            free(png);
        }
        JBSQuickLog(@"长截图2：收尾 ok=%d 画布=%dx%d 推帧=%ld 空抓=%ld 转换失败=%ld 写入=%d 路径=%@",
                    ok, w, rows, (long)self.pushed, (long)self.emptyGrab,
                    (long)self.rgbaFail, wrote, path ?: @"(无)");
        int finishedOk = ok == 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            JBSToastShow(finishedOk
                         ? [NSString stringWithFormat:@"长截图已存到相册 · %d×%d", w, rows]
                         : @"没滑够，这张长图太短（只多出几行），再试一次");
        });
        JLSStitchCoreFree(c);
        /* 不 free(c)：采集队列可能还阻塞在 ReplayKit 里、握着这个指针，
         * 释放后它回来写就是野指针。结构体只有几百字节，一次会话留一个。 */
    });
}

@end

/* 宿主采集钩子：算法层倒计时到点后调这里。
 * 抓屏是常开的（tick 里一直在取），这里只记一次状态，不启 ReplayKit —— 
 * SpringBoard 里那条通道实测永远 0 帧，开了只是白等。 */
static dispatch_queue_t gRecQ = nil;

void JLSHostCaptureStart(void) {
    if (!gLS2) return;
    gLS2.capturing = YES;
    gLS2.recStart = JLSMonotonic();
    JBSQuickLog(@"长截图2：开录（抓屏拼接；ReplayKit 在独立队列试跑）");
    if (!gRecQ) gRecQ = dispatch_queue_create("com.jiboteng.quick.longshot.rec", NULL);
    JBSLS2Session *s = gLS2;
    dispatch_async(gRecQ, ^{
        if (s.finishing || !s.core) return;
        JLSCaptureSetPushEnabled(0);
        JLSCaptureStart(&s.core->capture, NULL, NULL);
    });
}

void JLSHostCaptureStop(void) {
    if (!gLS2) return;
    gLS2.capturing = NO;
    JBSLS2Session *s = gLS2;
    if (!gRecQ) return;
    /* stopCapture 也可能同步等系统，同样不放在算法队列/主线程上 */
    dispatch_async(gRecQ, ^{
        if (s.core) JLSCaptureStop(&s.core->capture);
    });
}

#pragma mark 对外入口

BOOL JBSQuickLongShotStart(void) {
    if (gLS2) {
        JBSQuickLog(@"长截图2：已经在一个会话里了");
        return YES;
    }
    JBSLS2Session *s = [JBSLS2Session new];
    gLS2 = s;
    [s start];
    if (!s.core) { gLS2 = nil; return NO; }
    return YES;
}

void JBSQuickLongShotCancel(void) {
    if (!gLS2) return;
    [gLS2 finishWithCore];
}

BOOL JBSQuickLongShotActive(void) {
    return gLS2 != nil;
}

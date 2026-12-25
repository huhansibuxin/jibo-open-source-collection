/* 长截图（滚动截屏）—— 录屏取帧版
 *
 * 取图通道从"定时抓单张"改成"实时录屏取帧"：
 *   - 抓单张那套走 SSScreenCapturer，真机上经常取不到画面（日志里就是
 *     "首帧取不到画面"），而且间隔 0.5 秒，滑快一点中间就断。
 *   - 改成 RPScreenRecorder 的 startCaptureWithHandler，直接吃视频 CMSampleBuffer，
 *     帧连续、不落文件、不用再解码，顺带还能拿帧间差异判断"屏幕停没停"。
 *
 * 流程：
 *   点「长截图」→ 顶部 3 秒倒计时 → 自动开始采集（横幅立刻隐藏，不能进画面）
 *   → 用户自己往上滑 → 检测到屏幕静止 2 秒 → 自动停止采集
 *   → 把这一路帧按重叠拼接 → 存相册。
 */
#import "JBSQuick.h"
#import "JBSQuickController.h"
#import "JBScreenRecorder.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ReplayKit/ReplayKit.h>
#import <IOSurface/IOSurfaceRef.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

extern void JBSToastShow(NSString *text);

#define JBSLS_OutWidth      900       /* 输出宽度（px） */
#define JBSLS_MaxHeight     12000     /* 天花板：约 4~5 屏 */
#define JBSLS_ThumbWidth    120       /* 判定/匹配用的灰度缩略宽度 */
#define JBSLS_MinOverlap    8
#define JBSLS_MaxFrames     60
#define JBSLS_Countdown     3
#define JBSLS_StillSeconds  2.0       /* 手指停住 2 秒就算滑完（再慢就等不起，宁可早点出图） */
#define JBSLS_MinFrames     3         /* 至少接进这么多帧才允许自动收尾（否则只等手动完成/超时） */
#define JBSLS_MoveDiff      0.8       /* 帧差超过它算"在动" */
#define JBSLS_CandidateGap  0.14      /* 最多约 7 帧/秒进拼接 */
#define JBSLS_MaxSeconds    45.0
#define JBSLS_ThumbGap      0.05      /* 缩略判定最多 20 帧/秒 */

#pragma mark - 帧工具

/* CVPixelBuffer -> 从上到下的灰度缩略图（只读采样，不做任何图像转换） */
/* ------------------------------------------------------------------
 * 位移估计：移植自用户提供的 long-screenshot（stitcher.js）那套算法 ——
 * 粗分辨率全范围搜 → 细分辨率局部搜 → 抛物线亚像素修正。
 *
 * 和原来那套"每行 16 点指纹找重叠"比，好处是：
 *   - 纯色块、渐变、图片混排这些"行指纹一样"的页面不会认错位置；
 *   - 一次能给出"本帧相对上一帧上移了多少行"，不需要靠重叠行数反推；
 *   - 亚像素修正让很慢的滑动（每次 2~3 行）也能连续接上，不会越滑越歪。
 * ------------------------------------------------------------------ */

typedef struct {
    NSInteger w, h;
    NSData *px;              /* w*h 灰度，第 0 行 = 图像顶行 */
} JBSLSGray;

/* 缩到 targetW 宽并转灰度，行序从上到下（和 CGImage 一致） */
static JBSLSGray JBSLSGrayMake(CGImageRef cg, NSInteger targetW) {
    JBSLSGray g = {0, 0, nil};
    if (!cg || targetW < 16) return g;
    NSInteger sw = (NSInteger)CGImageGetWidth(cg), sh = (NSInteger)CGImageGetHeight(cg);
    if (sw < 16 || sh < 16) return g;
    NSInteger w = targetW;
    NSInteger h = (NSInteger)lround((double)sh * (double)w / (double)sw);
    if (h < 16) return g;
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(w * h)];
    if (!d.length) return g;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(d.mutableBytes, (size_t)w, (size_t)h, 8,
                                             (size_t)w, cs, kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    if (!ctx) return g;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    /* 翻转：让内存第 0 行 = 图像顶行，后面的位移计算全按"向下 = 行号增大" */
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    CGContextRelease(ctx);
    g.w = w; g.h = h; g.px = d;
    return g;
}

/* dy 下的匹配误差（平均绝对差 0-255）。约定 cur 的第 y 行 = prev 的第 y+dy 行。
 * 只看中间区域：顶部状态栏（时间/电量会变）、底部手势条、两侧滚动条都不参战。 */
static double JBSLSMAD(const uint8_t *prev, const uint8_t *cur, NSInteger w, NSInteger h,
                       NSInteger dy, double bail) {
    if (!prev || !cur || w < 16 || h < 32) return 1e9;
    NSInteger top = (NSInteger)(h * 0.06);
    NSInteger bottom = (NSInteger)(h * 0.96);
    NSInteger left = (NSInteger)(w * 0.04);
    NSInteger right = (NSInteger)(w * 0.96);
    NSInteger y0 = MAX(top, -dy);
    NSInteger y1 = MIN(bottom, h - dy);
    if (y1 - y0 < 6) return 1e9;
    NSInteger colStep = (w > 600) ? 3 : 1;
    uint64_t sum = 0;
    NSInteger n = 0;
    for (NSInteger y = y0; y < y1; y += 2) {
        const uint8_t *cp = cur + y * w;
        const uint8_t *pp = prev + (y + dy) * w;
        for (NSInteger x = left; x < right; x += colStep) {
            int d = (int)cp[x] - (int)pp[x];
            sum += (uint64_t)(d < 0 ? -d : d);
            n++;
        }
        if (bail < 1e8 && n > 32 && (double)sum / (double)n > bail) return (double)sum / (double)n;
    }
    return n ? (double)sum / (double)n : 1e9;
}

/* 单帧允许的最大位移比例（相对一屏）。快速韩动时连续拒帧会把它临时放大，
 * 否则 anchor 不动、位移越滚越大，永远是"对不上"，长图就停在几帧。 */
static double gJBSLSMaxRatio = 0.42;

/* 粗分辨率：从 0 向两侧按步长扫一遍，先定大致位置 */
static double JBSLSEstimateCoarse(JBSLSGray p, JBSLSGray c, double *outMad) {
    if (!p.px || !c.px || p.w != c.w || p.h != c.h) return 0;
    NSInteger w = p.w, h = p.h;
    NSInteger minOverlap = MAX(10, (NSInteger)(h * 0.18));
    NSInteger maxDy = MIN(h - minOverlap, (NSInteger)(h * gJBSLSMaxRatio));
    const uint8_t *pp = p.px.bytes, *cp = c.px.bytes;
    double mad0 = JBSLSMAD(pp, cp, w, h, 0, 1e9);
    double bestMad = mad0;
    NSInteger bestDy = 0;
    for (NSInteger k = 3; k <= maxDy; k += 3) {
        double bail = bestMad * 1.5 + 0.5;
        double m1 = JBSLSMAD(pp, cp, w, h, k, bail);
        if (m1 < bestMad) { bestMad = m1; bestDy = k; }
        double m2 = JBSLSMAD(pp, cp, w, h, -k, bail);
        if (m2 < bestMad) { bestMad = m2; bestDy = -k; }
    }
    if (outMad) *outMad = bestMad;
    return (double)bestDy;
}

/* 细分辨率：在 guess±band 内逐像素精修，再用抛物线求亚像素 */
static double JBSLSRefine(JBSLSGray p, JBSLSGray c, double guess, NSInteger band, double *outMad) {
    if (!p.px || !c.px || p.w != c.w || p.h != c.h) return 0;
    NSInteger w = p.w, h = p.h;
    NSInteger minOverlap = MAX(10, (NSInteger)(h * 0.18));
    NSInteger maxDy = MIN(h - minOverlap, (NSInteger)(h * gJBSLSMaxRatio));
    const uint8_t *pp = p.px.bytes, *cp = c.px.bytes;
    double mad0 = JBSLSMAD(pp, cp, w, h, 0, 1e9);
    NSInteger lo = MAX(-maxDy, (NSInteger)lround(guess) - band);
    NSInteger hi = MIN(maxDy, (NSInteger)lround(guess) + band);
    NSInteger small = MIN(maxDy, MAX(8, band));
    NSInteger scanLo = MIN(lo, -small), scanHi = MAX(hi, small);
    double bestMad = mad0;
    NSInteger bestDy = 0;
    for (NSInteger dy = scanLo; dy <= scanHi; dy++) {
        if (dy == 0) continue;
        BOOL inRange = (dy >= lo && dy <= hi) || labs((long)dy) <= small;
        if (!inRange) continue;
        double m = JBSLSMAD(pp, cp, w, h, dy, bestMad * 1.5 + 0.5);
        if (m < bestMad) { bestMad = m; bestDy = dy; }
    }
    double sub = 0;
    if (bestDy != 0) {
        double mM = (bestDy - 1 == 0) ? mad0 : JBSLSMAD(pp, cp, w, h, bestDy - 1, 1e9);
        double mP = (bestDy + 1 == 0) ? mad0 : JBSLSMAD(pp, cp, w, h, bestDy + 1, 1e9);
        if (mM < 1e8 && mP < 1e8) {
            double denom = mM - 2.0 * bestMad + mP;
            if (denom > 1e-6) {
                sub = 0.5 * (mM - mP) / denom;
                if (sub > 0.5) sub = 0.5;
                else if (sub < -0.5) sub = -0.5;
            }
        }
    }
    if (outMad) *outMad = bestMad;
    return (double)bestDy + sub;
}

/* 两级：粗定位置 → 换算到细坐标 → 细精修 */
static double JBSLSEstimateDyFine(JBSLSGray finePrev, JBSLSGray fineCur,
                                  JBSLSGray coarsePrev, JBSLSGray coarseCur, double *outMad) {
    if (!finePrev.px || !fineCur.px) return 0;
    double coarseMad = 0;
    double cdy = JBSLSEstimateCoarse(coarsePrev, coarseCur, &coarseMad);
    double ratio = (coarsePrev.h > 0) ? (double)finePrev.h / (double)coarsePrev.h : 1.0;
    NSInteger guess = (NSInteger)lround(cdy * ratio);
    NSInteger band = (NSInteger)ceil(ratio * 1.2) + 2;
    return JBSLSRefine(finePrev, fineCur, (double)guess, band, outMad);
}

/* CVPixelBuffer -> CGImage：整块像素拷贝一份再建图。
 * 这里以前走 CIContext createCGImage，真机上采集刚起来一秒 SpringBoard 就整个重启
 * （日志：采集已开始 → 季伯快捷载入），原因是 SpringBoard 里初始化 Metal 上下文
 * 会把进程带下去。改成纯 CPU 的 memcpy + CGDataProvider，不碰 GPU。 */
static CGImageRef JBSCopyCGImageFromPixelBuffer(CVPixelBufferRef pb) {
    if (!pb) return NULL;
    if (CVPixelBufferGetPixelFormatType(pb) != kCVPixelFormatType_32BGRA) return NULL;
    CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    size_t stride = CVPixelBufferGetBytesPerRow(pb);
    const uint8_t *base = CVPixelBufferGetBaseAddress(pb);
    CGImageRef img = NULL;
    if (base && w > 15 && h > 15) {
        size_t len = stride * h;
        NSMutableData *d = [NSMutableData dataWithLength:len];
        if (d.length == len) {
            memcpy(d.mutableBytes, base, len);
            CGDataProviderRef prov = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
            if (prov) {
                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                img = CGImageCreate(w, h, 8, 32, stride, cs,
                                    kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little,
                                    prov, NULL, false, kCGRenderingIntentDefault);
                CGColorSpaceRelease(cs);
                CGDataProviderRelease(prov);
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
    return img;
}

/* 抓屏：CARenderServerRenderDisplay。
 *
 * 1.3.68 之前的调用缺了签名里最后两个 int（x, y），也没拿真正的 server port：
 *   void CARenderServerRenderDisplay(mach_port_t server, CFStringRef name,
 *                                    IOSurfaceRef surface, int x, int y);
 * 参数错位时它照样返回，但 surface 里什么都没有 —— 表现就是"抓屏不报错、
 * 拼出来 0 px"。这里按真实签名补齐，并把每一环的结果打出来，
 * 下次看日志就能确定卡在哪一环，不用再猜。
 *
 * 它不经过 ReplayKit 的取证服务，也不依赖 entitlement，是 SpringBoard 里
 * 唯一还能拿到"前台 App 合成画面"的同步取图口。 */
static void *JBSCARenderFn(void) {
    static void *fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = dlsym(RTLD_DEFAULT, "CARenderServerRenderDisplay");
        if (!fn) {
            JBSQuickLog(@"长截图：找不到 CARenderServerRenderDisplay");
            return NULL;
        }
    }
    return fn;
}

static uint32_t JBSCARenderPort(void) {
    static uint32_t port = 0;
    static BOOL tried = NO;
    if (tried) return port;
    tried = YES;
    void *pf = dlsym(RTLD_DEFAULT, "CARenderServerGetServerPort");
    if (pf) {
        port = ((uint32_t (*)(void *))pf)(NULL);
    }
    return port;
}

/* 采样平均亮度，用来识别"取到一张全黑图"——全黑说明这一帧是空的，
 * 不能当有效帧拼进去，否则用户拿到的长图开头就是一条黑边。 */
static int JBSCImageMeanLuma(CGImageRef img) {
    if (!img) return -1;
    size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    if (w < 8 || h < 8) return -1;
    uint8_t buf[16 * 16];
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef ctx = CGBitmapContextCreate(buf, 16, 16, 8, 16, gray, kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!ctx) return -1;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 16, 16), img);
    CGContextRelease(ctx);
    int sum = 0;
    for (int i = 0; i < 256; i++) sum += buf[i];
    return sum / 256;
}

static CGImageRef JBSCARenderScreen(void) {
    void *renderFn = JBSCARenderFn();
    if (!renderFn) return NULL;
    CGSize pt = UIScreen.mainScreen.bounds.size;
    CGFloat scale = UIScreen.mainScreen.scale > 0 ? UIScreen.mainScreen.scale : 3.0;
    size_t w = (size_t)lround(pt.width * scale);
    size_t h = (size_t)lround(pt.height * scale);
    if (w < 16 || h < 16) {
        JBSQuickLog(@"长截图：抓屏拿不到屏幕尺寸（%.0fx%.0f pt @%.1fx）", pt.width, pt.height, scale);
        return NULL;
    }
    NSDictionary *attrs = @{(__bridge NSString *)kIOSurfaceWidth: @(w),
                            (__bridge NSString *)kIOSurfaceHeight: @(h),
                            (__bridge NSString *)kIOSurfaceBytesPerElement: @4,
                            (__bridge NSString *)kIOSurfacePixelFormat: @(0x42475241)};
    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)attrs);
    if (!surf) {
        JBSQuickLog(@"长截图：抓屏 IOSurface 建不起来");
        return NULL;
    }
    uint32_t port = JBSCARenderPort();
    ((void (*)(uint32_t, CFStringRef, IOSurfaceRef, int, int))renderFn)(
        port, CFSTR("LCD"), surf, 0, 0);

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
    } else {
        JBSQuickLog(@"长截图：抓屏 surface 空 base=%d %zux%zu stride=%zu", base != NULL, sw, sh, stride);
    }
    IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
    CFRelease(surf);

    if (img) {
        static BOOL loggedOnce = NO;
        if (!loggedOnce) {
            loggedOnce = YES;
            JBSQuickLog(@"长截图：抓屏出图 %zux%zu port=%u 亮度=%d",
                        CGImageGetWidth(img), CGImageGetHeight(img), port, JBSCImageMeanLuma(img));
        }
    }
    return img;
}

#pragma mark - 宿主视图

/* 横幅是独立窗口，root view 铺满整屏；不处理触摸穿透的话用户根本滑不动页面 */
@interface JBSLongShotHostView : UIView
@end

@implementation JBSLongShotHostView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}
@end

#pragma mark - 会话

@class JBSLongShotSession;
static JBSLongShotSession *gJBSLongShot = nil;

@interface JBSLongShotSession : NSObject
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIView *bar;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UILabel *tipLabel;
@property (nonatomic, strong) NSTimer *ticker;
@property (nonatomic, strong) dispatch_queue_t workQueue;

@property (nonatomic, assign) CGContextRef canvas;
@property (nonatomic, assign) NSInteger canvasHeight;
@property (nonatomic, assign) NSInteger written;
@property (nonatomic, assign) NSInteger frames;
@property (nonatomic, assign) NSInteger topInsetPx;     /* 每帧顶部砍掉的输出像素高 */
@property (nonatomic, strong) NSMutableData *sig;
@property (nonatomic, assign) NSInteger sigRows;

@property (nonatomic, strong) NSData *anchorFine;
@property (nonatomic, assign) NSInteger anchorFineW;
@property (nonatomic, assign) NSInteger anchorFineH;
@property (nonatomic, strong) NSData *anchorCoarse;
/* 上一帧（每帧都换）：只用来判断"画面还动没动"。
 * anchor 在拒帧时故意不更新，拿它判静止会把"早就不动了"当成"一直在变"。 */
@property (nonatomic, strong) NSData *prevFine;
@property (nonatomic, assign) NSInteger prevFineW;
@property (nonatomic, assign) NSInteger prevFineH;
@property (nonatomic, strong) NSData *prevCoarse;
@property (nonatomic, assign) NSInteger prevCoarseW;
@property (nonatomic, assign) NSInteger prevCoarseH;
@property (nonatomic, assign) NSInteger anchorCoarseW;
@property (nonatomic, assign) NSInteger anchorCoarseH;
@property (nonatomic, assign) NSTimeInterval lastFeedAt;
@property (nonatomic, assign) BOOL moved;
@property (nonatomic, assign) NSTimeInterval stillSince;
@property (nonatomic, assign) NSInteger mismatchRun;
@property (nonatomic, assign) BOOL gaveUp;
@property (nonatomic, assign) NSTimeInterval lastAcceptedAt;
@property (nonatomic, assign) NSInteger feedCount;
@property (nonatomic, assign) BOOL capturing;
@property (nonatomic, assign) BOOL finishing;
@property (nonatomic, assign) NSTimeInterval beganAt;
@property (nonatomic, assign) NSTimeInterval lastMoveAt;
@property (nonatomic, assign) NSTimeInterval lastCandidateAt;
@property (nonatomic, assign) BOOL busyAppend;
@property (nonatomic, assign) NSInteger countdownLeft;
@property (nonatomic, assign) BOOL polling;          /* 已回退到逐帧抓屏 */
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) NSInteger pollMisses;   /* 抓屏连续落空次数 */
@property (nonatomic, assign) BOOL sysShotMode;       /* 已切到系统截图兜底 */
@property (nonatomic, assign) NSTimeInterval sysShotAskedAt;
@property (nonatomic, strong) NSMutableArray<NSString *> *sysShotFiles;
@property (nonatomic, assign) NSInteger sysShotMisses;
@end

@implementation JBSLongShotSession

- (void)dealloc {
    [_ticker invalidate];
    if (_canvas) CGContextRelease(_canvas);
}

#pragma mark 启动

- (void)start {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    if (screen.width < 1 || screen.height < 1) return;

    self.workQueue = dispatch_queue_create("com.jiboteng.quick.longshot", DISPATCH_QUEUE_SERIAL);
    self.canvasHeight = JBSLS_MaxHeight;
    self.written = 0;
    self.frames = 0;
    self.sigRows = 0;
    self.countdownLeft = JBSLS_Countdown;

    CGFloat pxPerPt = (CGFloat)JBSLS_OutWidth / screen.width;
    CGFloat statusPt = MAX(44.0, (CGFloat)CGRectGetHeight(
        UIApplication.sharedApplication.statusBarFrame));
    self.topInsetPx = (NSInteger)lround(statusPt * pxPerPt);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    self.canvas = CGBitmapContextCreate(NULL, JBSLS_OutWidth, (size_t)self.canvasHeight, 8,
                                        (size_t)JBSLS_OutWidth * 4, cs,
                                        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    /* 画布保持 CGBitmapContext 原生坐标系（y 向上、图像第 0 行在顶部）。
     * 翻转 CTM 会把每一帧图像本身也倒着画进来，之前拼出来的长图上下颠倒就是
     * 这个原因。正确做法是不翻转，让新帧从画布顶部往下排：
     * 第 N 帧的 y = 画布高 - 已写高度 - 本帧高度。 */
    if (!self.canvas) {
        JBSQuickLog(@"长截图：累积画布建不起来");
        [self teardown];
        return;
    }

    [self buildBar];
    [self tickCountdown];
    self.ticker = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                   target:self
                                                 selector:@selector(tickCountdown)
                                                 userInfo:nil
                                                  repeats:YES];
    JBSQuickLog(@"长截图：倒计时 %d 秒后开始采集", JBSLS_Countdown);
}

- (void)buildBar {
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
    JBSLongShotHostView *host = [[JBSLongShotHostView alloc]
                                 initWithFrame:UIScreen.mainScreen.bounds];
    host.backgroundColor = UIColor.clearColor;
    root.view = host;
    w.rootViewController = root;

    CGFloat sw = UIScreen.mainScreen.bounds.size.width;
    /* 横幅压在状态栏上（y=0，高 50）：拼接时每帧顶部 59pt 都裁掉，
     * 所以既能让用户看到进度，又不会被拼进长图。 */
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sw, 50)];
    bar.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    bar.layer.cornerRadius = 0;
    bar.layer.masksToBounds = YES;

    UILabel *big = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, 50, 50)];
    big.textColor = [UIColor colorWithRed:0.25 green:0.75 blue:0.95 alpha:1.0];
    big.font = [UIFont monospacedDigitSystemFontOfSize:26 weight:UIFontWeightBold];
    big.textAlignment = NSTextAlignmentCenter;
    [bar addSubview:big];

    UILabel *tip = [[UILabel alloc] initWithFrame:CGRectMake(66, 0, bar.bounds.size.width - 190, 50)];
    tip.textColor = UIColor.whiteColor;
    tip.numberOfLines = 2;
    tip.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    [bar addSubview:tip];

    UIButton *doneBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    doneBtn.frame = CGRectMake(bar.bounds.size.width - 118, 0, 56, 50);
    [doneBtn setTitle:@"完成" forState:UIControlStateNormal];
    doneBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [doneBtn setTitleColor:[UIColor colorWithRed:0.25 green:0.75 blue:0.95 alpha:1.0]
                  forState:UIControlStateNormal];
    [doneBtn addTarget:self action:@selector(doneTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:doneBtn];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.frame = CGRectMake(bar.bounds.size.width - 58, 0, 54, 50);
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont systemFontOfSize:13];
    [cancel setTitleColor:[UIColor colorWithWhite:0.72 alpha:1.0] forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(cancelTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:cancel];

    [host addSubview:bar];
    bar.alpha = 1.0;
    w.hidden = NO;

    self.window = w;
    self.bar = bar;
    self.countLabel = big;
    self.tipLabel = tip;
}

- (void)tickCountdown {
    if (self.finishing) return;
    if (self.countdownLeft <= 0) {
        [self beginCapture];
        return;
    }
    self.countLabel.text = [NSString stringWithFormat:@"%ld", (long)self.countdownLeft];
    self.tipLabel.text = @"长截图准备中\n倒计时结束后用手指往上滑";
    self.countdownLeft -= 1;
    if (self.countdownLeft <= 0) [self beginCapture];
}

#pragma mark 采集

- (void)beginCapture {
    [self.ticker invalidate];
    self.ticker = nil;
    if (self.finishing) return;

    JBScreenRecorder *rec = JBScreenRecorder.shared;
    if (rec.isRecording) {
        /* 用户自己开着系统录屏时先把那条停了，两套采集同时开会互相抢 */
        JBSQuickLog(@"长截图：系统正在录屏，先停掉再用采集通道");
        [rec stopSystemRecordingWithHandler:^(NSURL *url, NSError *e) {}];
        [rec stopCaptureWithHandler:^(NSError *e) {}];
    }
    self.capturing = YES;
    self.beganAt = [NSDate.date timeIntervalSince1970];
    self.lastMoveAt = self.beganAt;
    self.lastCandidateAt = 0;
    self.lastFeedAt = 0;
    self.moved = NO;
    self.anchorFine = nil;
    self.anchorCoarse = nil;

    /* 横幅留在状态栏那一格里：拼接时每帧顶部 59pt 整块裁掉，
     * 所以它不会进长图，但用户能一直看到进度、随时点「完成」。 */
    self.countLabel.text = @"●";
    self.tipLabel.text = @"用手指一直往上滑页面\n停手 2 秒自动出图，点「完成」立刻出图";
    JBSHapticImpact(1);

    __weak typeof(self) weakSelf = self;
    [rec startCaptureWithHandler:^(CMSampleBufferRef buffer, RPSampleBufferType type, BOOL *stop) {
        if (type != RPSampleBufferTypeVideo) return;
        [weakSelf handleSampleBuffer:buffer];
    }];
    /* 帧回调一旦断流（采集没起来、被系统打断），静止判断就永远等不到下一帧，
     * 所以主线程再挂一个 0.5 秒的兜底检查 */
    self.ticker = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                   target:self
                                                 selector:@selector(watchdog)
                                                 userInfo:nil
                                                  repeats:YES];
    JBSQuickLog(@"长截图：采集已请求开始");
}

- (void)handleSampleBuffer:(CMSampleBufferRef)sample {
    if (self.finishing || !self.capturing) return;
    CVPixelBufferRef pb = CMSampleBufferGetImageBuffer(sample);
    if (!pb) return;
    /* 像素必须在回调内拷完：CMSampleBuffer 一出回调就回收，
     * 把 CVPixelBuffer 带到别的队列上用，指针悬空就是秒崩。 */
    CGImageRef cg = JBSCopyCGImageFromPixelBuffer(pb);
    if (!cg) return;
    dispatch_async(self.workQueue, ^{
        @autoreleasepool {
            [self feedCGImage:cg];
            CGImageRelease(cg);
        }
    });
}

- (void)watchdog {
    if (self.finishing || !self.capturing) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (!self.polling && self.frames == 0 && now - self.beganAt > 1.8) {
        JBSQuickLog(@"长截图：取图通道就绪（SpringBoard 里始终走抓屏，与录屏无关，不是失败）");
        [self startPollingFallback];
        return;
    }
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：兜底超时，收尾");
        [self finish];
    }
}

#pragma mark 拼接（成帧 → 估计位移 → 只追加新露出的底部）

/* 一帧进来：缩两级灰度 → 估位移 → 决定要不要追加、追加多少。
 * 全部在 workQueue 上串行跑，不再需要 busyAppend 那种互斥。 */
- (void)feedCGImage:(CGImageRef)cg {
    if (self.finishing || !self.canvas || !cg) {
        JBSQuickLog(@"长截图：丢帧 收尾中=%d 画布=%d 图=%d",
                    self.finishing, self.canvas != NULL, cg != NULL);
        return;
    }
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    /* 最多约 8 帧/秒：估计一次要缩两级灰度，60fps 全算纯属浪费 */
    if (self.anchorFine && now - self.lastFeedAt < 0.06) return;
    self.lastFeedAt = now;
    self.feedCount += 1;

    JBSLSGray fineC = JBSLSGrayMake(cg, 720);
    JBSLSGray coarseC = JBSLSGrayMake(cg, 144);
    if (!fineC.px || !coarseC.px) {
        JBSQuickLog(@"长截图：灰度化失败，跳过这帧");
        return;
    }

    if (!self.anchorFine) {
        self.anchorFine = fineC.px;
        self.anchorFineW = fineC.w;
        self.anchorFineH = fineC.h;
        self.anchorCoarse = coarseC.px;
        self.anchorCoarseW = coarseC.w;
        self.anchorCoarseH = coarseC.h;
        [self appendImage:cg newSrcRows:(NSInteger)CGImageGetHeight(cg) fullFrame:YES];
        self.lastMoveAt = now;
        self.stillSince = 0;
        JBSQuickLog(@"长截图：首帧入画布 %zux%zu", CGImageGetWidth(cg), CGImageGetHeight(cg));
        return;
    }

    /* 连续拒帧说明手滑得比搜索范围快：临时放大单帧上限，追上为止 */
    gJBSLSMaxRatio = MIN(0.82, 0.42 + self.mismatchRun * 0.10);

    JBSLSGray fp = {self.anchorFineW, self.anchorFineH, self.anchorFine};
    JBSLSGray cp = {self.anchorCoarseW, self.anchorCoarseH, self.anchorCoarse};
    BOOL hasPrev = (self.prevFine && self.prevCoarse &&
                    self.prevFineW == fineC.w && self.prevFineH == fineC.h);
    JBSLSGray pv = {self.prevFineW, self.prevFineH, self.prevFine};
    JBSLSGray pc = {self.prevCoarseW, self.prevCoarseH, self.prevCoarse};

    /* 1) 先看"跟上一帧差多少"。这一项身兼两职：
     *    (a) 判静止 —— 必须用相邻帧，anchor 在拒帧时不更新，拿它比会把
     *        "用户早就不动了"判成"一直在变"；
     *    (b) 挡重复旧图 —— 1.3.80 真机同一张旧图连拒 69 帧，把 mismatchRun
     *        推到 69，直到 45 秒超时才收，看着就是"根本没识别到滑动"。 */
    double madPrev = -1;
    if (hasPrev) madPrev = JBSLSMAD(pv.px.bytes, fineC.px.bytes, pv.w, pv.h, 0, 1e9);
    if (madPrev >= 0 && madPrev < 0.20) {
        /* 跟上一帧一模一样：重复旧图或手停住了。不估计、不累 mismatchRun。 */
        [self checkStillAndTimeout:now];
        return;
    }
    if (madPrev >= 0.20) {
        self.stillSince = 0;
        self.lastMoveAt = now;
    } else if (self.stillSince <= 0) {
        self.stillSince = now;
    }

    /* 2) 两路同时估位移：
     *    A 跟"最后一个成功接进画布的帧"比 —— 没有累积误差，但手一滑快了就追不上；
     *    B 跟"上一帧"比 —— 永远只隔一帧，最容易匹配，代价是误差会累积。
     *    以前只有 A，滑快一点就全军覆没（真机 dy=232 mad=56 连拒 33 帧）。 */
    double mad0 = JBSLSMAD(fp.px.bytes, fineC.px.bytes, fp.w, fp.h, 0, 1e9);
    double dyA = 0, madA = mad0;
    if (mad0 > 0.25) dyA = JBSLSEstimateDyFine(fp, fineC, cp, coarseC, &madA);

    double dyB = 0, madB = 1e9;
    if (hasPrev && madPrev > 0.25) dyB = JBSLSEstimateDyFine(pv, fineC, pc, coarseC, &madB);

    double dyUse = 0, madUse = 1e9;
    BOOL fromPrev = NO;
    if (dyA > 3.0 && madA <= 20.0) {
        dyUse = dyA; madUse = madA;
    } else if (dyB > 3.0 && madB <= 18.0) {
        dyUse = dyB; madUse = madB; fromPrev = YES;
    }

    double srcH = (double)CGImageGetHeight(cg);
    NSInteger newRows = (dyUse > 3.0) ? (NSInteger)lround(dyUse * srcH / (double)fineC.h) : 0;
    BOOL ok = (newRows > 0 && (double)newRows <= srcH * gJBSLSMaxRatio);

    if (ok) {
        self.mismatchRun = 0;
        self.moved = YES;
        self.lastMoveAt = now;
        JBSQuickLog(@"长截图：位移 dy=%.1f mad=%.2f → %ld 源行（%s，距上帧 %.0fms）",
                    dyUse, madUse, (long)newRows, fromPrev ? "相邻帧" : "锚点",
                    (self.lastAcceptedAt > 0 ? (now - self.lastAcceptedAt) * 1000.0 : 0));
        self.lastAcceptedAt = now;
        [self appendImage:cg newSrcRows:newRows fullFrame:NO];
        NSInteger gotFrames = self.frames;
        NSInteger gotPx = self.written;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.gaveUp && gotFrames > 1)
                self.tipLabel.text = [NSString stringWithFormat:
                    @"已接 %ld 段 · 高度 %ld px\n继续滑，停手 2 秒自动出图",
                    (long)gotFrames, (long)gotPx];
        });
    } else {
        self.mismatchRun += 1;
        JBSQuickLog(@"长截图：跳过这帧 A(dy=%.1f mad=%.2f) B(dy=%.1f mad=%.2f)，连续 %ld 帧",
                    dyA, madA, dyB, madB, (long)self.mismatchRun);
        /* 两路都追不上：中间那段已经被甩过去了，别死等到 45 秒——
         * 直接从这里重新锚定，宁可有一处接缝，也别只剩十几段。 */
        if (self.mismatchRun >= 10) {
            JBSQuickLog(@"长截图：连续 %ld 帧对不上，跳过中间那段，从这里重新接着接",
                        (long)self.mismatchRun);
            self.mismatchRun = 0;
        } else if (self.mismatchRun >= 6 && self.frames <= 1) {
            self.gaveUp = YES;
            dispatch_async(dispatch_get_main_queue(), ^{ [self finish]; });
            return;
        }
    }

    /* 上一帧：每帧都换（判静止、当 B 通道参考） */
    self.prevFine = fineC.px;
    self.prevFineW = fineC.w;
    self.prevFineH = fineC.h;
    self.prevCoarse = coarseC.px;
    self.prevCoarseW = coarseC.w;
    self.prevCoarseH = coarseC.h;

    /* 锚点只在"这帧可信"时更新：用了相邻帧兜底的（fromPrev）也重锚，
     * 因为锚点已经旧到追不上了。 */
    if (self.mismatchRun == 0) {
        self.anchorFine = fineC.px;
        self.anchorFineW = fineC.w;
        self.anchorFineH = fineC.h;
        self.anchorCoarse = coarseC.px;
        self.anchorCoarseW = coarseC.w;
        self.anchorCoarseH = coarseC.h;
    }

    [self checkStillAndTimeout:now];
}

/* 静止 2 秒 / 总时长超时 都在这里判：两处（重复帧早退、正常走完）共用 */
- (void)checkStillAndTimeout:(NSTimeInterval)now {
    if (self.finishing) return;
    if (self.stillSince > 0 && self.frames >= JBSLS_MinFrames &&
        now - self.stillSince >= JBSLS_StillSeconds) {
        JBSQuickLog(@"长截图：手停 %.1fs（已接 %ld 帧），出图",
                    now - self.stillSince, (long)self.frames);
        dispatch_async(dispatch_get_main_queue(), ^{ [self finish]; });
        return;
    }
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：超过 %.0fs，收尾", JBSLS_MaxSeconds);
        dispatch_async(dispatch_get_main_queue(), ^{ [self finish]; });
    }
}

/* 把这一帧的底部 newRows 行（源像素行）接到画布底部。
 * 首帧 fullFrame=YES：整屏接进去（含状态栏，之后不会重复出现）。 */
- (void)appendImage:(CGImageRef)cg newSrcRows:(NSInteger)newRows fullFrame:(BOOL)full {
    if (self.finishing || !self.canvas || !cg) return;
    size_t sw = CGImageGetWidth(cg), sh = CGImageGetHeight(cg);
    if (sw < 16 || sh < 16) {
        JBSQuickLog(@"长截图：丢帧 尺寸太小 %zux%zu", sw, sh);
        return;
    }
    /* 状态栏那一条每帧都在变（时间、电量），拼接时统一砍掉 */
    NSInteger srcTop = (NSInteger)lround((CGFloat)self.topInsetPx * (CGFloat)sw / JBSLS_OutWidth);
    if (srcTop < 0) srcTop = 0;
    if (srcTop > (NSInteger)sh - 16) srcTop = (NSInteger)sh - 16;
    CGRect cropRect = CGRectMake(0, (CGFloat)srcTop, (CGFloat)sw, (CGFloat)((NSInteger)sh - srcTop));
    CGImageRef body = CGImageCreateWithImageInRect(cg, cropRect);
    /* 注意：body 非空时 use 就是 body 本身（不再额外 retain），
     * 所以全函数只释放 use 一次。曾经这里 body 与 use 各 release 一次，
     * 同一张 CGImage 被释放两遍，真机上表现为 CFRelease 里 SIGBUS。 */
    CGImageRef use = body ? body : CGImageRetain(cg);

    NSInteger bodyW = (NSInteger)CGImageGetWidth(use);
    NSInteger bodyH = (NSInteger)CGImageGetHeight(use);
    if (bodyW < 16 || bodyH < 16) {
        CGImageRelease(use);
        return;
    }
    NSInteger takeSrc = full ? bodyH : MIN(newRows, bodyH);
    if (takeSrc < 2) {
        CGImageRelease(use);
        return;
    }
    NSInteger takePx = (NSInteger)lround((CGFloat)takeSrc * JBSLS_OutWidth / (CGFloat)bodyW);
    if (takePx < 2) {
        CGImageRelease(use);
        return;
    }
    if (self.written + takePx > self.canvasHeight) {
        takePx = self.canvasHeight - self.written;
        if (takePx < 2) {
            JBSQuickLog(@"长截图：到高度上限，后续帧不再接");
            CGImageRelease(use);
            return;
        }
    }

    CGRect sub = CGRectMake(0, (CGFloat)((NSInteger)bodyH - takeSrc), (CGFloat)bodyW,
                            (CGFloat)takeSrc);
    CGImageRef piece = CGImageCreateWithImageInRect(use, sub);
    CGRect dst = CGRectMake(0, (CGFloat)(self.canvasHeight - self.written - takePx),
                            JBSLS_OutWidth, (CGFloat)takePx);
    CGContextDrawImage(self.canvas, dst, piece ? piece : use);
    if (piece) CGImageRelease(piece);
    self.written += takePx;
    self.frames += 1;
    CGImageRelease(use);
    JBSQuickLog(@"长截图：第 %ld 帧 接入 %ld 源行 → %ld px（累计 %ld px）",
                (long)self.frames, (long)takeSrc, (long)takePx, (long)self.written);
}

#pragma mark 抓屏回退

- (void)startPollingFallback {
    if (self.polling || self.finishing) return;
    self.polling = YES;
    [JBScreenRecorder.shared stopCaptureWithHandler:^(NSError *e) {}];
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    self.beganAt = now;
    self.lastMoveAt = now;
    self.lastCandidateAt = 0;
    self.moved = NO;
    self.anchorFine = nil;
    self.anchorCoarse = nil;
    self.bar.hidden = YES;          /* 抓屏抓的是屏幕合成，横幅必须先撤 */
    [self.pollTimer invalidate];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.10
                                                      target:self
                                                    selector:@selector(pollScreen)
                                                    userInfo:nil
                                                     repeats:YES];
    self.tipLabel.text = @"用手指一直往上滑页面\n停手 8 秒自动出图，点「完成」立刻出图";
    JBSQuickLog(@"长截图：已切到抓屏模式（0.1 秒一帧）");
}

- (void)pollScreen {
    if (self.finishing || !self.polling) return;
    CGImageRef cg = JBSCARenderScreen();
    if (!cg) {
        /* 连续取不到就换"系统截图"那条路（iOS 16 上个别机型渲染服务器不给图） */
        self.pollMisses += 1;
        if (self.pollMisses % 5 == 1) {
            JBSQuickLog(@"长截图：抓屏取不到画面（第 %ld 次）", (long)self.pollMisses);
        }
        if (self.pollMisses >= 5) [self startSystemShotFallback];
        return;
    }
    /* 全黑图不算画面：渲染服务器还没画出内容时就是一张黑图 */
    int luma = JBSCImageMeanLuma(cg);
    if (luma >= 0 && luma < 3) {
        CGImageRelease(cg);
        self.pollMisses += 1;
        if (self.pollMisses % 5 == 1) {
            JBSQuickLog(@"长截图：抓屏拿到全黑图（第 %ld 次）", (long)self.pollMisses);
        }
        if (self.pollMisses >= 5) [self startSystemShotFallback];
        return;
    }
    self.pollMisses = 0;
    dispatch_async(self.workQueue, ^{
        @autoreleasepool {
            [self feedCGImage:cg];
            CGImageRelease(cg);
        }
    });

    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    /* 静止收尾统一由 feedCGImage 判定（它才知道最后一帧什么时候接进来），
     * 这里只兜总时长，免得两条路径各收一次、日志打两遍。 */
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：抓屏模式超过 %.0f 秒，收尾", JBSLS_MaxSeconds);
        [self finish];
    }
}

#pragma mark 系统截图兜底

/* 渲染服务器和 ReplayKit 都不给图时的最后一条路：
 * 让系统自己截屏（Swift 键+电源那条完全一样的路径，必然能截到前台 App），
 * 再从 DCIM 里把刚生成的那张读出来。截完就删，不在相册里留垃圾。
 * 间隔 0.6 秒，比抓屏慢，但"一定能出图"比"快但空"重要。 */
void JBSQuickTriggerSystemShot(void) {
    Class cls = objc_getClass("SBScreenShotter");
    if (cls) {
        id inst = nil;
        SEL shared = NSSelectorFromString(@"sharedInstance");
        if ([(id)cls respondsToSelector:shared]) {
            inst = ((id (*)(id, SEL))objc_msgSend)((id)cls, shared);
        }
        for (NSString *name in @[@"saveScreenshot:", @"takeScreenshot:"]) {
            SEL sel = NSSelectorFromString(name);
            if (!inst || ![inst respondsToSelector:sel]) continue;
            @try {
                if ([name hasSuffix:@":"]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(inst, sel, YES);
                } else {
                    ((void (*)(id, SEL))objc_msgSend)(inst, sel);
                }
                return;
            } @catch (__unused id e) { }
        }
    }
    Class sc = objc_getClass("SSScreenCapturer");
    if (!sc) {
        dlopen("/System/Library/PrivateFrameworks/ScreenshotService.framework/ScreenshotService",
               RTLD_NOW);
        sc = objc_getClass("SSScreenCapturer");
    }
    SEL take = NSSelectorFromString(@"takeScreenshot");
    if (sc && [(id)sc respondsToSelector:take]) {
        @try { ((void (*)(id, SEL))objc_msgSend)((id)sc, take); } @catch (__unused id e) { }
    }
}

/* DCIM 里 since 之后新出现的截图（按文件名取最大，IMG_ 序号是递增的） */
static NSString *JBSLSNewestShotSince(NSTimeInterval since) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = @"/var/mobile/Media/DCIM";
    NSArray<NSString *> *subs = [fm contentsOfDirectoryAtPath:root error:NULL];
    NSString *best = nil;
    for (NSString *sub in subs) {
        NSString *dir = [root stringByAppendingPathComponent:sub];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;
        NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *f in files) {
            NSString *low = f.lowercaseString;
            if (!([low hasSuffix:@".png"] || [low hasSuffix:@".jpg"] ||
                  [low hasSuffix:@".jpeg"] || [low hasSuffix:@".heic"])) continue;
            NSString *p = [dir stringByAppendingPathComponent:f];
            NSDictionary *at = [fm attributesOfItemAtPath:p error:NULL];
            NSTimeInterval t = [at[NSFileModificationDate] timeIntervalSince1970];
            if (t < since) continue;
            if (!best || [p compare:best] == NSOrderedDescending) best = p;
        }
    }
    return best;
}

- (void)startSystemShotFallback {
    if (self.finishing || self.sysShotMode) return;
    self.sysShotMode = YES;
    JBSQuickLog(@"长截图：渲染服务器不给图，改用系统截图通道（0.6 秒一张）");
    self.bar.hidden = YES;
    [self.pollTimer invalidate];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.6
                                                      target:self
                                                    selector:@selector(pollSystemShot)
                                                    userInfo:nil
                                                     repeats:YES];
    if (!self.sysShotFiles) self.sysShotFiles = [NSMutableArray array];
    self.sysShotAskedAt = NSDate.date.timeIntervalSince1970 - 1.0;
    JBSQuickTriggerSystemShot();
}

- (void)pollSystemShot {
    if (self.finishing || !self.polling) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (now - self.beganAt > JBSLS_MaxSeconds) {
        JBSQuickLog(@"长截图：系统截图模式超过 %.0f 秒，收尾", JBSLS_MaxSeconds);
        [self finish];
        return;
    }
    /* 上一轮触发的图落地了就读进来 */
    NSString *path = JBSLSNewestShotSince(self.sysShotAskedAt);
    if (path) {
        self.sysShotAskedAt = now;
        self.sysShotMisses = 0;
        [self.sysShotFiles addObject:path];
        UIImage *img = [UIImage imageWithContentsOfFile:path];
        CGImageRef cg = img.CGImage ? CGImageRetain(img.CGImage) : NULL;
        if (cg) {
            dispatch_async(self.workQueue, ^{
                @autoreleasepool {
                    [self feedCGImage:cg];
                    CGImageRelease(cg);
                }
            });
        }
    } else {
        self.sysShotMisses += 1;
        if (self.sysShotMisses == 6) {
            JBSQuickLog(@"长截图：系统截图也没生成新图，检查相册权限/截图服务");
        }
    }
    JBSQuickTriggerSystemShot();

}

/* 自己触发系统截的那几张图用完就删，别污染用户相册 */
- (void)cleanupSystemShots {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in self.sysShotFiles) {
        if (path.length) [fm removeItemAtPath:path error:NULL];
    }
    [self.sysShotFiles removeAllObjects];
}

#pragma mark 收尾

- (void)doneTapped {
    JBSQuickLog(@"长截图：用户点完成");
    [self finish];
}

- (void)cancelTapped {
    JBSQuickLog(@"长截图：用户取消");
    self.finishing = YES;
    if (self.capturing) {
        self.capturing = NO;
        [JBScreenRecorder.shared stopCaptureWithHandler:^(NSError *e) {}];
    }
    [self teardown];
    JBSToastShow(@"长截图已取消");
}

- (void)finish {
    if (self.finishing) return;
    self.finishing = YES;
    [self.ticker invalidate];
    self.ticker = nil;
    if (self.capturing) {
        self.capturing = NO;
        [JBScreenRecorder.shared stopCaptureWithHandler:^(NSError *e) {}];
    }

    /* 先把画布从拼接队列手里接过来（只是指针搬运，不等出图），
     * 然后立刻 teardown 收掉横幅、恢复短柄——用户马上就能继续操作。
     * 出图、编 PNG、写相册全部在后台线程做，不再占着主线程。 */
    __block CGContextRef canvas = NULL;
    __block NSInteger written = 0;
    __block NSInteger frames = 0;
    __block NSInteger feeds = 0;
    __block BOOL gaveUp = NO;
    dispatch_sync(self.workQueue, ^{
        canvas = self.canvas;   /* 直接搬走所有权，teardown 时不再释放 */
        self.canvas = NULL;
        written = self.written;
        frames = self.frames;
        feeds = self.feedCount;
        gaveUp = self.gaveUp;
    });
    [self cleanupSystemShots];
    [self teardown];

    if (!canvas || written < 40) {
        if (canvas) CGContextRelease(canvas);
        JBSQuickLog(@"长截图：没拼出内容（%ld px）", (long)written);
        JBSToastShow(@"长截图没拼出内容，再试一次");
        return;
    }

    /* 后台出图：主线程这里彻底撒手 */
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        CGImageRef full = CGBitmapContextCreateImage(canvas);
        CGContextRelease(canvas);
        UIImage *out = nil;
        if (full) {
            CGRect crop = CGRectMake(0, 0, JBSLS_OutWidth, written);
            CGImageRef part = CGImageCreateWithImageInRect(full, crop);
            if (part) {
                out = [UIImage imageWithCGImage:part scale:1.0 orientation:UIImageOrientationUp];
                CGImageRelease(part);
            }
            CGImageRelease(full);
        }
        if (!out) {
            dispatch_async(dispatch_get_main_queue(), ^{
                JBSToastShow(@"长截图出图失败，再试一次");
            });
            return;
        }
        NSString *dir = @"/var/mobile/Library/JiboQuick/shots";
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                 attributes:nil error:NULL];
        NSDateFormatter *f = [NSDateFormatter new];
        f.dateFormat = @"yyyyMMdd-HHmmss";
        NSString *path = [dir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"long-%@.png", [f stringFromDate:NSDate.date]]];
        NSData *png = UIImagePNGRepresentation(out);
        BOOL wrote = png && [png writeToFile:path atomically:YES];
        UIImageWriteToSavedPhotosAlbum(out, nil, NULL, NULL);
        JBSQuickLog(@"长截图：保存 %@（收到 %ld 帧，接入 %ld 帧，后台完成）写入=%d",
                    path, (long)feeds, (long)frames, wrote);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (frames <= 1) {
                JBSToastShow(gaveUp ? @"画面变化太大（切 App / 转场会这样）\n这张只有 1 屏，已存相册"
                                    : @"没检测到滑动：手指往上滑页面\n这张只有 1 屏，已存相册");
                return;
            }
            JBSToastShow([NSString stringWithFormat:@"长截图已存到相册 · 共 %ld 段", (long)frames]);
        });
    });
}

- (void)teardown {
    [self.ticker invalidate];
    self.ticker = nil;
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    self.polling = NO;
    self.window.hidden = YES;
    self.window = nil;
    self.bar = nil;
    self.countLabel = nil;
    self.tipLabel = nil;
    if (self.canvas) { CGContextRelease(self.canvas); self.canvas = NULL; }
    self.anchorFine = nil;
    self.anchorCoarse = nil;
    self.anchorFineW = self.anchorFineH = 0;
    self.prevFine = nil;
    self.prevFineW = self.prevFineH = 0;
    self.anchorCoarseW = self.anchorCoarseH = 0;
    self.written = 0;
    self.frames = 0;
    [[JBSQuickController shared] endScreenshotHiding];
    if (gJBSLongShot == self) gJBSLongShot = nil;
}

@end

#pragma mark - 对外

BOOL JBSQuickLongShotStart(void) {
    if (gJBSLongShot) {
        JBSQuickLog(@"长截图：已经在一个会话里了");
        return YES;
    }
    JBSLongShotSession *s = [JBSLongShotSession new];
    gJBSLongShot = s;
    [s start];
    if (!s.canvas) { gJBSLongShot = nil; return NO; }
    return YES;
}

void JBSQuickLongShotCancel(void) {
    [gJBSLongShot teardown];
    gJBSLongShot = nil;
}

BOOL JBSQuickLongShotActive(void) {
    return gJBSLongShot != nil;
}

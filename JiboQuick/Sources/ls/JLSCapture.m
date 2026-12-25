/* JLSCapture.m — ReplayKit 屏幕采集实现（tweak 版）
 *
 * 关键点（都是踩过的坑）：
 * 1. RPScreenRecorder 的 startCaptureWithHandler 只有在**进程里有录制权限**时才成功；
 *    在 SpringBoard 里跑 tweak 是可行路径（Angel 服务同进程域）。
 * 2. CMSampleBuffer 的像素格式真机是 'BGRA'（kCVPixelFormatType_32BGRA），
 *    不是 RGBA，直接按 RGBA 读会把 R/B 对调，灰度权重偏差导致位移估计变差。
 * 3. sampleBuffer 会在 handler 返回后失效 → 必须在 handler 内拷出来。
 * 4. 不能在 handler 里做耗时拼接（会拖慢系统合成、掉帧）→ 只入队。
 */
#import <Foundation/Foundation.h>
#import <ReplayKit/ReplayKit.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreMedia/CoreMedia.h>
#include <stdlib.h>
#include <string.h>
#import "JLSCapture.h"
#import "JLSQueue.h"

/* objc_msgSend 必须强转成精确原型才能正确传参（这是 ObjC 的标准做法）。
 * 编译器会把强转报成 cast-function-type-mismatch，属于预期噪声，局部屏蔽。 */
#import <objc/runtime.h>
#import <objc/message.h>

@interface JLSCaptureBox : NSObject
@end

static JLSCapture *gCap = NULL;
static volatile int gPushEnabled = 1;

void JLSCaptureSetPushEnabled(int on) { gPushEnabled = on ? 1 : 0; }
static dispatch_queue_t gWorkQ = NULL;

/* 像素格式转换：BGRA / RGBA / 420v 都处理。
 * 返回 malloc 的 RGBA 缓冲，调用者负责 free（放进 JLSRGBA.px）。 */
int JLSRGBAFromCVPixelBuffer(void *pixelBuffer, JLSRGBA *out) {
    if (!pixelBuffer || !out) return -1;
    CVPixelBufferRef pb = (CVPixelBufferRef)pixelBuffer;

    if (CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return -1;

    size_t w = CVPixelBufferGetWidth(pb);
    size_t h = CVPixelBufferGetHeight(pb);
    OSType fmt = CVPixelBufferGetPixelFormatType(pb);
    uint8_t *base = (uint8_t *)CVPixelBufferGetBaseAddress(pb);
    size_t bpr = CVPixelBufferGetBytesPerRow(pb);

    if (!base || w < 16 || h < 16) {
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        return -1;
    }

    /* 降采样输出，长截图不需要全分辨率：
     * 2x 屏 1290x2796 全量拷贝每帧 14MB，30fps 就是 420MB/s，手机扛不住。
     * 按宽度归一到 ~720 宽（1x 逻辑分辨率量级），精度足够且省 4 倍内存。 */
    /* 宽度归一到 ~720（1x 逻辑分辨率量级）：原写法 while(targetW/(scale*2)>=700)
     * 在 1290 宽下 scale 永远是 1，等于没降采样，画布会吃到 1290×N×4 内存 */
    int scale = 1;
    while ((int)w / ((scale + 1) * 700) > 0) scale += 1;
    int targetW = (int)w / scale;
    int targetH = (int)h / scale;
    if (targetW < 32 || targetH < 32) {
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        return -1;
    }

    size_t stride = (size_t)targetW * 4;
    uint8_t *dst = (uint8_t *)malloc(stride * (size_t)targetH);
    if (!dst) {
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        return -1;
    }

    BOOL isBGRA = (fmt == kCVPixelFormatType_32BGRA);
    BOOL isRGBA = (fmt == kCVPixelFormatType_32RGBA);
    BOOL isARGB = (fmt == kCVPixelFormatType_32ARGB);

    if (isBGRA || isRGBA || isARGB) {
        for (int y = 0; y < targetH; y++) {
            const uint8_t *src = base + (size_t)(y * scale) * bpr;
            uint8_t *d = dst + (size_t)y * stride;
            for (int x = 0; x < targetW; x++) {
                const uint8_t *p = src + (size_t)(x * scale) * 4;
                uint8_t r, g, b;
                if (isBGRA)      { b = p[0]; g = p[1]; r = p[2]; }
                else if (isRGBA) { r = p[0]; g = p[1]; b = p[2]; }
                else             { r = p[1]; g = p[2]; b = p[3]; }   /* ARGB */
                d[x * 4 + 0] = r;
                d[x * 4 + 1] = g;
                d[x * 4 + 2] = b;
                d[x * 4 + 3] = 255;
            }
        }
    } else if (fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
               fmt == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
        /* Y 平面足够做位移估计；色度丢弃（输出用第一帧的 RGB，见 StitchCore 说明） */
        const uint8_t *yp = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
        size_t ys = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
        if (!yp) {
            free(dst);
            CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
            return -1;
        }
        for (int y = 0; y < targetH; y++) {
            const uint8_t *src = yp + (size_t)(y * scale) * ys;
            uint8_t *d = dst + (size_t)y * stride;
            for (int x = 0; x < targetW; x++) {
                uint8_t v = src[x * scale];
                d[x * 4 + 0] = v; d[x * 4 + 1] = v; d[x * 4 + 2] = v; d[x * 4 + 3] = 255;
            }
        }
    } else {
        free(dst);
        CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
        return -1;
    }

    CVPixelBufferUnlockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);

    out->px = dst;
    out->w = targetW;
    out->h = targetH;
    out->stride = (int)stride;
    out->t = 0;
    return 0;
}

void JLSCaptureInit(JLSCapture *cap) {
    if (!cap) return;
    memset(cap, 0, sizeof *cap);
    cap->wantMic = 0;
}

int JLSCaptureAvailable(void) {
    Class cls = objc_getClass("RPScreenRecorder");
    if (!cls) return 0;
    id rec = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("sharedRecorder"));
    if (!rec) return 0;
    BOOL avail = ((BOOL (*)(id, SEL))objc_msgSend)(rec, sel_registerName("isAvailable"));
    return avail ? 1 : 0;
}

int JLSCaptureStart(JLSCapture *cap, JLSFrameCallback onFrame, void *ctx) {
    if (!cap || cap->running) return -1;
    Class cls = objc_getClass("RPScreenRecorder");
    if (!cls) return -1;

    id rec = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("sharedRecorder"));
    if (!rec) return -1;

    if (!gWorkQ) {
        gWorkQ = dispatch_queue_create("com.jiboteng.longshot.frames", NULL);
    }

    cap->onFrame = onFrame;
    cap->ctx = ctx;
    cap->frameCount = 0;
    cap->droppedCount = 0;
    cap->gotFirstFrame = 0;
    cap->startTime = 0;
    gCap = cap;

    /* 麦克风关掉：长截图不需要声音，开着会触发麦克风权限弹窗打断流程 */
    ((void (*)(id, SEL, BOOL))objc_msgSend)(rec, sel_registerName("setMicrophoneEnabled:"), NO);

    /* sampleBufferHandler: (CMSampleBufferRef, RPSampleBufferType, BOOL *stop) */
    void (^handler)(CMSampleBufferRef, NSInteger, BOOL *) =
    ^(CMSampleBufferRef sbuf, NSInteger type, BOOL *stop) {
        if (!gCap || !gCap->running) return;
        if (type != 1) return;                    /* 只取视频 */
        if (!sbuf) return;

        /* 拷出来再入队：handler 返回后 sbuf 失效 */
        JLSRGBA f = {0};
        CVImageBufferRef img = CMSampleBufferGetImageBuffer(sbuf);
        if (!img) return;
        if (JLSRGBAFromCVPixelBuffer((void *)img, &f) != 0) {
            gCap->droppedCount++;
            return;
        }
        CMTime ts = CMSampleBufferGetPresentationTimeStamp(sbuf);
        f.t = CMTimeGetSeconds(ts);

        gCap->frameCount++;
        if (!gCap->gotFirstFrame) {
            gCap->gotFirstFrame = 1;
            gCap->lastW = f.w;
            gCap->lastH = f.h;
        }
        /* 入队：队列里只放"最新一帧"策略，处理不过来时丢旧的，
         * 保证静止检测永远基于最新画面（旧帧只会让判定滞后） */
        if (gPushEnabled) JLSQueuePushLatest(&f);
        else { if (f.px) free(f.px); }   /* 不要这帧：自己释放，免得漏 */
    };

    void (^done)(NSError *) = ^(NSError *err) {
        if (err && gCap) gCap->droppedCount += 1000;   /* 用大数标记启动失败 */
    };

    cap->running = 1;
    ((void (*)(id, SEL, id, id))objc_msgSend)(rec,
        sel_registerName("startCaptureWithHandler:completionHandler:"), handler, done);
    return 0;
}

void JLSCaptureStop(JLSCapture *cap) {
    if (!cap || !cap->running) return;
    cap->running = 0;
    gCap = NULL;
    Class cls = objc_getClass("RPScreenRecorder");
    id rec = ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("sharedRecorder"));
    if (rec) {
        ((void (*)(id, SEL, id))objc_msgSend)(rec, sel_registerName("stopCaptureWithHandler:"),
            ^(NSError *err) { (void)err; });
    }
}
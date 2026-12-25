/* JLSCapture.h — ReplayKit 屏幕采集 → RGBA 帧
 *
 * 为什么用 startCapture 而不是 startRecording：
 *   startRecording 只能拿到"录完的一个视频文件"，还要自己解封装解码；
 *   startCapture 每帧直接给 CMSampleBuffer，省掉整条视频管线，
 *   延迟低、时序准，正好贴合"检测到静止马上停"的实时需求。
 *
 * 为什么不用 UIScreen 截图轮询兜底：
 *   截图 JSON 走 XPC 每秒最多 2~3 张，滑动时会漏帧导致拼接错位。
 *   真机 ReplayKit 在 SpringBoard 里是原生可用的（Angel 服务常驻）。
 */
#ifndef JLS_CAPTURE_H
#define JLS_CAPTURE_H
#include <stdint.h>
#include "JLSFrame.h"

typedef void (*JLSFrameCallback)(const JLSRGBA *frame, void *ctx);

typedef struct {
    int      running;
    int      wantMic;          /* 是否要麦克风（长截图不需要，默认关，省权限弹窗） */
    int      gotFirstFrame;
    int      frameCount;
    int      droppedCount;
    int      lastW, lastH;
    double   startTime;
    double   lastFrameTime;
    JLSFrameCallback onFrame;
    void    *ctx;
} JLSCapture;

void JLSCaptureInit(JLSCapture *cap);
int  JLSCaptureAvailable(void);

/* 开始采集。onFrame 在**后台队列**被调用（不要在里面碰 UIKit）。 */
int  JLSCaptureStart(JLSCapture *cap, JLSFrameCallback onFrame, void *ctx);
void JLSCaptureStop(JLSCapture *cap);

/* 帧是否入队（1=入队，默认）。宿主改用抓屏时置 0：ReplayKit 回调仍计数，
 * 但不再占单槽队列，避免把抓屏帧顶掉 */
void JLSCaptureSetPushEnabled(int on);

/* 把 CMSampleBuffer 里的 BGRA/BGRA 像素拷成 RGBA。返回 0 成功。
 * 只在 ObjC 侧调用；拷完即可交给算法层（CMSampleBuffer 会被系统回收）。 */
int  JLSRGBAFromCVPixelBuffer(void *pixelBuffer, JLSRGBA *out);

#endif
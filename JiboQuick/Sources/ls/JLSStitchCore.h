/* JLSStitchCore.h — 把流程/采集/拼接粘起来的核心（ObjC 与算法层之间的唯一交界）
 *
 * 设计原则：这个文件**不 import UIKit**，只依赖 Foundation 的 NSString/NSData
 * 以便在 tweak 里跟算法层一起编译；UI 面板只读它的状态字符串和进度。
 */
#ifndef JLS_STITCH_CORE_H
#define JLS_STITCH_CORE_H
#include "JLSFlow.h"
#include "JLSCapture.h"
#include "JLStitch.h"

typedef struct {
    JLSFlow     flow;
    JLSStitcher stitcher;
    JLSCapture  capture;

    int         insetsSet;
    int         insetsTop;
    int         insetsBottom;

    int         lastRGBAValid;
    int         lastW, lastH;
    double      lastTickTime;
    double      lastDiff;

    int         haveAnyFrame;
    int         finished;
    int         ok;
    char        statusText[128];
    char        outPath[512];
    int         outW, outH;

    /* 上一次成功追加时的"进度"：已拼行数，给面板画进度 */
    int         progressRows;
} JLSStitchCore;

void JLSStitchCoreInit(JLSStitchCore *c);

/* 单调时间（宿主实现）：倒计时/静止判定都用它 */
double JLSMonotonic(void);

/* 立刻结算（用户点「完成」时用）：不走取消，画布保留、照常出图 */
int JLSStitchCoreStopNow(JLSStitchCore *c, double now);

/* 设置要裁掉的固定栏（状态栏/底部横条），单位是**采集帧像素**。
 * 建议由面板传进来时用采集帧高度比例换算，避免机型差异出错。 */
void JLSStitchCoreSetInsets(JLSStitchCore *c, int topPx, int bottomPx);

/* 开始一轮：进入 2 秒倒计时。now 用 JLSMonotonic()。 */
void JLSStitchCoreBegin(JLSStitchCore *c, double now);

/* 取消 */
void JLSStitchCoreCancel(JLSStitchCore *c);

/* 每帧驱动（主线程或专用队列调用都可，内部不自加锁，调用者保证串行）。
 * 返回 1 表示流程已结束（可以去看 c->ok / c->outPath）。 */
int  JLSStitchCoreTick(JLSStitchCore *c, double now);

/* 结果图存到相册/文件（ios 层实现），core 只负责给出 PNG 数据。 */
int  JLSStitchCoreEncodePNG(JLSStitchCore *c, uint8_t **out, size_t *outLen);

const char *JLSStitchCoreStatus(JLSStitchCore *c, double now);
int  JLSStitchCoreCountdown(JLSStitchCore *c, double now);
void JLSStitchCoreFree(JLSStitchCore *c);

#endif
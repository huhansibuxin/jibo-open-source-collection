/* JLSStitchCore.c — 编排层（倒计时 → 采集 → 静止判定 → 拼接 → PNG）
 *
 * 这里把三件事串起来，顺序很重要：
 *  1. 倒计时结束才 startCapture（否则前 2 秒的静止画面会被算进"没动"，
 *     用户一滑就会被误判为"从静止到运动"，静止累计从 0 开始没错，
 *     但 2 秒缓冲会让 ReplayKit 起会话的那一帧跳变被当成运动 → 白等）
 *  2. 每拍先取最新帧 → 算与上一帧的像素差 → 交给状态机决定是否停
 *  3. 停止后**先冻结画布**再编码 PNG，避免编码期间还有帧进来改画布
 */
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <stdlib.h>
#include "JLSStitchCore.h"
#include "JLSQueue.h"
#include "JLSPng.h"

/* 帧来源交给宿主（SpringBoard 侧）：
 * 这个文件原来直接起 ReplayKit，但真机实测 SpringBoard 里 startCapture
 * 可以"成功"却永远拿不到帧，所以采集换成宿主的抓屏通道，算法层原样保留。 */
extern void JLSHostCaptureStart(void);
extern void JLSHostCaptureStop(void);
/* 采集按用户原设计走 ReplayKit startCapture；宿主只负责"没帧时切抓屏"的兜底 */

void JLSStitchCoreInit(JLSStitchCore *c) {
    if (!c) return;
    memset(c, 0, sizeof *c);
    JLSFlowInit(&c->flow);
    JLSStitcherInit(&c->stitcher);
    JLSCaptureInit(&c->capture);
    c->insetsTop = 0;
    c->insetsBottom = 0;
    c->insetsSet = 0;
    c->lastTickTime = -1;
    snprintf(c->statusText, sizeof c->statusText, "%s", JLSFlowStatusText(&c->flow));
}

void JLSStitchCoreSetInsets(JLSStitchCore *c, int topPx, int bottomPx) {
    if (!c) return;
    c->insetsTop = topPx < 0 ? 0 : topPx;
    c->insetsBottom = bottomPx < 0 ? 0 : bottomPx;
    c->insetsSet = 1;
    JLSStitcherSetInsets(&c->stitcher, c->insetsTop, c->insetsBottom);
}

void JLSStitchCoreBegin(JLSStitchCore *c, double now) {
    if (!c) return;
    /* 不复用上一轮画布：每次长截图都是全新页面 */
    JLSStitcherFree(&c->stitcher);
    JLSStitcherInit(&c->stitcher);
    if (c->insetsSet) {
        JLSStitcherSetInsets(&c->stitcher, c->insetsTop, c->insetsBottom);
    }
    JLSQueueClear();
    JLSQueueResetStats();

    c->haveAnyFrame = 0;
    c->finished = 0;
    c->ok = 0;
    c->progressRows = 0;
    c->outPath[0] = 0;
    c->outW = c->outH = 0;
    c->lastTickTime = -1;
    c->lastDiff = 0;
    c->lastRGBAValid = 0;

    JLSFlowStart(&c->flow, now);
    snprintf(c->statusText, sizeof c->statusText, "%s", JLSFlowStatusText(&c->flow));
}

void JLSStitchCoreCancel(JLSStitchCore *c) {
    if (!c) return;
    JLSFlowCancel(&c->flow);
    JLSHostCaptureStop();
    JLSQueueClear();
    JLSStitcherFree(&c->stitcher);
    c->finished = 1;
    c->ok = 0;
    snprintf(c->statusText, sizeof c->statusText, "已取消");
}

/* 取回最新帧、算 diff、喂状态机 */
static void feed_one_frame(JLSStitchCore *c, double now) {
    JLSRGBA f = {0};
    if (!JLSQueuePop(&f)) return;

    /* 灰度化用于"跟上一帧比"（静止判定）和位移估计 */
    if (!c->haveAnyFrame) {
        if (JLSStitcherBegin(&c->stitcher, &f) == 0) {
            c->haveAnyFrame = 1;
            c->outW = c->stitcher.w;
            c->outH = c->stitcher.rows;
            c->progressRows = c->stitcher.rows;
        }
        /* 首帧建立画布时 JLSStitcherBegin 已把 prev 填好，不用重复 */
        JLSQueueFreeFrame(&f);
        return;
    }

    /* 静止判定：与"上一帧"算平均绝对差。
     * 注意要跟**上一帧**比而不是跟画布比：跟画布比会把"已经拼进去的内容"
     * 当作参照，用户继续滑动时画面差异总是很大，反而不敏感。 */
    JLSGray cur = {0};
    double diff = 1e9;
    if (JLSGrayRefillBand(&cur, &f, c->stitcher.bandTop, c->stitcher.bandBottom) == 0) {
        if (c->stitcher.prev.g) {
            diff = JLSMeanAbsDiff(&c->stitcher.prev, &cur);
        }
    }
    c->lastDiff = diff;

    JLSRGBA frameCopy = f;

    /* 交给状态机 */
    unsigned ev = JLSFlowTick(&c->flow, now, diff, 1);

    /* 状态机说"该停"之前，只要画面在动就把内容拼进去。
     * 为什么放在 tick 之后：如果这一帧导致停止，说明画面已经静止，
     * 这帧不该再拼（会和上一帧完全重复）。 */
    if ((ev & JLS_EV_STOP_RECORD) == 0) {
        JLSTrackResult r = JLSStitcherPush(&c->stitcher, &frameCopy);
        if (r.appended > 0) {
            c->progressRows = c->stitcher.rows;
        }
    }

    JLSGrayFree(&cur);
    JLSQueueFreeFrame(&f);

    if (ev & JLS_EV_START_RECORD) {
        /* 倒计时到点 → 起采集（采集在宿主独立队列里，别在这里同步起 ReplayKit） */
        JLSHostCaptureStart();
        JLSFlowRecordingDidStart(&c->flow, now);
    }
    if (ev & JLS_EV_STOP_RECORD) {
        JLSHostCaptureStop();
        /* 停止后立即结算（帧数取自采集器统计） */
        unsigned ev2 = JLSFlowRecordingDidStop(&c->flow, now, c->stitcher.framesIn);
        if (ev2 & JLS_EV_FINALIZE) {
            c->outW = c->stitcher.w;
            c->outH = c->stitcher.rows;
            int added = c->stitcher.rows - c->stitcher.bandBottom;
            int valid = (added >= JLS_MIN_RESULT_ROWS) && (c->stitcher.framesIn >= 2);
            JLSFlowFinish(&c->flow, valid);
            c->ok = valid;
            c->finished = 1;
            if (valid) {
                snprintf(c->statusText, sizeof c->statusText, "长截图完成 %dx%d",
                         c->outW, c->outH);
            } else {
                snprintf(c->statusText, sizeof c->statusText,
                         "未产生有效长截图（只多了 %d 行，没滑够）", added);
            }
        } else if (ev2 & JLS_EV_ABORT) {
            c->ok = 0;
            c->finished = 1;
            snprintf(c->statusText, sizeof c->statusText, "长截图失败：内容太少");
        }
    }
}

int JLSStitchCoreTick(JLSStitchCore *c, double now) {
    if (!c || c->finished) return c ? c->finished : 1;

    if (c->flow.state == JLSStateCountdown) {
        unsigned ev = JLSFlowTick(&c->flow, now, 0, 0);
        if (ev & JLS_EV_START_RECORD) {
            JLSQueueClear();
            JLSHostCaptureStart();
            /* 采集由宿主在独立队列里起：ReplayKit 的 startCapture 会阻塞调用线程，
             * 在这个 tick 队列里同步调会把整条算法流水线堵死（现象=滑完不停、无心跳） */
            JLSFlowRecordingDidStart(&c->flow, now);
        }
        return 0;
    }

    if (c->flow.state == JLSStateRecording || c->flow.state == JLSStateStopping) {
        feed_one_frame(c, now);
        /* 停止后可能还有一帧在处理，这里再兜一次超时（防止采集回调停了但状态没走完） */
        if (c->flow.state == JLSStateRecording &&
            now - c->flow.recordStartT > JLS_MAX_RECORD_SECONDS) {
            JLSHostCaptureStop();
            unsigned ev2 = JLSFlowRecordingDidStop(&c->flow, now, c->stitcher.framesIn);
            if (ev2 & JLS_EV_FINALIZE) {
                int added = c->stitcher.rows - c->stitcher.bandBottom;
                int valid = (added >= JLS_MIN_RESULT_ROWS) && (c->stitcher.framesIn >= 2);
                JLSFlowFinish(&c->flow, valid);
                c->ok = valid; c->finished = 1;
                c->outW = c->stitcher.w; c->outH = c->stitcher.rows;
                snprintf(c->statusText, sizeof c->statusText, valid ? "长截图完成" : "未产生有效长截图");
            } else {
                c->finished = 1; c->ok = 0;
                snprintf(c->statusText, sizeof c->statusText, "长截图失败");
            }
        }
    }
    return c->finished;
}

int JLSStitchCoreEncodePNG(JLSStitchCore *c, uint8_t **out, size_t *outLen) {
    if (!c || !c->ok || !c->stitcher.canvas || !out || !outLen) return -1;
    return JLSPngEncodeRGBA(c->stitcher.canvas, c->stitcher.w, c->stitcher.rows,
                            c->stitcher.w * 4, out, outLen);
}

const char *JLSStitchCoreStatus(JLSStitchCore *c, double now) {
    (void)now;
    if (!c) return "";
    if (c->finished) return c->statusText;
    const char *s = JLSFlowStatusText(&c->flow);
    /* 横幅不再显示"已拼 N 行"：这行数字每帧都在变，横幅自身就成了画面上
     * 一直在动的区域，静止判定会被它顶成"还在动"（滑完也不停）。
     * 行数改到日志里看。 */
    snprintf(c->statusText, sizeof c->statusText, "%s", s);
    return c->statusText;
}

int JLSStitchCoreCountdown(JLSStitchCore *c, double now) {
    if (!c) return 0;
    return JLSFlowCountdownInt(&c->flow, now);
}

void JLSStitchCoreFree(JLSStitchCore *c) {
    if (!c) return;
    JLSStitcherFree(&c->stitcher);
    JLSQueueClear();
    JLSHostCaptureStop();
}

/* 统一结算：录屏停止 → 判有效性 → 冻结画布（不释放，后面还要编码 PNG） */
static void jls_finalize(JLSStitchCore *c) {
    if (!c) return;
    JLSCaptureStop(&c->capture);
    unsigned ev2 = JLSFlowRecordingDidStop(&c->flow, JLSMonotonic(), c->stitcher.framesIn);
    if (ev2 & JLS_EV_FINALIZE) {
        int added = c->stitcher.rows - c->stitcher.bandBottom;
        int valid = (added >= JLS_MIN_RESULT_ROWS) && (c->stitcher.framesIn >= 2);
        JLSFlowFinish(&c->flow, valid);
        c->outW = c->stitcher.w;
        c->outH = c->stitcher.rows;
        c->ok = valid;
        c->finished = 1;
        if (valid) {
            snprintf(c->statusText, sizeof c->statusText, "长截图完成 %dx%d", c->outW, c->outH);
        } else {
            snprintf(c->statusText, sizeof c->statusText,
                     "未产生有效长截图（只多了 %d 行，没滑够）", added);
        }
    } else if (ev2 & JLS_EV_ABORT) {
        c->ok = 0;
        c->finished = 1;
        snprintf(c->statusText, sizeof c->statusText, "长截图失败：内容太少");
    }
}

int JLSStitchCoreStopNow(JLSStitchCore *c, double now) {
    if (!c || c->finished) return 1;
    (void)now;
    jls_finalize(c);
    return c->finished;
}

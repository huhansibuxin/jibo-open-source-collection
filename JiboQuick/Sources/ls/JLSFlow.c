/* JLSFlow.c — 倒计时/静止检测状态机 */
#include <string.h>
#include <math.h>
#include <stdio.h>
#include "JLSFlow.h"

void JLSFlowInit(JLSFlow *f) {
    if (!f) return;
    memset(f, 0, sizeof *f);
    f->state = JLSStateIdle;
    f->countdownTotal = JLS_COUNTDOWN_SECONDS;
    f->stillSeconds   = JLS_STILL_SECONDS;
    f->graceSeconds   = JLS_STILL_GRACE_SECONDS;
    f->maxSeconds     = JLS_MAX_RECORD_SECONDS;
    f->minSeconds     = JLS_MIN_RECORD_SECONDS;
}

void JLSFlowStart(JLSFlow *f, double now) {
    if (!f) return;
    f->state = JLSStateCountdown;
    f->t0 = now;
    f->stateT = now;
    f->stillAccum = 0;
    f->motionAccum = 0;
    f->seenMotion = 0;
    f->haveFirstFrame = 0;
    f->scrolledRows = 0;
    f->trapReason = 0;
    f->recordStartT = 0;
    f->startRequested = 0;
    f->lastSeenMotionT = now;
}

void JLSFlowCancel(JLSFlow *f) {
    if (!f) return;
    f->state = JLSStateIdle;
    f->stillAccum = 0;
}

void JLSFlowRecordingDidStart(JLSFlow *f, double now) {
    if (!f) return;
    f->recordStartT = now;
    f->stateT = now;
    f->state = JLSStateRecording;
    f->stillAccum = 0;
    f->lastSeenMotionT = now;
}

unsigned JLSFlowTick(JLSFlow *f, double now, double diff, int hasFrame) {
    if (!f) return 0;
    unsigned ev = 0;

    /* 真实 dt：驱动是 80ms 一拍，写死 0.05 会让"静止 2 秒"实际拖到 3 秒以上 */
    double dt = (f->lastTickT > 0) ? (now - f->lastTickT) : JLS_TICK;
    if (dt <= 0 || dt > 0.5) dt = JLS_TICK;
    f->lastTickT = now;

    switch (f->state) {

    case JLSStateCountdown: {
        ev |= JLS_EV_UI_TICK;
        if (now - f->t0 >= f->countdownTotal && !f->startRequested) {
            f->startRequested = 1;
            ev |= JLS_EV_START_RECORD;
            /* 不在这里切 Recording：要等 ReplayKit 回调确认，否则会重复起会话 */
            f->stateT = now;
        }
        break;
    }

    case JLSStateRecording: {
        double elapsed = now - f->recordStartT;

        if (elapsed >= f->maxSeconds) {
            f->trapReason = 1;
            f->state = JLSStateStopping;
            ev |= JLS_EV_STOP_RECORD | JLS_EV_UI_TICK;
            break;
        }

        if (hasFrame) {
            if (diff >= JLS_STILL_THRESHOLD) {
                /* 画面在动：重置静止计时 */
                f->stillAccum = 0;
                f->lastSeenMotionT = now;
                f->motionAccum += dt;
                if (!f->seenMotion && f->motionAccum >= 0.1) {
                    f->seenMotion = 1;
                    ev |= JLS_EV_UI_TICK;
                }
            } else {
                /* 画面静止：过了 grace 才累计，避免开录瞬间误判 */
                if (elapsed >= f->graceSeconds) {
                    f->stillAccum += dt;
                }
            }
            f->haveFirstFrame = 1;
        }

        /* 触发条件：动过 + 静止累计够长 + 录屏时长超过下限 */
        if (f->seenMotion && f->stillAccum >= f->stillSeconds && elapsed >= f->minSeconds) {
            f->trapReason = 0;
            f->state = JLSStateStopping;
            ev |= JLS_EV_STOP_RECORD | JLS_EV_UI_TICK;
            break;
        }

        /* 用户一直没滑（页面上只是闪烁），到上限也停 */
        if (elapsed >= f->minSeconds && !f->seenMotion && f->stillAccum >= f->stillSeconds * 1.5) {
            f->trapReason = 2;
            f->state = JLSStateStopping;
            ev |= JLS_EV_STOP_RECORD | JLS_EV_UI_TICK;
            break;
        }
        break;
    }

    case JLSStateStopping:
        /* 等 stop 回调，忽略后续 tick */
        break;

    default:
        break;
    }
    return ev;
}

unsigned JLSFlowRecordingDidStop(JLSFlow *f, double now, int frameCount) {
    (void)now;
    if (!f) return 0;
    if (f->state != JLSStateStopping && f->state != JLSStateRecording) return 0;

    if (frameCount < 2) {
        f->trapReason = f->trapReason ? f->trapReason : 2;
        f->state = JLSStateFailed;
        return JLS_EV_ABORT;
    }
    double dur = now - f->recordStartT;
    if (dur < f->minSeconds) {
        f->trapReason = f->trapReason ? f->trapReason : 2;
        f->state = JLSStateFailed;
        return JLS_EV_ABORT;
    }
    f->state = JLSStateStopping;
    return JLS_EV_FINALIZE;
}

void JLSFlowFinish(JLSFlow *f, int ok) {
    if (!f) return;
    f->state = ok ? JLSStateDone : JLSStateFailed;
    if (!ok && f->trapReason == 0) f->trapReason = 2;
}

const char *JLSFlowStatusText(const JLSFlow *f) {
    if (!f) return "";
    switch (f->state) {
    case JLSStateIdle:      return "长截图：待开始";
    case JLSStateCountdown: return "准备录屏…";
    case JLSStateRecording: return f->seenMotion ? "正在录屏，滑动页面" : "正在录屏，请滑动页面";
    case JLSStateStopping:  return "正在拼接…";
    case JLSStateDone:      return "长截图完成";
    case JLSStateFailed:    return "未产生有效长截图";
    }
    return "";
}

int JLSFlowCountdownInt(const JLSFlow *f, double now) {
    if (!f || f->state != JLSStateCountdown) return 0;
    double left = f->countdownTotal - (now - f->t0);
    /* 减去 1e-4 吸收 0.05*20 这类浮点累积误差，否则"剩 1.0 秒"会被 ceil 成 2 */
    left -= 1e-4;
    if (left <= 0) return 0;
    int v = (int)ceil(left);
    return v < 1 ? 1 : v;
}

int JLSFlowWantsStop(const JLSFlow *f) {
    return f && f->state == JLSStateStopping;
}
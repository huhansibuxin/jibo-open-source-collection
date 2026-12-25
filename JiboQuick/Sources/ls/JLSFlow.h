/* JLSFlow.h — 状态机：倒计时 → 录屏 → 检测静止 2 秒 → 停止 → 拼接
 *
 * 为什么单独抽出来：这一段是纯时间逻辑，和 ReplayKit / UIKit 无关，
 * 可以在 Linux 上跑合成时间轴做穷举测试（Tests/test_flow.c），
 * 不必等真机才知道"会不会永不停"或"会不会刚开就停"。
 */
#ifndef JLS_FLOW_H
#define JLS_FLOW_H
#include "JLSConfig.h"

typedef enum {
    JLSStateIdle = 0,
    JLSStateCountdown,
    JLSStateRecording,
    JLSStateStopping,
    JLSStateDone,
    JLSStateFailed
} JLSState;

/* 事件位：调用者每拍按位处理 */
#define JLS_EV_UI_TICK         (1u << 0)   /* 需要刷新倒计时/状态文字 */
#define JLS_EV_START_RECORD    (1u << 1)   /* 倒计时结束，立刻开会话 */
#define JLS_EV_STOP_RECORD     (1u << 2)   /* 静止够久/超时，停止录屏 */
#define JLS_EV_FINALIZE        (1u << 3)   /* 录屏已给出结果，去拼接 */
#define JLS_EV_ABORT           (1u << 4)   /* 出错，清场 */

typedef struct {
    JLSState state;

    double   t0;              /* 本轮起点时间（秒） */
    double   stateT;          /* 进入当前状态的时刻 */
    double   lastSeenMotionT; /* 最后一次检测到画面变化 */
    double   recordStartT;    /* 真正开始录屏的时刻 */

    double   stillAccum;      /* 连续静止累计（秒） */
    double   motionAccum;
    double   lastTickT;       /* 上一拍时刻，用来算真实 dt */     /* 累计"动"的时长，用于"是否发生过滚动" */

    int      seenMotion;      /* 已经动过（可以开始计静止） */
    int      haveFirstFrame;  /* 收到第一帧内容 */

    double   countdownTotal;  /* 倒计时总长（默认 2s） */
    double   stillSeconds;    /* 静止多少秒停（默认 2s） */
    double   graceSeconds;
    double   maxSeconds;
    double   minSeconds;      /* 太短作废 */

    int      scrolledRows;    /* 已经滚了多少源像素（可显示进度） */
    int      startRequested;   /* 已发过 START，等 ReplayKit 确认前不重复发 */
    int      trapReason;      /* 结束原因：0 正常，1 超时，2 太短，3 触顶 */
} JLSFlow;

void JLSFlowInit(JLSFlow *f);

/* 打开一轮（点面板上的"开始"） */
void JLSFlowStart(JLSFlow *f, double now);

/* 取消（用户点 X） */
void JLSFlowCancel(JLSFlow *f);

/* 录屏真正开起来的确认（ReplayKit 的 completionHandler 回调） */
void JLSFlowRecordingDidStart(JLSFlow *f, double now);

/* 每拍调用：now = 单调时钟秒，diff = 本帧与上一帧的平均像素差（0~255）。
 * 返回事件位。调用者据此决定是否启动/停止 ReplayKit。 */
unsigned JLSFlowTick(JLSFlow *f, double now, double diff, int hasFrame);

/* 录屏 stop 回调进来时调用，返回 EVENT_FINALIZE（或 EVENT_ABORT） */
unsigned JLSFlowRecordingDidStop(JLSFlow *f, double now, int frameCount);

/* 拼图完成/失败 */
void JLSFlowFinish(JLSFlow *f, int ok);

/* UI 文字（纯逻辑，便于测试断言） */
const char *JLSFlowStatusText(const JLSFlow *f);
int JLSFlowCountdownInt(const JLSFlow *f, double now);

/* ReplayKit 未必支持；此时仍可用定时截图兜底。判定同一条时间线。 */
int JLSFlowWantsStop(const JLSFlow *f);

#endif
/* test_flow.c — 状态机时间线测试
 *
 * 这套测试的价值：倒计时/静止判定是纯时间逻辑，跑在 Linux 上就能把
 * "会不会永不停"、"会不会刚开就停"、"超时会不会卡死"全穷举一遍。
 */
#include <stdio.h>
#include <string.h>
#include <math.h>
#include "JLSConfig.h"
#include "JLSFlow.h"

static int g_fail = 0, g_pass = 0;
#define CHECK(c, fmt, ...) do { if (c) g_pass++; else { g_fail++; printf("  FAIL: " fmt "\n", ##__VA_ARGS__); } } while (0)

/* 模拟：每 50ms 一拍，diff 序列由 motion[n] 决定 */
static unsigned sim(JLSFlow *f, double *t, double dur, double diff) {
    unsigned all = 0;
    int steps = (int)(dur / JLS_TICK);
    for (int i = 0; i < steps; i++) {
        *t += JLS_TICK;
        unsigned ev = JLSFlowTick(f, *t, diff, 1);
        all |= ev;
    }
    return all;
}

static void test_countdown(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 100.0;
    JLSFlowStart(&f, t);
    CHECK(f.state == JLSStateCountdown, "state after start = %d", f.state);
    CHECK(JLSFlowCountdownInt(&f, t) == 2, "countdown shows 2");

    unsigned ev = sim(&f, &t, 1.0, 0.0);
    CHECK((ev & JLS_EV_START_RECORD) == 0, "no start at 1.0s");
    CHECK(JLSFlowCountdownInt(&f, t) == 1, "countdown shows 1 at ~1s (got %d)", JLSFlowCountdownInt(&f, t));

    ev = sim(&f, &t, 1.1, 0.0);
    CHECK((ev & JLS_EV_START_RECORD) != 0, "start record fired by 2.1s");
    CHECK(JLSFlowCountdownInt(&f, t) == 0, "countdown 0");

    /* 同一轮里不该重复发 START */
    ev = sim(&f, &t, 0.5, 0.0);
    CHECK((ev & JLS_EV_START_RECORD) == 0, "no duplicate start");
    CHECK(!JLSFlowWantsStop(&f), "not stopping yet before recording actually starts");
}

/* 用户滑 3 秒，然后停 2 秒 → 必须在停够后立刻停录 */
static void test_motion_then_still(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 0.0;
    JLSFlowStart(&f, t);
    sim(&f, &t, JLS_COUNTDOWN_SECONDS + 0.05, 0.0);   /* 倒计时 */
    JLSFlowRecordingDidStart(&f, t);

    unsigned ev = sim(&f, &t, 3.0, 18.0);              /* 滑动中 */
    CHECK((ev & JLS_EV_STOP_RECORD) == 0, "no stop while moving");
    CHECK(f.seenMotion == 1, "seenMotion set");

    ev = sim(&f, &t, 1.9, 0.5);                        /* 静止 1.9s */
    CHECK((ev & JLS_EV_STOP_RECORD) == 0, "no stop at 1.9s still");
    ev = sim(&f, &t, 0.2, 0.5);                        /* 累计 2.1s */
    CHECK((ev & JLS_EV_STOP_RECORD) != 0, "stop fired after 2s still");
    CHECK(f.state == JLSStateStopping, "state stopping");
    CHECK(JLSFlowWantsStop(&f), "wants stop");

    /* 再动也不该复活 */
    ev = sim(&f, &t, 1.0, 30.0);
    CHECK((ev & JLS_EV_STOP_RECORD) == 0, "no second stop");
}

/* 中途又动 → 静止计时必须清零 */
static void test_motion_resets(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 0.0;
    JLSFlowStart(&f, t);
    sim(&f, &t, JLS_COUNTDOWN_SECONDS + 0.05, 0.0);
    JLSFlowRecordingDidStart(&f, t);

    sim(&f, &t, 1.0, 20.0);
    unsigned ev = sim(&f, &t, 1.5, 0.3);               /* 静止 1.5s */
    CHECK((ev & JLS_EV_STOP_RECORD) == 0, "no stop at 1.5s");
    sim(&f, &t, 0.2, 22.0);                            /* 又动了一下 */
    CHECK(f.stillAccum < 0.25, "still reset after motion (%f)", f.stillAccum);
    ev = sim(&f, &t, 1.5, 0.3);                        /* 再静止 1.5s */
    CHECK((ev & JLS_EV_STOP_RECORD) == 0, "no stop at 1.5s second time");
    ev = sim(&f, &t, 0.7, 0.3);
    CHECK((ev & JLS_EV_STOP_RECORD) != 0, "stop after 2s second time");
}

/* 完全没滑动（页面闪烁）→ 到静止阈值后也要收工，不能永远录 */
static void test_never_scrolled(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 0.0;
    JLSFlowStart(&f, t);
    sim(&f, &t, JLS_COUNTDOWN_SECONDS + 0.05, 0.0);
    JLSFlowRecordingDidStart(&f, t);

    unsigned ev = 0;
    ev = sim(&f, &t, JLS_MAX_RECORD_SECONDS * 0.5, 0.1);   /* 60s 静止 */
    printf("  [never scrolled] after 60s state=%d stop=%d trap=%d\n",
           f.state, (ev & JLS_EV_STOP_RECORD) ? 1 : 0, f.trapReason);
    CHECK((ev & JLS_EV_STOP_RECORD) != 0 || f.state == JLSStateStopping,
          "stops even without scrolling");
}

/* 硬超时：画面一直在动也不能超过 120s */
static void test_max_duration(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 0.0;
    JLSFlowStart(&f, t);
    sim(&f, &t, JLS_COUNTDOWN_SECONDS + 0.05, 0.0);
    JLSFlowRecordingDidStart(&f, t);

    unsigned ev = sim(&f, &t, JLS_MAX_RECORD_SECONDS + 1.0, 25.0);
    CHECK((ev & JLS_EV_STOP_RECORD) != 0, "hard timeout fires");
    CHECK(f.trapReason == 1, "trapReason=1 timeout (got %d)", f.trapReason);
    printf("  [max duration] stopped at %.1fs trap=%d\n", t, f.trapReason);
}

/* 太短：会话刚起就停 / 帧数不足 → abort，别产出一张 0 高度的图。
 *
 * 这里只测"技术下限"（JLS_MIN_RECORD_SECONDS = 0.2s）。
 * "录了几秒但几乎没滑动"属于**内容不足**，由 JLS_MIN_RESULT_ROWS 判，
 * 在 core 层（JLSStitchCore）检查 —— 状态机看不到画布行数，不该由它判内容。 */
static void test_too_short(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 0.0;
    JLSFlowStart(&f, t);
    sim(&f, &t, JLS_COUNTDOWN_SECONDS + 0.05, 0.0);
    JLSFlowRecordingDidStart(&f, t);
    t += 0.05;                                   /* 50ms，低于 0.2s 技术下限 */
    unsigned ev = JLSFlowRecordingDidStop(&f, t, 3);
    CHECK((ev & JLS_EV_ABORT) != 0, "abort on sub-minimum duration");
    CHECK(f.state == JLSStateFailed, "state failed");

    /* 帧数不足（<2）：即便时长够也作废 */
    JLSFlow f2; JLSFlowInit(&f2);
    t = 0.0; JLSFlowStart(&f2, t);
    sim(&f2, &t, 3.0, 0.0);
    JLSFlowRecordingDidStart(&f2, t);
    t += 1.0;
    unsigned ev2 = JLSFlowRecordingDidStop(&f2, t, 1);   /* 只有 1 帧 */
    CHECK((ev2 & JLS_EV_ABORT) != 0, "abort on 1 frame");
    CHECK(f2.state == JLSStateFailed, "state failed on 1 frame");
    printf("  [too short] handled\n");
}

/* 正常结束：2 帧以上、时长够 → FINALIZE */
static void test_normal_finalize(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 0.0;
    JLSFlowStart(&f, t);
    sim(&f, &t, JLS_COUNTDOWN_SECONDS + 0.05, 0.0);
    JLSFlowRecordingDidStart(&f, t);
    sim(&f, &t, 2.5, 15.0);
    t += 0.1;
    unsigned ev = JLSFlowRecordingDidStop(&f, t, 60);
    CHECK((ev & JLS_EV_FINALIZE) != 0, "finalize fired");
    JLSFlowFinish(&f, 1);
    CHECK(f.state == JLSStateDone, "state done");
    CHECK(strcmp(JLSFlowStatusText(&f), "长截图完成") == 0, "status text");
    printf("  [normal] %s\n", JLSFlowStatusText(&f));
}

/* 取消 */
static void test_cancel(void) {
    JLSFlow f; JLSFlowInit(&f);
    JLSFlowStart(&f, 0.0);
    JLSFlowCancel(&f);
    CHECK(f.state == JLSStateIdle, "cancel → idle");
    unsigned ev = JLSFlowTick(&f, 100.0, 0, 0);
    CHECK((ev & JLS_EV_START_RECORD) == 0, "no start after cancel");
}

/* 边界：diff 恰好在阈值两侧 */
static void test_threshold_boundary(void) {
    JLSFlow f; JLSFlowInit(&f);
    double t = 0.0;
    JLSFlowStart(&f, t);
    sim(&f, &t, JLS_COUNTDOWN_SECONDS + 0.05, 0.0);
    JLSFlowRecordingDidStart(&f, t);
    sim(&f, &t, 0.8, JLS_STILL_THRESHOLD + 0.5);      /* 明确在动 */
    CHECK(f.seenMotion == 1, "motion above threshold detected");
    sim(&f, &t, 0.8, JLS_STILL_THRESHOLD - 0.5);      /* 明确静止 */
    CHECK(f.stillAccum > 0.5, "still below threshold counted (%f)", f.stillAccum);
    printf("  [threshold] still=%.2f\n", f.stillAccum);
}

int main(void) {
    printf("=== JiboLongShot flow tests ===\n");
    printf("[1] countdown\n");        test_countdown();
    printf("[2] motion then still\n"); test_motion_then_still();
    printf("[3] motion resets\n");    test_motion_resets();
    printf("[4] never scrolled\n");   test_never_scrolled();
    printf("[5] max duration\n");     test_max_duration();
    printf("[6] too short\n");        test_too_short();
    printf("[7] normal finalize\n");  test_normal_finalize();
    printf("[8] cancel\n");           test_cancel();
    printf("[9] threshold\n");        test_threshold_boundary();
    printf("\nRESULT: pass=%d fail=%d\n", g_pass, g_fail);
    return g_fail ? 1 : 0;
}
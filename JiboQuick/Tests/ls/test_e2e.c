/* test_e2e.c — 端到端：2 秒倒计时 → 采集帧 → 滑动 → 静止 2 秒 → 自动停止 → 拼接 → PNG
 *
 * 这台机器上没有 ReplayKit，所以用一个"假采集器"替换 JLSCaptureStart/Stop，
 * 按时间轴往单槽队列里推合成帧 —— 这样整条链路（状态机 + 队列 + 拼接 + 编码）
 * 都能在离线环境完整跑通，把"会不会停不下来""停太早""拼错位"一次性验证掉。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>
#include "JLSConfig.h"
#include "JLSQueue.h"
#include "JLSFrame.h"
#include "JLSPng.h"
#include "JLSStitchCore.h"
#include "scene.h"

static int g_fail = 0, g_pass = 0;
#define CHECK(c, fmt, ...) do { if (c) g_pass++; else { g_fail++; printf("  FAIL: " fmt "\n", ##__VA_ARGS__); } } while (0)

/* ---------- 假采集器：替换真实 ReplayKit 实现 ---------- */
static uint8_t *gPage = NULL;
static int gPageW = 0, gPageH = 0;
static int gVirtualOffset = 0;         /* 当前"页面滚动位置" */
static int gVirtualStep = 0;           /* 每次推帧前进多少 */
static int gSimActive = 0;
static int gSimPushedFrames = 0;

int JLSCaptureAvailable(void) { return 1; }

void JLSCaptureInit(JLSCapture *cap) {
    if (!cap) return;
    memset(cap, 0, sizeof *cap);
}

int JLSCaptureStart(JLSCapture *cap, JLSFrameCallback cb, void *ctx) {
    (void)cb; (void)ctx;
    if (!cap) return -1;
    cap->running = 1;
    cap->frameCount = 0;
    gSimActive = 1;
    return 0;
}

void JLSCaptureStop(JLSCapture *cap) {
    if (!cap) return;
    cap->running = 0;
    gSimActive = 0;
}

/* 每拍推一帧（模拟 20fps：每拍 1 帧足够，算法只看最新） */
static void sim_push(void) {
    if (!gSimActive || !gPage) return;
    gVirtualOffset += gVirtualStep;
    if (gVirtualOffset + 600 > gPageH) gVirtualOffset = gPageH - 600;

    JLSRGBA f = {0};
    SceneGrab(gPage, gPageW, gPageH, gPageW, 600, gVirtualOffset, &f);
    SceneAddNoise(&f, 2, (uint32_t)(gSimPushedFrames * 7919 + 13));
    gSimPushedFrames++;
    JLSQueuePushLatest(&f);   /* 所有权交给队列 */
}

/* 移植版把 ReplayKit 采集解耦成了宿主钩子（JLSHostCaptureStart/Stop），
 * 这里把钩子接到上面的假采集器，整条链路才跑得起来 */
static JLSCapture *gHookCap = NULL;

void JLSHostCaptureStart(void) { if (gHookCap) JLSCaptureStart(gHookCap, NULL, NULL); }
void JLSHostCaptureStop(void)  { if (gHookCap) JLSCaptureStop(gHookCap); }

static void reset_core(JLSStitchCore *c) {
    JLSStitchCoreInit(c);
    gHookCap = &c->capture;
}

/* ---------- 模拟时间轴 ---------- */
static double gNow = 1000.0;

static void advance(JLSStitchCore *c, double seconds, int withFrames) {
    int ticks = (int)(seconds / JLS_TICK);
    for (int i = 0; i < ticks; i++) {
        gNow += JLS_TICK;
        if (withFrames) sim_push();
        if (JLSStitchCoreTick(c, gNow)) return;
    }
}

/* 场景 1：完整的正常流程 */
static void test_full_flow(void) {
    gPage = SceneMakePage(390, 8000);
    gPageW = 390; gPageH = 8000;
    gVirtualOffset = 0; gVirtualStep = 8;
    gSimPushedFrames = 0;

    JLSStitchCore c;
    reset_core(&c);
    JLSStitchCoreSetInsets(&c, 60, 24);      /* 模拟裁掉状态栏 + 底部条 */
    JLSStitchCoreBegin(&c, gNow);
    CHECK(c.flow.state == JLSStateCountdown, "starts in countdown");

    /* 倒计时 2 秒：不推帧 */
    advance(&c, 2.3, 0);
    CHECK(c.capture.running == 1, "capture started after countdown");
    CHECK(c.flow.state == JLSStateRecording, "state recording");

    /* 滑动 1.25 秒 → 记录中途行数 */
    advance(&c, 1.25, 1);
    CHECK(c.finished == 0, "not finished while scrolling");
    CHECK(c.flow.seenMotion == 1, "motion detected");
    int rowsMid = c.stitcher.rows;
    /* 再滑 1.25 秒 → 画布必须继续增长 */
    advance(&c, 1.25, 1);
    CHECK(c.finished == 0, "still scrolling");
    CHECK(c.stitcher.rows > rowsMid, "canvas still growing (%d -> %d)",
          rowsMid, c.stitcher.rows);

    /* 停手：静止 2 秒后必须自动停 */
    gVirtualStep = 0;
    advance(&c, 2.4, 1);
    CHECK(c.finished == 1, "finished after 2s still");
    CHECK(c.ok == 1, "result ok");
    printf("  [e2e] rows mid=%d final=%d frames=%d pushed=%d\n",
           rowsMid, c.stitcher.rows, c.stitcher.framesIn, gSimPushedFrames);
    CHECK(c.stitcher.rows > rowsMid, "canvas grew");
    CHECK(c.outH == c.stitcher.rows, "outH matches");

    /* PNG 编码可用 */
    uint8_t *png = NULL; size_t len = 0;
    int rc = JLSStitchCoreEncodePNG(&c, &png, &len);
    CHECK(rc == 0 && png && len > 1000, "png encoded (%zu bytes)", len);
    if (png) {
        /* 校验 PNG 头 + 高宽与画布一致 */
        CHECK(png[0] == 137 && png[1] == 'P', "png signature");
        uint32_t w = ((uint32_t)png[16] << 24) | ((uint32_t)png[17] << 16) | ((uint32_t)png[18] << 8) | png[19];
        uint32_t h = ((uint32_t)png[20] << 24) | ((uint32_t)png[21] << 16) | ((uint32_t)png[22] << 8) | png[23];
        printf("  [e2e] png %ux%u, %zu bytes\n", w, h, len);
        CHECK((int)w == c.outW && (int)h == c.outH, "png dims match");
        FILE *fp = fopen("/tmp/e2e_longshot.png", "wb");
        if (fp) { fwrite(png, 1, len, fp); fclose(fp); }
        free(png);
    }
    JLSStitchCoreFree(&c);
    free(gPage); gPage = NULL;
    JLSQueueClear();
}

/* 场景 2：用户完全不滑 → 必须自己收工，且判定为失败（没有可拼内容） */
static void test_no_scroll(void) {
    gPage = SceneMakePage(390, 4000);
    gPageW = 390; gPageH = 4000;
    gVirtualOffset = 100; gVirtualStep = 0;
    gSimPushedFrames = 0;

    JLSStitchCore c;
    reset_core(&c);
    JLSStitchCoreSetInsets(&c, 60, 24);
    JLSStitchCoreBegin(&c, gNow);
    advance(&c, 2.3, 0);
    advance(&c, 6.0, 1);       /* 6 秒没动 */
    printf("  [no scroll] finished=%d ok=%d state=%d status=%s\n",
           c.finished, c.ok, c.flow.state, JLSStitchCoreStatus(&c, gNow));
    CHECK(c.finished == 1, "auto-finished without scrolling");
    CHECK(c.ok == 0 || c.stitcher.rows <= c.stitcher.bandBottom + 2, "no bogus long image");
    JLSStitchCoreFree(&c);
    free(gPage); gPage = NULL;
    JLSQueueClear();
}

/* 场景 3：滑一下立刻停（<0.6s）→ 判失败，不产出半截图 */
static void test_too_short(void) {
    gPage = SceneMakePage(390, 4000);
    gPageW = 390; gPageH = 4000;
    /* step=1：录了 2.5 秒但总共只滑了 ~25px，内容增量不够 → 必须判失败。
     * 这正是"用内容增量而不是时长判定"要覆盖的场景。 */
    gVirtualOffset = 0; gVirtualStep = 1;
    JLSStitchCore c;
    reset_core(&c);
    JLSStitchCoreSetInsets(&c, 60, 24);
    JLSStitchCoreBegin(&c, gNow);
    advance(&c, 2.3, 0);
    advance(&c, 2.5, 1);
    gVirtualStep = 0;
    advance(&c, 2.2, 1);
    printf("  [too short] finished=%d ok=%d rows=%d frames=%d\n",
           c.finished, c.ok, c.stitcher.rows, c.stitcher.framesIn);
    CHECK(c.finished == 1, "finished");
    int added = c.stitcher.rows - c.stitcher.bandBottom;
    CHECK(added < JLS_MIN_RESULT_ROWS, "increment below threshold (%d)", added);
    CHECK(c.ok == 0, "rejected: content increment too small");
    JLSStitchCoreFree(&c);
    free(gPage); gPage = NULL;
    JLSQueueClear();
}

/* 场景 4：一直滑个不停 → 硬超时收工，绝不无限录 */
static void test_endless_scroll(void) {
    gPage = SceneMakePage(390, 30000);
    gPageW = 390; gPageH = 30000;
    gVirtualOffset = 0; gVirtualStep = 10;
    JLSStitchCore c;
    reset_core(&c);
    JLSStitchCoreSetInsets(&c, 60, 24);
    JLSStitchCoreBegin(&c, gNow);
    advance(&c, 2.3, 0);
    /* 140 秒持续滑动（上限 120 秒） */
    int guard = 0;
    while (!c.finished && guard < 4000) {
        gNow += JLS_TICK; guard++;
        sim_push();
        JLSStitchCoreTick(&c, gNow);
    }
    printf("  [endless] finished=%d ok=%d elapsed=%.1fs trap=%d rows=%d\n",
           c.finished, c.ok, c.flow.recordStartT > 0 ? (gNow - c.flow.recordStartT) : -1,
           c.flow.trapReason, c.stitcher.rows);
    CHECK(c.finished == 1, "hard timeout stops it");
    CHECK(gNow - c.flow.recordStartT <= JLS_MAX_RECORD_SECONDS + 1.0, "stopped near limit");
    JLSStitchCoreFree(&c);
    free(gPage); gPage = NULL;
    JLSQueueClear();
}

/* 场景 5：帧尺寸中途变化（旋转屏幕）→ 不能崩，不能拼坏 */
static void test_rotation_guard(void) {
    gPage = SceneMakePage(390, 6000);
    gPageW = 390; gPageH = 6000;
    gVirtualOffset = 0; gVirtualStep = 10;
    JLSStitchCore c;
    reset_core(&c);
    JLSStitchCoreBegin(&c, gNow);      /* 故意不设 inset，测试默认路径 */
    advance(&c, 2.3, 0);
    advance(&c, 1.0, 1);
    int rowsBefore = c.stitcher.rows;

    /* 推一帧宽度不同的（横屏） */
    JLSRGBA wide = {0};
    SceneGrab(gPage, gPageW, gPageH, 600, 390, gVirtualOffset, &wide);
    JLSQueuePushLatest(&wide);
    gNow += JLS_TICK;
    JLSStitchCoreTick(&c, gNow);
    printf("  [rotation] rowsBefore=%d rowsAfter=%d dropped=%d\n",
           rowsBefore, c.stitcher.rows, c.stitcher.framesDropped);
    CHECK(c.stitcher.framesDropped >= 1, "rotated frame dropped");
    CHECK(c.stitcher.rows >= rowsBefore, "canvas not corrupted");
    JLSStitchCoreFree(&c);
    free(gPage); gPage = NULL;
    JLSQueueClear();
}

int main(void) {
    printf("=== JiboLongShot end-to-end tests ===\n");
    printf("[1] full flow\n");      test_full_flow();
    printf("[2] no scroll\n");      test_no_scroll();
    printf("[3] too short\n");      test_too_short();
    printf("[4] endless scroll\n"); test_endless_scroll();
    printf("[5] rotation guard\n");  test_rotation_guard();
    printf("\nRESULT: pass=%d fail=%d\n", g_pass, g_fail);
    return g_fail ? 1 : 0;
}
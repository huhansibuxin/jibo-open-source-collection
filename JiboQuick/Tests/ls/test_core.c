/* test_core.c — 拼接算法离线验证（合成页面 + 已知滚动量，逐像素比对真值） */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "JLSConfig.h"
#include "JLSFrame.h"
#include "JLSTrack.h"
#include "JLStitch.h"
#include "scene.h"

static int g_fail = 0, g_pass = 0;
#define CHECK(cond, fmt, ...) do { \
    if (cond) { g_pass++; } else { g_fail++; printf("  FAIL: " fmt "\n", ##__VA_ARGS__); } } while (0)

/* 画布与真值页面的逐像素平均差 */
static double canvas_vs_page(const uint8_t *canvas, int cw, int ch,
                             const uint8_t *page, int pw, int ph, int pageOffset) {
    double sum = 0; long cnt = 0;
    for (int y = 0; y < ch; y++) {
        int py = pageOffset + y;
        if (py >= ph) break;
        for (int x = 0; x < cw; x += 3) {
            const uint8_t *a = canvas + ((size_t)y * cw + x) * 4;
            const uint8_t *b = page + ((size_t)py * pw + x) * 4;
            sum += abs((int)a[0] - (int)b[0]) + abs((int)a[1] - (int)b[1]) + abs((int)a[2] - (int)b[2]);
            cnt += 3;
        }
    }
    return cnt ? sum / (double)cnt : 1e9;
}

/* ---- 场景 1：匀速滑动，步长 30px，共 20 帧 ---- */
static void test_scroll_uniform(void) {
    const int W = 390, H = 844;
    const int PAGE_H = 4000;
    const int STEP = 30;
    const int FRAMES = 20;

    uint8_t *page = SceneMakePage(W, PAGE_H);
    CHECK(page != NULL, "page alloc");

    JLSStitcher st; JLSStitcherInit(&st);
    JLSRGBA f;

    SceneGrab(page, W, PAGE_H, W, H, 0, &f);
    int rc = JLSStitcherBegin(&st, &f);
    CHECK(rc == 0, "begin rc=%d", rc);
    SceneFreeFrame(&f);

    int totalAppended = 0;
    int okFrames = 0, badFrames = 0;
    for (int i = 1; i < FRAMES; i++) {
        SceneGrab(page, W, PAGE_H, W, H, i * STEP, &f);
        JLSTrackResult r = JLSStitcherPush(&st, &f);
        if (r.ok && r.appended > 0) { okFrames++; totalAppended += r.appended; }
        else badFrames++;
        if (r.ok && r.appended > 0) {
            CHECK(abs(r.appended - STEP) <= 2, "frame %d appended=%d expect %d", i, r.appended, STEP);
        }
        SceneFreeFrame(&f);
    }
    printf("  [uniform] ok=%d bad=%d appended=%d expect=%d rows=%d\n",
           okFrames, badFrames, totalAppended, (FRAMES - 1) * STEP, st.rows);
    CHECK(okFrames == FRAMES - 1, "all frames accepted (got %d/%d)", okFrames, FRAMES - 1);
    CHECK(abs(st.rows - (H + (FRAMES - 1) * STEP)) <= 2 * (FRAMES - 1),
          "canvas rows=%d expect~%d", st.rows, H + (FRAMES - 1) * STEP);

    double d = canvas_vs_page(st.canvas, st.w, st.rows, page, W, PAGE_H, 0);
    printf("  [uniform] canvas vs page avg diff = %.2f\n", d);
    CHECK(d < 3.0, "canvas matches page (diff=%.2f)", d);
    JLSStitcherFree(&st);
    free(page);
}

/* ---- 场景 2：变速滑动（随机步长 12~60），验证逐帧自适应 ---- */
static void test_scroll_variable(void) {
    const int W = 390, H = 844, PAGE_H = 5000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    JLSStitcher st; JLSStitcherInit(&st);
    JLSRGBA f;

    SceneGrab(page, W, PAGE_H, W, H, 0, &f);
    JLSStitcherBegin(&st, &f);
    SceneFreeFrame(&f);

    int offset = 0;
    int expectRows = H;
    int appendedSum = 0;
    uint32_t seed = 7;
    for (int i = 0; i < 24; i++) {
        seed = seed * 1103515245u + 12345u;
        int step = 12 + (int)((seed >> 16) % 49);
        offset += step;
        if (offset + H > PAGE_H) break;
        SceneGrab(page, W, PAGE_H, W, H, offset, &f);
        JLSTrackResult r = JLSStitcherPush(&st, &f);
        if (r.ok && r.appended > 0) {
            appendedSum += r.appended;
            expectRows += step;
            CHECK(abs(r.appended - step) <= 3, "var frame %d appended=%d step=%d", i, r.appended, step);
        }
        SceneFreeFrame(&f);
    }
    double d = canvas_vs_page(st.canvas, st.w, st.rows, page, W, PAGE_H, 0);
    printf("  [variable] appended=%d rows=%d expect=%d diff=%.2f\n", appendedSum, st.rows, expectRows, d);
    CHECK(d < 4.0, "variable canvas matches page (diff=%.2f)", d);
    JLSStitcherFree(&st);
    free(page);
}

/* ---- 场景 3：静止帧不应重复追加（画面没动 → appended=0） ---- */
static void test_still_no_append(void) {
    const int W = 390, H = 844, PAGE_H = 3000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    JLSStitcher st; JLSStitcherInit(&st);
    JLSRGBA f;
    SceneGrab(page, W, PAGE_H, W, H, 100, &f);
    JLSStitcherBegin(&st, &f);
    SceneFreeFrame(&f);
    int rowsAfterFirst = st.rows;

    for (int i = 0; i < 5; i++) {
        SceneGrab(page, W, PAGE_H, W, H, 100, &f);   /* 完全同一位置 */
        JLSTrackResult r = JLSStitcherPush(&st, &f);
        CHECK(r.appended == 0, "still frame %d appended=%d", i, r.appended);
        SceneFreeFrame(&f);
    }
    CHECK(st.rows == rowsAfterFirst, "still: rows unchanged %d vs %d", st.rows, rowsAfterFirst);
    printf("  [still] rows=%d (unchanged)\n", st.rows);
    JLSStitcherFree(&st);
    free(page);
}

/* ---- 场景 4：纯色页面 → 位移不可判，必须丢帧而不是乱拼 ---- */
static void test_solid_page_rejected(void) {
    const int W = 390, H = 844;
    JLSStitcher st; JLSStitcherInit(&st);
    JLSRGBA f;
    SceneSolid(W, H, 255, 255, 255, &f);
    int rc = JLSStitcherBegin(&st, &f);
    CHECK(rc == 0, "solid begin");
    SceneFreeFrame(&f);

    for (int i = 0; i < 4; i++) {
        SceneSolid(W, H, 255, 255, 255, &f);
        JLSTrackResult r = JLSStitcherPush(&st, &f);
        CHECK(r.appended == 0, "solid appended=%d", r.appended);
        SceneFreeFrame(&f);
    }
    CHECK(st.framesDropped == 4, "solid dropped=%d", st.framesDropped);
    printf("  [solid] dropped=%d rows=%d\n", st.framesDropped, st.rows);
    JLSStitcherFree(&st);
}

/* ---- 场景 5：位移估计精度（已知 s 的构造帧） ---- */
static void test_shift_accuracy(void) {
    const int W = 390, H = 844, PAGE_H = 4000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    JLSRGBA a, b;
    JLSGray ga = {0}, gb = {0};
    int steps[] = {8, 15, 30, 47, 96, 150, 240};
    for (unsigned k = 0; k < sizeof steps / sizeof steps[0]; k++) {
        int s = steps[k];
        SceneGrab(page, W, PAGE_H, W, H, 0, &a);
        SceneGrab(page, W, PAGE_H, W, H, s, &b);
        JLSGrayFromRGBA(&a, &ga);
        JLSGrayFromRGBA(&b, &gb);
        JLSTrackResult r = JLSEstimateShift(&ga, &gb, 0);
        int expectGray = s / JLS_TRACK_ROW_STEP;
        printf("  [shift] %3dpx -> shift=%d (expect~%d) dy=%d cost=%.1f cov=%.2f ok=%d\n",
               s, r.shift, expectGray, r.dySource, r.cost, r.coverage, r.ok);
        CHECK(r.ok == 1, "shift %d ok", s);
        CHECK(abs(r.dySource - s) <= JLS_TRACK_ROW_STEP, "shift %d dy=%d", s, r.dySource);
        JLSGrayFree(&ga); JLSGrayFree(&gb);
        SceneFreeFrame(&a); SceneFreeFrame(&b);
    }
    free(page);
}

/* ---- 场景 6：画布溢出保护 ---- */
static void test_overflow_guard(void) {
    const int W = 390, H = 844, PAGE_H = 9000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    JLSStitcher st; JLSStitcherInit(&st);
    JLSRGBA f;
    SceneGrab(page, W, PAGE_H, W, H, 0, &f);
    JLSStitcherBegin(&st, &f);
    SceneFreeFrame(&f);

    int off = 0;
    for (int i = 0; i < 200; i++) {
        off += 200;
        if (off + H > PAGE_H) break;
        SceneGrab(page, W, PAGE_H, W, H, off, &f);
        JLSStitcherPush(&st, &f);
        SceneFreeFrame(&f);
    }
    printf("  [overflow] rows=%d cap=%d truncated=%d\n", st.rows, st.capRows, st.truncated);
    CHECK(st.rows <= JLS_MAX_CANVAS_ROWS, "rows within limit (%d)", st.rows);
    JLSStitcherFree(&st);
    free(page);
}

int main(void) {
    printf("=== JiboLongShot core tests ===\n");
    printf("[1] uniform scroll\n");  test_scroll_uniform();
    printf("[2] variable scroll\n"); test_scroll_variable();
    printf("[3] still frames\n");    test_still_no_append();
    printf("[4] solid page\n");     test_solid_page_rejected();
    printf("[5] shift accuracy\n"); test_shift_accuracy();
    printf("[6] overflow guard\n"); test_overflow_guard();
    printf("\nRESULT: pass=%d fail=%d\n", g_pass, g_fail);
    return g_fail ? 1 : 0;
}
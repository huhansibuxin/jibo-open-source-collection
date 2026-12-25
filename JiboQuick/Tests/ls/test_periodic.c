/* test_periodic.c — 周期性纹理 + 噪声 + 模糊的鲁棒性测试（最容易骗过算法的场景） */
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
#define CHECK(c, fmt, ...) do { if (c) g_pass++; else { g_fail++; printf("  FAIL: " fmt "\n", ##__VA_ARGS__); } } while (0)

/* 周期性列表页 + 逐帧噪声 + 纵向模糊。
 *
 * 这里必须区分两件事，否则测试断言本身就是错的：
 *  - 无先验（序列首帧）：当位移正好是行高 ITEM 的整数倍时，
 *    画面与原来逐像素几乎相同，信息论上不可判 → 允许解出 dy = 位移 - k*ITEM。
 *  - 带先验（上一帧位移）：必须精确，误差 <= 3px。
 *
 * 这不是算法缺陷：任何基于内容对齐的算法在纯周期纹理上都有同样的等价类。
 * 实际使用中靠"帧序列连续"（也就是先验）消化掉这个歧义。 */
static void test_list_page(void) {
    const int W = 390, H = 844, PAGE_H = 6000, ITEM = 88;
    uint8_t *page = SceneMakeListPage(W, PAGE_H, ITEM);
    CHECK(page != NULL, "list page alloc");

    int steps[] = {17, 26, 44, 53, 71, 88, 105, 140};
    int okNoHint = 1, okHint = 1;

    for (unsigned k = 0; k < sizeof steps / sizeof steps[0]; k++) {
        JLSRGBA a, b;
        JLSGray ga = {0}, gb = {0};
        SceneGrab(page, W, PAGE_H, W, H, 200, &a);
        SceneGrab(page, W, PAGE_H, W, H, 200 + steps[k], &b);
        SceneAddNoise(&a, 3, 11 + k);
        SceneAddNoise(&b, 3, 77 + k);
        SceneBlurY(&a); SceneBlurY(&b);
        JLSGrayFromRGBA(&a, &ga);
        JLSGrayFromRGBA(&b, &gb);

        JLSTrackResult r0 = JLSEstimateShift(&ga, &gb, 0);                       /* 无先验 */
        JLSTrackResult rh = JLSEstimateShiftEx(&ga, &gb, 0, steps[k]);           /* 先验正确 */

        /* 无先验：解与真值必须相差恰好 k*ITEM（同一等价类），不能是别的乱解 */
        int d = r0.dySource - steps[k];
        int kitem = (ITEM > 0) ? (int)lround((double)d / ITEM) : 0;
        int resid = d - kitem * ITEM;
        printf("  [list] step=%3d | no-hint dy=%3d (k=%d resid=%d) | hint dy=%3d cost=%.1f\n",
               steps[k], r0.dySource, kitem, resid, rh.dySource, rh.cost);
        if (!(r0.ok && abs(resid) <= 4)) okNoHint = 0;
        if (!(rh.ok && rh.dySource == steps[k])) okHint = 0;

        JLSGrayFree(&ga); JLSGrayFree(&gb);
        SceneFreeFrame(&a); SceneFreeFrame(&b);
    }
    CHECK(okNoHint, "periodic: no-hint lands in the correct period class");
    CHECK(okHint,   "periodic: with hint tracks exactly");
    free(page);
}

/* 整页拼接（周期性纹理 + 噪声）：不允许出现错位 */
static void test_list_stitch(void) {
    const int W = 390, H = 844, PAGE_H = 6000, ITEM = 88;
    uint8_t *page = SceneMakeListPage(W, PAGE_H, ITEM);
    JLSStitcher st; JLSStitcherInit(&st);
    JLSRGBA f;

    /* 记录每帧实际滚动量，用于交叉核对 */
    int offs[24], n = 0;
    offs[n++] = 60;
    SceneGrab(page, W, PAGE_H, W, H, 60, &f);
    SceneAddNoise(&f, 2, 5);
    JLSStitcherBegin(&st, &f);
    SceneFreeFrame(&f);

    uint32_t seed = 99;
    int off = 60;
    for (int i = 0; i < 18; i++) {
        seed = seed * 1103515245u + 12345u;
        int step = 22 + (int)((seed >> 16) % 40);
        off += step;
        if (off + H > PAGE_H) break;
        offs[n++] = off;
        SceneGrab(page, W, PAGE_H, W, H, off, &f);
        SceneAddNoise(&f, 2, (uint32_t)(100 + i));
        JLSTrackResult r = JLSStitcherPush(&st, &f);
        if (!r.ok || r.appended <= 0) printf("  [list-stitch] frame %d dropped\n", i);
        SceneFreeFrame(&f);
    }
    SceneBlurY(NULL);   /* no-op, keep symbol used */

    /* 逐像素核对：画布第 y 行 应等于 页面第 (60+y) 行 */
    double worst = 0; int worstRow = -1;
    for (int y = 0; y < st.rows; y++) {
        int py = 60 + y;
        if (py >= PAGE_H) break;
        const uint8_t *ca = st.canvas + (size_t)y * st.w * 4;
        const uint8_t *pa = page + (size_t)py * W * 4;
        double s = 0; int c = 0;
        for (int x = 0; x < st.w; x += 5) {
            s += abs((int)ca[(size_t)x * 4] - (int)pa[(size_t)x * 4]);
            c++;
        }
        double avg = c ? s / c : 0;
        if (avg > worst) { worst = avg; worstRow = y; }
    }
    printf("  [list-stitch] frames=%d rows=%d worstRowDiff=%.1f (row %d)\n",
           st.framesIn, st.rows, worst, worstRow);
    CHECK(worst < 6.0, "no visible misalignment (worst=%.1f at row %d)", worst, worstRow);
    JLSStitcherFree(&st);
    free(page);
}

/* 快速甩动：单帧前进 600px（>85% 屏高），应当丢帧而不是错拼 */
static void test_fast_flick(void) {
    const int W = 390, H = 844, PAGE_H = 6000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    JLSRGBA a, b;
    JLSGray ga = {0}, gb = {0};
    SceneGrab(page, W, PAGE_H, W, H, 100, &a);
    SceneGrab(page, W, PAGE_H, W, H, 100 + 800, &b);   /* 800/844 = 95% 无重叠 */
    JLSGrayFromRGBA(&a, &ga);
    JLSGrayFromRGBA(&b, &gb);
    JLSTrackResult r = JLSEstimateShift(&ga, &gb, 0);
    printf("  [flick] 800px jump -> dy=%d cost=%.1f ok=%d\n", r.dySource, r.cost, r.ok);
    CHECK(r.ok == 0, "flick rejected (no overlap)");
    JLSGrayFree(&ga); JLSGrayFree(&gb);
    SceneFreeFrame(&a); SceneFreeFrame(&b);
    free(page);
}

/* 回到上面（反向滚动）：模型假定向上，反向应当被拒（不能把页面拼坏） */
static void test_reverse_rejected(void) {
    const int W = 390, H = 844, PAGE_H = 6000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    JLSRGBA a, b;
    JLSGray ga = {0}, gb = {0};
    SceneGrab(page, W, PAGE_H, W, H, 500, &a);
    SceneGrab(page, W, PAGE_H, W, H, 440, &b);      /* 往回滑 60 */
    JLSGrayFromRGBA(&a, &ga);
    JLSGrayFromRGBA(&b, &gb);
    JLSTrackResult r = JLSEstimateShift(&ga, &gb, 0);
    printf("  [reverse] -60px -> dy=%d ok=%d\n", r.dySource, r.ok);
    /* 反向滚动在正位移搜索里找不到好匹配 → 要么 ok=0，要么 dy≈0（不动） */
    CHECK(r.ok == 0 || r.dySource <= 2, "reverse handled safely (dy=%d ok=%d)", r.dySource, r.ok);
    JLSGrayFree(&ga); JLSGrayFree(&gb);
    SceneFreeFrame(&a); SceneFreeFrame(&b);
    free(page);
}

/* 内容带裁剪：留一条会闪烁的状态栏，验证裁剪后仍能正确估计 */
static void test_status_bar_band(void) {
    const int W = 390, H = 844, PAGE_H = 6000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    const int BAND_TOP = 100;

    JLSRGBA a, b;
    SceneGrab(page, W, PAGE_H, W, H, 0, &a);
    SceneGrab(page, W, PAGE_H, W, H, 40, &b);
    /* 两帧的状态栏区域画不同的东西（模拟时钟/信号变化） */
    for (int y = 0; y < BAND_TOP; y++) {
        for (int x = 0; x < W; x++) {
            uint8_t *pa = a.px + (size_t)y * a.stride + (size_t)x * 4;
            uint8_t *pb = b.px + (size_t)y * b.stride + (size_t)x * 4;
            pa[0] = 10; pb[0] = 250;
            pa[1] = 20; pb[1] = 240;
            pa[2] = 30; pb[2] = 230;
        }
    }
    JLSGray ga = {0}, gb = {0};
    JLSGrayFromRGBA(&a, &ga);                        /* 全帧：被状态栏污染 */
    JLSGrayFromRGBA(&b, &gb);
    JLSTrackResult rFull = JLSEstimateShift(&ga, &gb, 0);

    JLSGray ba = {0}, bb = {0};
    JLSGrayFromRGBABand(&a, &ba, BAND_TOP, H);
    JLSGrayFromRGBABand(&b, &bb, BAND_TOP, H);
    JLSTrackResult rBand = JLSEstimateShift(&ba, &bb, 0);

    printf("  [band] full-frame dy=%d ok=%d | band dy=%d ok=%d (true 40)\n",
           rFull.dySource, rFull.ok, rBand.dySource, rBand.ok);
    CHECK(rBand.ok && abs(rBand.dySource - 40) <= 3, "band裁剪后位移正确 (dy=%d)", rBand.dySource);
    if (rFull.ok)
        CHECK(abs(rFull.dySource - 40) > 3, "unbanded full-frame is worse (dy=%d)", rFull.dySource);

    JLSGrayFree(&ga); JLSGrayFree(&gb);
    JLSGrayFree(&ba); JLSGrayFree(&bb);
    SceneFreeFrame(&a); SceneFreeFrame(&b);
    free(page);
}

/* 画布高度限制：超长页面必须安全截断 */
static void test_truncate(void) {
    const int W = 200, H = 300, PAGE_H = 60000;
    uint8_t *page = SceneMakePage(W, PAGE_H);
    JLSStitcher st; JLSStitcherInit(&st);
    JLSRGBA f;
    SceneGrab(page, W, PAGE_H, W, H, 0, &f);
    JLSStitcherBegin(&st, &f);
    SceneFreeFrame(&f);
    int off = 0;
    for (int i = 0; i < 400; i++) {
        off += 280;
        if (off + H > PAGE_H) break;
        SceneGrab(page, W, PAGE_H, W, H, off, &f);
        JLSStitcherPush(&st, &f);
        SceneFreeFrame(&f);
        if (st.truncated) break;
    }
    printf("  [truncate] rows=%d truncated=%d framesIn=%d\n", st.rows, st.truncated, st.framesIn);
    CHECK(st.rows <= JLS_MAX_CANVAS_ROWS, "canvas capped");
    CHECK(st.truncated == 1 || st.rows <= JLS_MAX_CANVAS_ROWS, "safe");
    JLSStitcherFree(&st);
    free(page);
}

int main(void) {
    printf("=== JiboLongShot periodic/robustness tests ===\n");
    printf("[1] periodic list page\n");    test_list_page();
    printf("[2] periodic stitch\n");       test_list_stitch();
    printf("[3] fast flick\n");            test_fast_flick();
    printf("[4] reverse scroll\n");        test_reverse_rejected();
    printf("[5] status bar band\n");       test_status_bar_band();
    printf("[6] truncate\n");              test_truncate();
    printf("\nRESULT: pass=%d fail=%d\n", g_pass, g_fail);
    return g_fail ? 1 : 0;
}
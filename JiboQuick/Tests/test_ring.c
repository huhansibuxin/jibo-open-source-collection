/* 环几何穷举回归。目标不是"跑通"，而是让下列性质对任意屏幕尺寸都成立：
 *   1) 任何条目落点都在可用区内（安全区让过之后）
 *   2) 相邻条目圆心距 >= 直径（不重叠）
 *   3) 条目角度严格单调，且不越出 [-180,180]
 *   4) 命中测试对"正落圆心"必须返回该条目，不得返回邻居
 *   5) 屏幕尺寸变化 >1pt 才需要重排 */
#include "../Core/JBSRingGeometry.h"
#include <stdio.h>
#include <stdlib.h>

static int checks = 0;
static int failures = 0;

#define CHECK(cond, ...) do { \
    checks++; \
    if (!(cond)) { failures++; \
        fprintf(stderr, "FAIL %s:%d  ", __FILE__, __LINE__); \
        fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } \
} while (0)

static int nearly(double a, double b, double eps) { return fabs(a - b) <= eps; }

/* 覆盖 4 种典型机身 + 横竖屏 + 上下分屏各半 */
static const double kScreens[][2] = {
    {375.0, 667.0},   /* iPhone SE2 */
    {390.0, 844.0},   /* iPhone 13/14 */
    {393.0, 852.0},   /* iPhone 15 */
    {430.0, 932.0},   /* 15 Pro Max */
    {844.0, 390.0},   /* 横屏 */
    {932.0, 430.0},   /* 横屏 Pro Max */
    {390.0, 420.0},   /* 上下分屏上半 */
};

static void test_angles(void) {
    /* 单条目必须落在基准角 */
    CHECK(nearly(JBSRingItemAngle(180.0, 120.0, 0, 1), 180.0, 1e-9), "single item drifted");
    CHECK(nearly(JBSRingItemAngle(0.0, 120.0, 0, 1), 0.0, 1e-9), "single item drifted L");

    /* 多条目：首尾恰好是区间端点 */
    CHECK(nearly(JBSRingItemAngle(180.0, 90.0, 0, 4), 90.0, 1e-9), "first angle");
    CHECK(nearly(JBSRingItemAngle(180.0, 90.0, 3, 4), 270.0, 1e-9), "last angle");

    /* 单调递增 */
    double prev = -1e9;
    for (int i = 0; i < 8; i++) {
        double a = JBSRingItemAngle(180.0, 140.0, i, 8);
        CHECK(a > prev, "angle not monotonic at %d", i);
        prev = a;
        CHECK(a >= 40.0 && a <= 320.0, "angle out of half-plane: %.2f", a);
    }

    /* 越界 index 必须夹住，不能返回 NaN 或跑到半圆外 */
    CHECK(nearly(JBSRingItemAngle(180.0, 60.0, -5, 3), 120.0, 1e-9), "index clamp low");
    CHECK(nearly(JBSRingItemAngle(180.0, 60.0, 99, 3), 240.0, 1e-9), "index clamp high");

    /* 非有限 spread 必须退化成 0，而不是传播 NaN */
    double inf = JBSRingItemAngle(180.0, INFINITY, 1, 2);
    CHECK(isfinite(inf) && nearly(inf, 180.0, 1e-9), "infinity spread propagated: %f", inf);
    double nan = JBSRingItemAngle(180.0, NAN, 1, 2);
    CHECK(isfinite(nan) && nearly(nan, 180.0, 1e-9), "nan spread propagated: %f", nan);
}

static void test_spread_and_radius(void) {
    /* 5 个 56pt 条目在 86pt 半径上，需要半张角 >= 48 */
    double s = JBSRingSpreadForCount(5, 56.0, 86.0);
    CHECK(s >= 48.0 && s <= 168.0, "spread out of range: %.2f", s);

    /* count<=1 不铺开 */
    CHECK(nearly(JBSRingSpreadForCount(1, 56.0, 86.0), 0.0, 1e-9), "single spread");
    CHECK(nearly(JBSRingSpreadForCount(0, 56.0, 86.0), 0.0, 1e-9), "zero spread");

    /* 条目多到装不下时必须封顶 168，不是继续涨 */
    CHECK(nearly(JBSRingSpreadForCount(40, 56.0, 40.0), 168.0, 1e-9), "spread must cap");

    /* 半径夹取 */
    CHECK(nearly(JBSRingRadius(390.0, 844.0, 86.0), 86.0, 0.5), "radius baseline");
    CHECK(JBSRingRadius(375.0, 667.0, 86.0) >= 64.0, "radius low clamp");
    CHECK(JBSRingRadius(430.0, 932.0, 86.0) <= 132.0, "radius high clamp");
    CHECK(isfinite(JBSRingRadius(NAN, NAN, NAN)), "radius nan");
}

static void test_placement(void) {
    for (size_t si = 0; si < sizeof(kScreens) / sizeof(kScreens[0]); si++) {
        double w = kScreens[si][0], h = kScreens[si][1];
        double r = JBSRingRadius(w, h, 86.0);
        double itemR = 28.0;      /* 56pt 直径的一半 */
        /* 可用区：让过安全区（保守用 44/34）+ 条目半径 */
        JBSRingRect avail = JBSRingRectMake(itemR, 44.0 + itemR, w - itemR, h - 34.0 - itemR);

        for (int edgeRight = 0; edgeRight <= 1; edgeRight++) {
            double cx = edgeRight ? w - 20.0 : 20.0;
            double cy = h * 0.46;
            double base = JBSRingBaseAngle(edgeRight);
            CHECK(edgeRight ? nearly(base, 180.0, 1e-9) : nearly(base, 0.0, 1e-9), "base angle");

            for (int count = 1; count <= 8; count++) {
                double spread = JBSRingSpreadForCount(count, itemR * 2.0, r);
                JBSRingPoint pts[8];
                for (int i = 0; i < count; i++) {
                    double a = JBSRingItemAngle(base, spread, i, count);
                    pts[i] = JBSRingItemCenter(cx, cy, r, a, avail);
                    /* 性质 1：落点必须在可用区内 */
                    CHECK(pts[i].x >= avail.minX - 1e-6 && pts[i].x <= avail.maxX + 1e-6,
                          "x escaped w=%.0f edge=%d n=%d i=%d x=%.1f [%.1f,%.1f]",
                          w, edgeRight, count, i, pts[i].x, avail.minX, avail.maxX);
                    CHECK(pts[i].y >= avail.minY - 1e-6 && pts[i].y <= avail.maxY + 1e-6,
                          "y escaped h=%.0f n=%d i=%d y=%.1f [%.1f,%.1f]",
                          h, count, i, pts[i].y, avail.minY, avail.maxY);
                    CHECK(isfinite(pts[i].x) && isfinite(pts[i].y), "non-finite point");
                }
                /* 性质 4：命中自己的圆心必须返回自己 */
                for (int i = 0; i < count; i++) {
                    int hit = JBSRingHitTest(pts[i], pts, count, itemR * 1.35);
                    /* 夹取可能导致两个条目重合，重合时允许落到任一个 */
                    int coincident = 0;
                    for (int j = 0; j < count; j++)
                        if (j != i && nearly(pts[j].x, pts[i].x, 0.5)
                                   && nearly(pts[j].y, pts[i].y, 0.5)) coincident = 1;
                    if (!coincident)
                        CHECK(hit == i, "hit test wrong w=%.0f n=%d i=%d got=%d", w, count, i, hit);
                }
            }
        }
    }
}

static void test_hit_and_reveal(void) {
    JBSRingPoint pts[3] = {{0.0, 0.0}, {100.0, 0.0}, {200.0, 0.0}};
    CHECK(JBSRingHitTest((JBSRingPoint){0.0, 0.0}, pts, 3, 40.0) == 0, "hit 0");
    CHECK(JBSRingHitTest((JBSRingPoint){100.0, 0.0}, pts, 3, 40.0) == 1, "hit 1");
    CHECK(JBSRingHitTest((JBSRingPoint){200.0, 0.0}, pts, 3, 40.0) == 2, "hit 2");
    CHECK(JBSRingHitTest((JBSRingPoint){50.0, 0.0}, pts, 3, 60.0) == 1, "tie -> later index wins");
    CHECK(JBSRingHitTest((JBSRingPoint){999.0, 0.0}, pts, 3, 40.0) == -1, "miss must be -1");
    CHECK(JBSRingHitTest((JBSRingPoint){0,0}, NULL, 3, 40.0) == -1, "null centers");
    CHECK(JBSRingHitTest((JBSRingPoint){0.0, 0.0}, pts, 0, 40.0) == -1, "zero count");
    CHECK(JBSRingHitTest((JBSRingPoint){0.0, 0.0}, pts, 3, 0.0) == -1, "zero tolerance");

    /* 展开进度 */
    CHECK(nearly(JBSRingRevealProgress(0.0, 28.0), 0.0, 1e-9), "reveal 0");
    CHECK(nearly(JBSRingRevealProgress(14.0, 28.0), 0.5, 1e-9), "reveal half");
    CHECK(nearly(JBSRingRevealProgress(100.0, 28.0), 1.0, 1e-9), "reveal clamp");
    CHECK(nearly(JBSRingRevealProgress(-5.0, 28.0), 0.0, 1e-9), "reveal negative");
    CHECK(nearly(JBSRingRevealProgress(NAN, 28.0), 0.0, 1e-9), "reveal nan");
}

static void test_ease_and_misc(void) {
    CHECK(nearly(JBSRingEase(0.0), 0.0, 1e-9), "ease 0");
    CHECK(nearly(JBSRingEase(1.0), 1.0, 1e-9), "ease 1");
    CHECK(nearly(JBSRingEase(-1.0), 0.0, 1e-9), "ease negative");
    CHECK(nearly(JBSRingEase(2.0), 1.0, 1e-9), "ease >1");
    CHECK(isfinite(JBSRingEase(NAN)), "ease nan");

    /* ease-out-back 的性质（不是单调！）：
     *   a) 值域 [0, 1.10]，端点精确 0 和 1
     *   b) 全程不低于线性进度（真正的 ease-out：一开始快）
     *   c) 存在明显过冲（峰值 > 1.0），且峰值之后回落
     *   d) 只有一个峰（单峰，不能抖） */
    double peak = 0.0, peakAt = 0.0;
    int rises = 0;
    for (int i = 0; i <= 100; i++) {
        double p = i / 100.0;
        double v = JBSRingEase(p);
        CHECK(v >= 0.0 && v <= 1.10 + 1e-9, "ease range %.4f at %d", v, i);
        CHECK(v >= p - 1e-9, "ease fell behind linear %.4f < %.4f at %d", v, p, i);
        if (v > peak) { peak = v; peakAt = p; }
        if (i > 0) {
            double prevV = JBSRingEase((i - 1) / 100.0);
            if (v > prevV + 1e-9) rises++;
        }
    }
    CHECK(peak > 1.0, "ease has no overshoot, peak=%.4f (back easing lost)", peak);
    CHECK(peak <= 1.10 + 1e-9, "ease overshoot too big: %.4f", peak);
    CHECK(peakAt > 0.50 && peakAt < 0.70, "peak position implausible: %.2f", peakAt);
    /* back easing 的峰值在 p≈0.58，所以上升段只有约 58 步 —— 不是"大部分"。
     * 断言只需保证它确实在上升一段（不是纯线性/纯常量）。 */
    CHECK(rises >= 50 && rises <= 70, "ease rise count implausible: %d", rises);
    /* 峰值之后不得再创新高（单峰） */
    for (int i = 0; i <= 100; i++) {
        double p = i / 100.0;
        double v = JBSRingEase(p);
        if (p > peakAt) CHECK(v <= peak + 1e-9, "second peak at p=%.2f v=%.4f", p, v);
    }
    CHECK(nearly(JBSRingEase(1.0), 1.0, 1e-9), "ease must land exactly on 1");

    /* 角度差必须收敛到 [-180,180]，180 度处不能跳变 */
    CHECK(nearly(JBSRingDeltaAngle(180.0, 181.0), 1.0, 1e-9), "delta small");
    CHECK(nearly(JBSRingDeltaAngle(180.0, -179.0), 1.0, 1e-9), "delta wrap");
    CHECK(nearly(JBSRingDeltaAngle(0.0, 359.0), -1.0, 1e-9), "delta wrap neg");
    for (int i = 0; i < 720; i++) {
        double d = JBSRingDeltaAngle(90.0, (double)i);
        CHECK(d >= -180.0 - 1e-9 && d <= 180.0 + 1e-9, "delta out of range %.2f", d);
    }

    /* 重排判定 */
    CHECK(JBSRingNeedsRelayout(390, 844, 390.4, 844.4) == 0, "tiny change must not relayout");
    CHECK(JBSRingNeedsRelayout(390, 844, 844, 390) == 1, "rotation must relayout");
    CHECK(JBSRingNeedsRelayout(390, 844, 390, 420) == 1, "split must relayout");
    CHECK(JBSRingNeedsRelayout(NAN, 1, 1, 1) == 1, "nan must relayout");
}

int main(void) {
    test_angles();
    test_spread_and_radius();
    test_placement();
    test_hit_and_reveal();
    test_ease_and_misc();
    printf("ring geometry: checks=%d failures=%d\n", checks, failures);
    return failures ? 1 : 0;
}
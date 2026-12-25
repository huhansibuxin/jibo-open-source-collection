/* JLSTrack.c — 纵向位移估计（剖面候选 → 二维精修 → 周期歧义消解）
 *
 * 三级流水线的理由：
 *  1) 行剖面 1 维打分 O(gh)，又快又能给出多个候选（周期纹理必然多峰）
 *  2) 二维像素代价只在候选附近精修，保证横向信息参与，避免一维被行重复骗
 *  3) 候选代价都很接近时（周期歧义），用运动先验挑，而不是闭眼取最小
 */
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "JLSTrack.h"

#define MAX_CAND 8

/* s = cur 第 0 行对应 prev 的第 s 行。返回重叠区平均绝对差(0~255)。 */
static double cost2d(const JLSGray *prev, const JLSGray *cur, int s) {
    int gw = prev->gw < cur->gw ? prev->gw : cur->gw;
    int gh = prev->gh < cur->gh ? prev->gh : cur->gh;
    int rows = gh - s;
    if (rows < 8 || gw < 4) return 1e9;

    int cStep = gw / 72; if (cStep < 1) cStep = 1;
    long budget = 24000;
    int rStep = 1;
    while (rStep < 8 && (long)(rows / rStep) * (long)(gw / cStep) > budget) rStep++;

    double sum = 0.0; long cnt = 0;
    for (int i = 0; i < rows; i += rStep) {
        const uint8_t *rp = prev->g + (size_t)(s + i) * (size_t)prev->gw;
        const uint8_t *rc = cur->g  + (size_t)(i)     * (size_t)cur->gw;
        for (int x = 0; x < gw; x += cStep) {
            int d = (int)rp[x] - (int)rc[x];
            sum += d < 0 ? -d : d;
            cnt++;
        }
    }
    return cnt ? sum / (double)cnt : 1e9;
}

JLSTrackResult JLSEstimateShift(const JLSGray *prev, const JLSGray *cur, int maxShift) {
    return JLSEstimateShiftEx(prev, cur, maxShift, 0);
}

JLSTrackResult JLSEstimateShiftEx(const JLSGray *prev, const JLSGray *cur,
                                  int maxShift, int hint) {
    JLSTrackResult r;
    memset(&r, 0, sizeof r);
    if (!prev || !cur || !prev->g || !cur->g || !prev->prof || !cur->prof) return r;

    int gh = prev->gh < cur->gh ? prev->gh : cur->gh;
    if (gh < 32) return r;
    if (prev->gw != cur->gw) return r;

    int overlapMin = (int)(gh * JLS_MIN_OVERLAP_RATIO);
    if (overlapMin < 16) overlapMin = 16;
    int sMax = gh - overlapMin;
    if (maxShift > 0 && maxShift < sMax) sMax = maxShift;
    if (sMax < 1) return r;

    /* 行剖面去常量偏移（整屏亮度漂移） */
    double ma = 0, mb = 0;
    int mstep = gh > 90 ? gh / 90 : 1;
    int mn = 0;
    for (int i = 0; i < gh; i += mstep) { ma += prev->prof[i]; mb += cur->prof[i]; mn++; }
    if (!mn) return r;
    ma /= mn; mb /= mn;

    /* --- 1) 剖面打分，取 top-N 局部极小 --- */
    double best[MAX_CAND];
    int    cand[MAX_CAND];
    for (int i = 0; i < MAX_CAND; i++) { best[i] = 1e9; cand[i] = -1; }

    for (int s = 0; s <= sMax; s++) {
        int rows = gh - s;
        int step = rows > 160 ? rows / 160 : 1;
        double c = 0.0;
        int n = 0;
        for (int i = 0; i < rows; i += step) {
            c += fabs((prev->prof[s + i] - ma) - (cur->prof[i] - mb));
            n++;
        }
        if (!n) continue;
        c /= (double)n;

        for (int k = 0; k < MAX_CAND; k++) {
            if (c < best[k]) {
                for (int j = MAX_CAND - 1; j > k; j--) { best[j] = best[j-1]; cand[j] = cand[j-1]; }
                best[k] = c; cand[k] = s;
                break;
            }
        }
    }

    /* 候选去重 */
    int uniq[MAX_CAND]; int nu = 0;
    for (int i = 0; i < MAX_CAND; i++) {
        if (cand[i] < 0) continue;
        int dup = 0;
        for (int j = 0; j < nu; j++) if (abs(cand[i] - uniq[j]) <= 2) { dup = 1; break; }
        if (!dup) uniq[nu++] = cand[i];
    }

    /* --- 2) 二维精修，每个候选给出 (s, cost) --- */
    int   rS[MAX_CAND];
    double rC[MAX_CAND];
    int   nr = 0;
    double gBestC = 1e9;
    int    gBestS = -1;

    for (int i = 0; i < nu && nr < MAX_CAND; i++) {
        int c0 = uniq[i];
        int lo = c0 - JLS_FINE_RADIUS, hi = c0 + JLS_FINE_RADIUS;
        if (lo < 0) lo = 0;
        if (hi > sMax) hi = sMax;
        double lc = 1e9; int ls = -1;
        for (int s = lo; s <= hi; s++) {
            double c = cost2d(prev, cur, s);
            if (c < lc) { lc = c; ls = s; }
        }
        if (ls < 0) continue;
        int dup = 0;
        for (int j = 0; j < nr; j++) if (abs(ls - rS[j]) <= 2) { dup = 1; if (lc < rC[j]) { rS[j] = ls; rC[j] = lc; } break; }
        if (dup) continue;
        rS[nr] = ls; rC[nr] = lc; nr++;
        if (lc < gBestC) { gBestC = lc; gBestS = ls; }
    }

    if (nr == 0) {
        /* 剖面候选全废 → 稀疏全局扫描兜底 */
        int step = gh / 64; if (step < 1) step = 1;
        for (int s = 0; s <= sMax; s += step) {
            double c = cost2d(prev, cur, s);
            if (c < gBestC) { gBestC = c; gBestS = s; }
        }
        if (gBestS < 0) return r;
        rS[0] = gBestS; rC[0] = gBestC; nr = 1;
    }

    /* --- 3) 周期歧义消解 ---
     * 场景：列表页行高 88，用户正好滚过 88 → 画面几乎复原，
     * cost(s=0) 与 cost(s=88) 只差 10%（噪声量级），无法单帧判定。
     *
     * 裁决规则（按优先级）：
     *  a) 只把"代价相对最优在 REL 以内"的解算作候选 —— 绝对容差会把
     *     明显更差的解也拉进来（实测 1.45 vs 1.59 差 10% 就该排除）。
     *  b) 有上一帧位移 hint → 取最接近 hint 的解（惯性），
     *     误差最多偏一个周期，不会累积。
     *  c) 无 hint（序列首帧）→ 取最小位移（= 不动），
     *     宁可少拼一项，也不重复拼同样的内容造成错位。 */
    double tol = gBestC * JLS_AMBIGUITY_REL;
    if (tol < JLS_AMBIGUITY_ABS) tol = JLS_AMBIGUITY_ABS;

    int chosen = gBestS;
    int na = 0;
    int ambigIdx[MAX_CAND];
    for (int i = 0; i < nr; i++) {
        if (i != 0 && rS[i] == gBestS) continue;
        if (rC[i] <= gBestC + tol) ambigIdx[na++] = i;
    }
    if (na > 0) {
        if (hint > 0) {
            double bestD = fabs((double)chosen - (double)hint);
            for (int i = 0; i < na; i++) {
                double d = fabs((double)rS[ambigIdx[i]] - (double)hint);
                if (d < bestD) { bestD = d; chosen = rS[ambigIdx[i]]; }
            }
        } else {
            for (int i = 0; i < na; i++)
                if (rS[ambigIdx[i]] < chosen) chosen = rS[ambigIdx[i]];
        }
    }

    r.shift = chosen;
    r.dySource = chosen * prev->yStep;
    r.cost = (chosen == gBestS) ? gBestC : cost2d(prev, cur, chosen);
    r.coverage = (double)(gh - chosen) / (double)gh;
    r.ambiguous = (na > 0) ? 1 : 0;

    double var = JLSGrayVariance(prev);
    if (r.cost > JLS_ACCEPT_COST) { r.ok = 0; return r; }
    if (chosen == 0 && var < 12.0) { r.ok = 0; return r; }
    /* 位移 0 且画面确实有纹理 → 视为"没动"，ok 但 appended=0 */
    r.ok = 1;
    return r;
}
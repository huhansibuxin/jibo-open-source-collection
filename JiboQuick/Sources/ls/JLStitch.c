/* JLStitch.c — 滚动拼接画布 */
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "JLStitch.h"

void JLSStitcherInit(JLSStitcher *st) {
    if (!st) return;
    memset(st, 0, sizeof *st);
    st->insetTop = -1;
    st->insetBottom = -1;
}

void JLSStitcherFree(JLSStitcher *st) {
    if (!st) return;
    free(st->canvas);
    JLSGrayFree(&st->prev);
    st->canvas = NULL;
    st->capRows = 0;
    st->rows = 0;
    st->hasPrev = 0;
}

void JLSStitcherSetInsets(JLSStitcher *st, int topPx, int bottomPx) {
    if (!st) return;
    st->insetTop = topPx < 0 ? 0 : topPx;
    st->insetBottom = bottomPx < 0 ? 0 : bottomPx;
}

/* 复用缓冲版灰度化 */
int JLSGrayRefill(JLSGray *g, const JLSRGBA *src) {
    if (!g || !src) return -1;
    return JLSGrayFromRGBA(src, g);
}
int JLSGrayRefillBand(JLSGray *g, const JLSRGBA *src, int topPx, int botPx) {
    if (!g || !src) return -1;
    return JLSGrayFromRGBABand(src, g, topPx, botPx);
}

static int ensure_cap(JLSStitcher *st, int needed) {
    if (needed <= st->capRows) return 1;
    if (needed > JLS_MAX_CANVAS_ROWS) return 0;
    int newCap = st->capRows ? st->capRows : 4096;
    while (newCap < needed) newCap *= 2;
    if (newCap > JLS_MAX_CANVAS_ROWS) newCap = JLS_MAX_CANVAS_ROWS;
    if (newCap < needed) return 0;
    size_t bytes = (size_t)newCap * (size_t)st->w * 4u;
    if (bytes / 4u / (size_t)st->w != (size_t)newCap) return 0;   /* 溢出保护 */
    uint8_t *p = (uint8_t *)realloc(st->canvas, bytes);
    if (!p) return 0;
    st->canvas = p;
    st->capRows = newCap;
    return 1;
}

/* 把 src 帧 [yFrom,yTo) 行写到画布 dstRow 起 */
static void blit_rows(JLSStitcher *st, const JLSRGBA *src, int yFrom, int yTo, int dstRow) {
    if (!st->canvas || yTo <= yFrom || dstRow < 0) return;
    int n = yTo - yFrom;
    if (dstRow + n > st->rows + n) return;                  /* 不该发生 */
    if (dstRow + n > st->capRows) n = st->capRows - dstRow;
    if (n <= 0) return;
    const uint8_t *sp = src->px + (size_t)yFrom * src->stride;
    uint8_t *dp = st->canvas + (size_t)dstRow * (size_t)st->w * 4u;
    int w = st->w < src->w ? st->w : src->w;
    for (int i = 0; i < n; i++) {
        memcpy(dp + (size_t)i * (size_t)st->w * 4u, sp + (size_t)i * src->stride, (size_t)w * 4u);
    }
}

int JLSStitcherBegin(JLSStitcher *st, const JLSRGBA *first) {
    if (!st || !first || !first->px || first->w <= 0 || first->h <= 0) return -1;
    JLSStitcherFree(st);
    st->w = first->w;

    int top = st->insetTop < 0 ? 0 : st->insetTop;
    int bot = first->h - (st->insetBottom < 0 ? 0 : st->insetBottom);
    if (top < 0) top = 0;
    if (bot > first->h) bot = first->h;
    if (bot - top < 24) { top = 0; bot = first->h; }   /* 裁得太狠就整帧 */
    st->bandTop = top;
    st->bandBottom = bot;

    int band = bot - top;
    if (!ensure_cap(st, band)) return -1;
    blit_rows(st, first, top, bot, 0);
    st->rows = band;
    st->framesIn = 1;
    st->framesDropped = 0;
    st->truncated = 0;

    if (JLSGrayRefillBand(&st->prev, first, st->bandTop, st->bandBottom) != 0) {
        free(st->canvas);
        st->canvas = NULL;
        st->rows = 0;
        st->capRows = 0;
        return -1;
    }
    st->hasPrev = 1;
    return 0;
}

JLSTrackResult JLSStitcherPush(JLSStitcher *st, const JLSRGBA *frame) {
    JLSTrackResult r;
    memset(&r, 0, sizeof r);
    if (!st || !frame || !st->canvas || !st->hasPrev) return r;
    if (frame->w != st->w) { st->framesDropped++; return r; }

    JLSGray cur = {0};
    if (JLSGrayRefillBand(&cur, frame, st->bandTop, st->bandBottom) != 0) {
        st->framesDropped++;
        return r;
    }

    int maxShift = (int)(st->prev.gh * JLS_MAX_SHIFT_RATIO);
    /* 用上一帧位移当先验：列表页/表格的行高常整除滑动距离，
     * 滚过整数项后画面几乎复原，纯最小代价会解出 0。 */
    int hint = st->lastShift;
    r = JLSEstimateShiftEx(&st->prev, &cur, maxShift, hint);
    r.dySource = r.shift * st->prev.yStep;

    if (!r.ok || r.dySource <= 0) {
        JLSGrayFree(&cur);
        st->framesDropped++;
        return r;
    }

    /* 大位移帧二次校验：位移超过帧高 25% 时重叠区已经很薄，模糊/周期纹理
     * 更容易把位移估歪；这类帧要求代价只有普通帧的一半才收，否则丢掉等下一帧。
     * 正常滑动（一帧几十行）完全不受影响。 */
    if (r.dySource > (int)(st->prev.gh * JLS_BIG_SHIFT_RATIO) &&
        r.cost > JLS_ACCEPT_COST * 0.5) {
        JLSGrayFree(&cur);
        st->framesDropped++;
        return r;
    }

    /* 接缝校验：新内容第一行（cur band 内第 gh-shift 行）应与画布末行吻合 */
    int seamY = st->bandBottom - r.dySource;
    if (seamY < st->bandTop) { JLSGrayFree(&cur); st->framesDropped++; return r; }

    int band = st->bandBottom - st->bandTop;
    if (r.dySource > band) { JLSGrayFree(&cur); st->framesDropped++; return r; }

    if (!ensure_cap(st, st->rows + r.dySource)) {
        st->truncated = 1;
        JLSGrayFree(&cur);
        st->framesDropped++;
        return r;
    }

    /* 从 cur 的 band 底部截 dySource 行，接到画布尾 */
    int takeFrom = st->bandBottom - r.dySource;
    blit_rows(st, frame, takeFrom, st->bandBottom, st->rows);
    st->rows += r.dySource;
    r.appended = r.dySource;
    st->framesIn++;
    st->lastShift = r.shift;

    /* 更新 prev：复用缓冲，避免每帧 malloc */
    JLSGray tmp = st->prev;
    st->prev = cur;
    JLSGrayFree(&tmp);
    return r;
}
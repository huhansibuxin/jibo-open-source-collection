/* JLSFrame.c — 帧处理实现 */
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "JLSFrame.h"

static inline uint8_t lum_of(const uint8_t *p) {
    return (uint8_t)((77u * p[0] + 150u * p[1] + 29u * p[2]) >> 8);
}

static int gray_build(const JLSRGBA *src, JLSGray *out, int topPx, int botPx) {
    if (!src || !out || !src->px || src->w <= 0 || src->h <= 0) return -1;
    if (topPx < 0) topPx = 0;
    if (botPx <= topPx || botPx > src->h) botPx = src->h;

    int colStep = JLS_TRACK_COL_STEP;
    int rowStep = JLS_TRACK_ROW_STEP;
    int bandH = botPx - topPx;
    if (bandH < 32) return -1;

    int gw = src->w / colStep;
    int gh = bandH / rowStep;
    if (gw < 8 || gh < 32) return -1;

    uint8_t *g = (uint8_t *)malloc((size_t)gw * gh);
    double  *prof = (double *)malloc(sizeof(double) * (size_t)gh);
    if (!g || !prof) { free(g); free(prof); return -1; }

    for (int gy = 0; gy < gh; gy++) {
        int sy = topPx + gy * rowStep;
        const uint8_t *row = src->px + (size_t)sy * src->stride;
        uint8_t *dst = g + (size_t)gy * gw;
        long acc = 0;
        for (int gx = 0; gx < gw; gx++) {
            uint8_t v = lum_of(row + (size_t)(gx * colStep) * 4);
            dst[gx] = v;
            acc += v;
        }
        prof[gy] = (double)acc / (double)gw;
    }

    out->g = g;
    out->prof = prof;
    out->gw = gw;
    out->gh = gh;
    out->topPx = topPx;
    out->botPx = botPx;
    out->yStep = rowStep;
    out->colStep = colStep;
    out->srcW = src->w;
    out->srcH = src->h;
    out->t = src->t;
    return 0;
}

int JLSGrayFromRGBA(const JLSRGBA *src, JLSGray *out) {
    if (!src) return -1;
    return gray_build(src, out, 0, src->h);
}

int JLSGrayFromRGBABand(const JLSRGBA *src, JLSGray *out, int topPx, int botPx) {
    if (!src) return -1;
    return gray_build(src, out, topPx, botPx);
}

void JLSGrayFree(JLSGray *g) {
    if (!g) return;
    free(g->g);     g->g = NULL;
    free(g->prof);  g->prof = NULL;
    g->gw = g->gh = 0;
}

double JLSMeanAbsDiff(const JLSGray *a, const JLSGray *b) {
    if (!a || !b || !a->g || !b->g) return 1e9;
    if (a->gw != b->gw || a->gh != b->gh) return 1e9;

    int cStep = a->gw / 64; if (cStep < 1) cStep = 1;
    int rStep = 2;

    double sum = 0.0; long cnt = 0;
    for (int y = 0; y < a->gh; y += rStep) {
        const uint8_t *ra = a->g + (size_t)y * a->gw;
        const uint8_t *rb = b->g + (size_t)y * b->gw;
        for (int x = 0; x < a->gw; x += cStep) {
            int d = (int)ra[x] - (int)rb[x];
            sum += d < 0 ? -d : d;
            cnt++;
        }
    }
    return cnt ? sum / (double)cnt : 1e9;
}

double JLSGrayVariance(const JLSGray *g) {
    if (!g || !g->g || g->gw < 4 || g->gh < 4) return 0.0;
    double mean = 0, var = 0; long n = 0;
    for (int y = 0; y < g->gh; y += 3) {
        const uint8_t *row = g->g + (size_t)y * g->gw;
        for (int x = 0; x < g->gw; x += 4) { mean += row[x]; n++; }
    }
    if (!n) return 0.0;
    mean /= (double)n;
    for (int y = 0; y < g->gh; y += 3) {
        const uint8_t *row = g->g + (size_t)y * g->gw;
        for (int x = 0; x < g->gw; x += 4) { double d = row[x] - mean; var += d * d; }
    }
    return var / (double)n;
}
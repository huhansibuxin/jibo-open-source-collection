// JVVertex.c — 帧几何构建（单层等距方块柱）
// 作者：季伯腾
#include "JVVertex.h"
#include <math.h>
#include <string.h>

static JVVert gStub[1];

JVBuildCfg JVBuildDefaultCfg(void) {
    JVBuildCfg c;
    c.reflDepth      = 0.62f;
    c.barMaxFrac     = 0.52f;
    c.baselineFrac   = 0.62f;
    c.gap            = 0.46f;   /* 块间明显留缝，才看得出是一颗颗方块 */
    c.blockWidthFrac = 0.74f;
    c.depthFrac      = 0.34f;   /* 等距厚度：宽度的比例 */
    c.threadPerBand  = 5;
    c.particleCount  = 30;
    c.stacks         = 11;
    return c;
}

void JVDrawInit(JVDraw *d, JVVert *bv, int bcap, JVVert *tv, int tcap, JVVert *pv, int pcap) {
    if (!d) return;
    memset(d, 0, sizeof(*d));
    d->blocks    = bv ? bv : gStub;  d->blockCap    = bv ? bcap : 0;
    d->threads   = tv ? tv : gStub;  d->threadCap   = tv ? tcap : 0;
    d->particles = pv ? pv : gStub;  d->particleCap = pv ? pcap : 0;
}

unsigned int JVRandNext(unsigned int *s) {
    if (!s) return 0;
    unsigned int x = *s;
    if (x == 0) x = 0x9E3779B9u;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    *s = x;
    return x;
}

float JVRandUnit(unsigned int *s) {
    return (float)((JVRandNext(s) >> 8) & 0xFFFFFF) / 16777215.0f;
}

float JVBuildFaceShade(int face) {
    switch (face) {
        case 1:  return 1.26f;   /* 顶面：受光 */
        case 2:  return 0.50f;   /* 右侧面：背光 */
        default: return 0.88f;   /* 正面 */
    }
}

JVRGB JVBuildBlockColor(int palette, int row, int rows, float h, float upT) {
    if (rows < 2) rows = 2;
    if (row < 0) row = 0;
    if (row > rows - 1) row = rows - 1;

    float depth = (float)row / (float)(rows - 1);
    float tint = 1.0f - depth * 0.30f;
    JVRGB c = JVModelColor(palette, depth * 0.80f, tint);

    upT = JVClampf(upT, 0.f, 1.f);
    /* 竖向亮度梯度：底部近基线更亮（像被水面照亮），顶端略暗 */
    float brighten = 1.02f - 0.26f * upT;
    c.r = JVClampf(c.r * brighten, 0.f, 1.f);
    c.g = JVClampf(c.g * brighten, 0.f, 1.f);
    c.b = JVClampf(c.b * brighten, 0.f, 1.f);

    /* 高柱更饱和 */
    float sat = 1.00f + 0.34f * h;
    float lum = c.r * 0.299f + c.g * 0.587f + c.b * 0.114f;
    c.r = JVClampf(lum + (c.r - lum) * sat, 0.f, 1.f);
    c.g = JVClampf(lum + (c.g - lum) * sat, 0.f, 1.f);
    c.b = JVClampf(lum + (c.b - lum) * sat, 0.f, 1.f);
    return c;
}

/* ---- 面片写入 ---- */
static void emitQuad(JVVert *dst, float x[4], float y[4],
                     float sx, float sy, float rad, JVRGB c, float shade, float mode) {
    static const int order[6] = { 0, 1, 2, 0, 2, 3 };
    static const float lx[4] = { -1.f, 1.f, 1.f, -1.f };
    static const float ly[4] = { -1.f, -1.f, 1.f, 1.f };
    for (int i = 0; i < 6; i++) {
        int k = order[i];
        dst[i].x = x[k];     dst[i].y = y[k];
        dst[i].lx = lx[k];   dst[i].ly = ly[k];
        dst[i].sx = sx;      dst[i].sy = sy;
        dst[i].rad = rad;
        dst[i].r = c.r;      dst[i].g = c.g;   dst[i].b = c.b;
        dst[i].shade = shade;
        dst[i].mode = mode;
    }
}

/* 一个等距方块：正面（圆角 SDF）+ 顶面 + 右侧面（纯三角形） */
static void pushCube(JVDraw *d, float cx, float cy, float w, float h, float depthFrac, JVRGB c) {
    if (!d || d->blockCount + JV_VERTS_CUBE > d->blockCap) { if (d) d->truncated = 1; return; }

    float hw = w * 0.5f, hh = h * 0.5f;
    /* 等距投影：厚度按宽度算（不按 min(w,h)，否则扁方块会几乎没有厚度） */
    float ox = w * depthFrac * 0.55f;        /* 向右 */
    float oy = -w * depthFrac * 0.46f;       /* 向上 */
    float rad = fminf(hw, hh) * 0.26f;

    float L = cx - hw, R = cx + hw, T = cy - hh, B = cy + hh;
    JVVert *p = d->blocks + d->blockCount;

    float fx[4] = { L, R, R, L };
    float fy[4] = { T, T, B, B };
    emitQuad(p, fx, fy, hw, hh, rad, c, JVBuildFaceShade(0), 0.f);
    p += 6;

    float tx[4] = { L, R, R + ox, L + ox };
    float ty[4] = { T, T, T + oy, T + oy };
    emitQuad(p, tx, ty, 0.f, 0.f, 0.f, c, JVBuildFaceShade(1), 0.f);
    p += 6;

    float gx[4] = { R, R + ox, R + ox, R };
    float gy[4] = { T, T + oy, B + oy, B };
    emitQuad(p, gx, gy, 0.f, 0.f, 0.f, c, JVBuildFaceShade(2), 0.f);

    d->blockCount += JV_VERTS_CUBE;
}

/* 细丝：竖直薄片。mode=1 让片元做竖向渐隐 */
static void pushThread(JVDraw *d, float cx, float yTop, float len, float halfW,
                       JVRGB c, float alpha) {
    if (!d || d->threadCount + 6 > d->threadCap) { if (d) d->truncated = 1; return; }
    float x[4] = { cx - halfW, cx + halfW, cx + halfW, cx - halfW };
    float y[4] = { yTop, yTop, yTop + len, yTop + len };
    JVVert *p = d->threads + d->threadCount;
    emitQuad(p, x, y, 0.f, 0.f, 0.f, c, alpha, 1.f);
    d->threadCount += 6;
}

/* 光粒：方形面片，片元里按 mode=2 做径向遮罩 */
static void pushParticle(JVDraw *d, float cx, float cy, float radius, JVRGB c, float alpha) {
    if (!d || d->particleCount + 6 > d->particleCap) { if (d) d->truncated = 1; return; }
    float r = radius * 2.4f;
    float x[4] = { cx - r, cx + r, cx + r, cx - r };
    float y[4] = { cy - r, cy - r, cy + r, cy + r };
    JVVert *p = d->particles + d->particleCount;
    emitQuad(p, x, y, 0.f, 0.f, 0.f, c, alpha, 2.f);
    d->particleCount += 6;
}

int JVBuildFrame(const JVModel *m, float viewW, float viewH,
                 const JVBuildCfg *cfgIn, JVDraw *out) {
    if (!m || !out || viewW <= 1.f || viewH <= 1.f) return -1;
    JVBuildCfg cfg = cfgIn ? *cfgIn : JVBuildDefaultCfg();

    out->blockCount = out->threadCount = out->particleCount = 0;
    out->truncated = 0;

    float baseFrac  = JVClampf(cfg.baselineFrac, 0.30f, 0.88f);
    float barMax    = JVClampf(cfg.barMaxFrac, 0.08f, baseFrac - 0.02f);
    float baselineY = viewH * baseFrac;
    float reflMax   = viewH * (1.f - baseFrac) * JVClampf(cfg.reflDepth, 0.05f, 1.f);
    float barPixH   = viewH * barMax;
    out->baselineY  = baselineY;

    float slotW  = viewW / (float)JV_BANDS;
    float gap    = JVClampf(cfg.gap, 0.f, 0.80f);
    float bwf    = JVClampf(cfg.blockWidthFrac, 0.30f, 2.20f);
    float depthF = JVClampf(cfg.depthFrac, 0.f, 1.f);
    int   maxSt  = cfg.stacks;
    if (maxSt < 2) maxSt = 2;
    if (maxSt > 16) maxSt = 16;
    unsigned int seed = 0x51ED270Bu;

    /* 方块尺寸恒定：宽度由槽宽决定，高度 = 宽 × 0.86（略扁，像视频里那样） */
    float bw = slotW * bwf;
    float bh = bw * 0.86f;
    float maxStackH = barPixH / (float)maxSt;
    if (bh > maxStackH) bh = maxStackH;
    float step = bh / (1.f - gap);
    if (step < bh) step = bh;

    float maxH = 0.f;
    for (int b = 0; b < JV_BANDS; b++) { float h = JVModelColumn(m, b); if (h > maxH) maxH = h; }

    /* ---- 柱体 ---- */
    for (int b = 0; b < JV_BANDS; b++) {
        float h = JVModelColumn(m, b);
        if (h <= 0.0008f) continue;
        if (bw < 1.2f || bh < 1.0f) continue;

        /* 中心对齐槽位；轻微抖动打破机械感 */
        float cx = (b + 0.5f) * slotW + (JVRandUnit(&seed) - 0.5f) * slotW * 0.10f;

        int n = (int)floorf(h * (float)maxSt + 0.30f);
        if (n < 1) n = 1;
        if (n > maxSt) n = maxSt;

        for (int k = 0; k < n; k++) {
            float cy = baselineY - bh * 0.5f - (float)k * step;
            if (cy + bh * 0.5f < 0.f) break;      /* 超出顶部，后面的更高，直接停 */

            float upT = (n > 1) ? ((float)k / (float)(n - 1)) : 0.f;
            JVRGB c = JVBuildBlockColor(m->style, 0, 2, h, upT);

            /* 重拍脉冲：整柱提亮 */
            float kick = m->beatPulse * 0.30f;
            c.r = JVClampf(c.r + kick * 0.42f, 0.f, 1.f);
            c.g = JVClampf(c.g + kick * 0.92f, 0.f, 1.f);
            c.b = JVClampf(c.b + kick * 0.86f, 0.f, 1.f);

            float jx = (JVRandUnit(&seed) - 0.5f) * bw * 0.26f;
            float jy = (JVRandUnit(&seed) - 0.5f) * bh * 0.18f;
            pushCube(out, cx + jx, cy + jy, bw, bh, depthF, c);

            /* 最高块上方拖出一两根白细丝 */
            if (k == n - 1 && h > 0.45f) {
                float s2 = JVRandUnit(&seed);
                if (s2 > 0.45f) {
                    float topY = baselineY - (float)n * step;
                    float len = (5.f + 22.f * s2) * (0.4f + 0.9f * h);
                    float hw2 = fmaxf(0.7f, slotW * 0.05f);
                    JVRGB wc = { 0.78f, 1.0f, 1.0f };
                    pushThread(out, cx, topY - len, len, hw2, wc, 0.55f);
                }
            }
        }
    }

    /* ---- 基线下方的密集碎丝倒影 ---- */
    int tpb = cfg.threadPerBand;
    if (tpb < 0) tpb = 0;
    if (tpb > 8) tpb = 8;
    for (int b = 0; b < JV_BANDS && tpb > 0; b++) {
        float h = JVModelColumn(m, b);
        float cx0 = (b + 0.5f) * slotW;
        for (int t = 0; t < tpb; t++) {
            float A = JVRandUnit(&seed), B = JVRandUnit(&seed), C = JVRandUnit(&seed);
            float cx = cx0 + (A - 0.5f) * slotW * 0.90f;
            if (cx < 0.5f || cx > viewW - 0.5f) continue;

            /* 视频里倒影比柱子还长，且与柱高无关 —— 只在很弱的范围内跟能量相关 */
            float len = reflMax * (0.30f + 0.70f * B) * (0.55f + 0.45f * h);
            if (len < 2.f) len = 2.f;
            float hw = slotW / (float)tpb * (0.07f + 0.12f * C);
            if (hw < 0.5f) hw = 0.5f;
            if (hw > slotW * 0.24f) hw = slotW * 0.24f;

            JVRGB c = JVModelColor(m->style, 0.30f + 0.40f * B, 0.45f + 0.55f * h);
            float alpha = (0.18f + 0.40f * h) * (0.40f + 0.60f * C);
            pushThread(out, cx, baselineY, len, hw, c, JVClampf(alpha, 0.f, 1.f));
        }
    }

    /* ---- 向上飘的绿色光粒 ---- */
    int pc = cfg.particleCount;
    if (pc < 0) pc = 0;
    if (pc > 72) pc = 72;
    if (maxH > 0.02f) {
        JVRGB pcol = JVModelParticleColor(m->style);
        float t = m->time;
        for (int i = 0; i < pc; i++) {
            float su = JVRandUnit(&seed), sv = JVRandUnit(&seed), sw = JVRandUnit(&seed);
            float phase = fmodf(t * (0.18f + 0.24f * sv) + sw, 1.0f);
            float px = su * viewW;
            float py = baselineY - barPixH * (0.04f + 1.15f * phase);
            if (py < -24.f) continue;
            float fade = sinf(phase * 3.14159265f);
            fade *= fade;
            float alpha = fade * (0.14f + 0.44f * maxH) * (0.40f + 0.60f * sw)
                        + m->beatPulse * 0.07f * fade;
            float radius = 0.7f + 2.0f * sv;
            pushParticle(out, px, py, radius, pcol, JVClampf(alpha, 0.f, 1.f));
        }
    }

    return 0;
}

int JVMeasureFrame(const JVModel *m, float viewW, float viewH,
                   const JVBuildCfg *cfgIn, JVStats *st) {
    if (!st) return -1;
    memset(st, 0, sizeof(*st));
    if (!m || viewW <= 1.f || viewH <= 1.f) return -1;

    JVBuildCfg c = cfgIn ? *cfgIn : JVBuildDefaultCfg();
    int maxSt = c.stacks;
    if (maxSt < 2) maxSt = 2;
    if (maxSt > 16) maxSt = 16;

    int bars = 0, blocks = 0;
    float fmaxH = 0.f;
    for (int b = 0; b < JV_BANDS; b++) {
        float h = JVModelColumn(m, b);
        if (h > fmaxH) fmaxH = h;
        if (h <= 0.0008f) continue;
        bars++;
        int n = (int)floorf(h * (float)maxSt + 0.30f);
        if (n < 1) n = 1;
        if (n > maxSt) n = maxSt;
        blocks += n;
    }
    st->bars = bars;
    st->blocks = blocks;
    st->threads = bars * (c.threadPerBand > 0 ? c.threadPerBand : 0);
    st->particles = (fmaxH > 0.02f) ? (c.particleCount > 0 ? c.particleCount : 0) : 0;
    st->maxH = fmaxH;
    st->baselineY = viewH * JVClampf(c.baselineFrac, 0.30f, 0.88f);
    return 0;
}
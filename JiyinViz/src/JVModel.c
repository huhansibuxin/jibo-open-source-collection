// JVModel.c — 季音频谱纯 C 核心实现
// 作者：季伯腾
#include "JVModel.h"
#include <math.h>
#include <string.h>

static float clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }
static float lerpf(float a, float b, float t) { return a + (b - a) * t; }

/* 对数重采样：把任意长度的频带数组映射到 JV_BANDS。
 * 低频带宽窄（细节多），高频带宽宽（压缩），接近人耳等响。 */
static void resampleLog(const float *in, int n, float *out) {
    if (!in || n <= 0) { for (int i = 0; i < JV_BANDS; i++) out[i] = 0.f; return; }
    if (n == JV_BANDS) {
        /* 直通也要清洗：NaN / 负值 / >1 一律压干净 */
        for (int i = 0; i < JV_BANDS; i++) {
            float v = in[i];
            if (v != v || v < 0.f) v = 0.f;
            if (v > 1.f) v = 1.f;
            out[i] = v;
        }
        return;
    }

    for (int b = 0; b < JV_BANDS; b++) {
        float t0 = (float)b / JV_BANDS;
        float t1 = (float)(b + 1) / JV_BANDS;
        float x0 = t0 * t0 * n;       /* 二次幂曲率 = 低频更密 */
        float x1 = t1 * t1 * n;
        int i0 = (int)floorf(x0);
        int i1 = (int)ceilf(x1);
        if (i0 < 0) i0 = 0;
        if (i1 <= i0) i1 = i0 + 1;
        if (i1 > n - 1) i1 = n - 1;
        if (i0 > n - 1) i0 = n - 1;

        float sum = 0.f, wsum = 0.f;
        for (int i = i0; i <= i1; i++) {
            float v = in[i];
            if (v != v || v < 0.f) v = 0.f;   /* NaN / 负值 → 0 */
            if (v > 1.f) v = 1.f;
            sum += v;
            wsum += 1.0f;
        }
        out[b] = (wsum > 0.f) ? (sum / wsum) : 0.f;
    }
}

void JVModelInit(JVModel *m, int style, float sensitivity) {
    if (!m) return;
    memset(m, 0, sizeof(*m));
    m->style = style;
    m->sensitivity = (sensitivity <= 0.f) ? 1.0f : sensitivity;
    m->lastBeat = -10.f;
}

void JVModelSetStyle(JVModel *m, int style) {
    if (!m) return;
    if (style < 0 || style >= JV_PALETTE_COUNT) style = 0;
    m->style = style;
}

void JVModelSetSensitivity(JVModel *m, float s) {
    if (!m) return;
    m->sensitivity = clampf(s, 0.2f, 4.0f);
}

void JVModelReset(JVModel *m) {
    if (!m) return;
    for (int i = 0; i < JV_BANDS; i++) { m->target[i] = 0; m->smooth[i] = 0; m->peak[i] = 0; }
    m->level = m->levelTarget = 0;
    m->bass = m->bassFast = m->bassSlow = 0;
    m->beatPulse = 0;
    m->idleFrames = 0;
}

void JVModelFeedBands(JVModel *m, const float *bands, int n) {
    if (!m) return;
    float tmp[JV_BANDS];
    resampleLog(bands, n, tmp);
    for (int i = 0; i < JV_BANDS; i++) m->target[i] = tmp[i];
    m->idleFrames = 0;
}

void JVModelFeedLevelBass(JVModel *m, float level, float bass) {
    if (!m) return;
    if (level != level) level = 0;             /* NaN guard */
    if (bass != bass) bass = level;
    m->levelTarget = clampf(level, 0.f, 1.f);
    /* 用总音量伪造一个频带形状：低频高、高频低 */
    float b = clampf(bass, 0.f, 1.f);
    for (int i = 0; i < JV_BANDS; i++) {
        float t = (float)i / (JV_BANDS - 1);
        float shape = 1.0f - 0.85f * powf(t, 0.75f);
        m->target[i] = clampf(m->levelTarget * shape * (0.55f + b * 0.75f), 0.f, 1.f);
    }
    m->idleFrames = 0;
}

void JVModelTick(JVModel *m, float dt) {
    if (!m) return;
    if (dt <= 0.f) dt = 1.f / 60.f;
    if (dt > 0.25f) dt = 0.25f;                /* 后台回来不要一次跳爆 */
    m->time += dt;

    for (int i = 0; i < JV_BANDS; i++) {
        float tgt = clampf(m->target[i] * m->sensitivity, 0.f, 1.0f);
        float cur = m->smooth[i];
        float a = (tgt > cur) ? (1.f - powf(0.5f, dt / 0.055f))   /* 起音 ~55ms */
                              : (1.f - powf(0.5f, dt / 0.30f));  /* 释放 ~300ms */
        if (a < 0.f) a = 0.f;
        if (a > 1.f) a = 1.f;
        m->smooth[i] = lerpf(cur, tgt, a);
        if (m->smooth[i] != m->smooth[i]) m->smooth[i] = 0.f;

        /* 峰值保持：向上立刻跟，向下按每秒 0.5 落 */
        float pk = m->peak[i] - 0.5f * dt;
        if (pk < m->smooth[i]) pk = m->smooth[i];
        if (pk < 0.f) pk = 0.f;
        m->peak[i] = pk;
    }

    /* 低频原始能量：取最低频段里的最大值（必须在平滑之前取，否则衰减尾巴会反复误判重拍） */
    float rawBass = 0.f;
    int lowBands = (JV_BANDS / 6) + 1;
    for (int i = 0; i < lowBands; i++) rawBass = fmaxf(rawBass, m->target[i]);
    m->bassRawPrev = m->bassRaw;
    m->bassRaw = rawBass;

    /* 总音量 / 低频 */
    float lv = m->levelTarget;
    m->level = lv > m->level ? lerpf(m->level, lv, 1.f - powf(0.5f, dt / 0.05f))
                             : lerpf(m->level, lv, 1.f - powf(0.5f, dt / 0.35f));

    float bs = rawBass;
    m->bassFast = lerpf(m->bassFast, bs, 1.f - powf(0.5f, dt / 0.045f));
    m->bassSlow = lerpf(m->bassSlow, bs, 1.f - powf(0.5f, dt / 0.46f));
    m->bass = m->bassFast;

    /* 重拍：原始低频出现明显上升沿 + 快包络高于慢包络 + 有能量 */
    float rise = m->bassRaw - m->bassRawPrev;
    if (rise > 0.10f && m->bassFast - m->bassSlow > 0.05f &&
        m->bassFast > 0.14f && (m->time - m->lastBeat) > 0.13f) {
        m->lastBeat = m->time;
        m->beatPulse = 1.f;
    }
    m->beatPulse *= powf(0.5f, dt / 0.10f);   /* 100ms 半衰期 */
    if (m->beatPulse < 0.0005f) m->beatPulse = 0.f;

    m->idleFrames++;
}

float JVModelColumn(const JVModel *m, int band) {
    if (!m) return 0.f;
    if (band < 0) band = 0;
    if (band >= JV_BANDS) band = JV_BANDS - 1;

    float h = m->smooth[band];
    float t = (JV_BANDS > 1) ? (float)band / (float)(JV_BANDS - 1) : 0.5f;

    /* 中心隆起：视频里正中最高、两侧渐低 */
    float env = JVModelMoundEnvelope(t, 1.0f);
    h = h * (0.42f + 0.58f * env);

    switch (m->style) {
        case JV_PALETTE_ICE:      h = powf(h, 1.25f); break;
        case JV_PALETTE_NEON:     h = powf(h, 0.78f) * 1.06f; break;
        case JV_PALETTE_MAGENTA:  h = powf(h, 0.62f) * 1.10f; break;
        default:                  h = powf(h, 0.90f); break;
    }

    h += m->beatPulse * 0.045f * (1.f - t * 0.6f);   /* 重拍整体顶一下 */
    return clampf(h, 0.f, 1.f);
}

int JVModelTowerCount(float h, int row) {
    if (row < 0) row = 0;
    if (row > JV_ROWS - 1) row = JV_ROWS - 1;
    if (h <= 0.f) return 0;
    float rowBias = 1.0f - (float)row * 0.085f;
    float hh = h * rowBias;
    int n = (int)floorf(hh * (float)JV_MAX_STACK + 0.35f);
    if (n < 1) n = 1;
    if (n > JV_MAX_STACK) n = JV_MAX_STACK;
    return n;
}

float JVModelMoundEnvelope(float t, float strength) {
    /* 从参考视频逐列量出的轮廓：主峰在约 44% 处，右侧约 63% 处有次峰。 */
    t = clampf(t, 0.f, 1.f);

    float mainPeak = expf(-powf((t - 0.44f) / 0.145f, 2.f));
    float subPeak  = expf(-powf((t - 0.63f) / 0.075f, 2.f));
    float base     = 0.10f;

    float v = base + mainPeak * 0.82f + subPeak * 0.34f;
    v = fminf(1.f, v);
    v = clampf(v, 0.06f, 1.f);

    return clampf(lerpf(1.f, v, strength), 0.f, 1.f);
}

float JVModelRowScaleX(int row) { return 1.0f - (float)row * 0.075f; }
float JVModelRowScaleY(int row) { return 1.0f - (float)row * 0.100f; }
float JVModelRowLift(int row)  { return (float)row * 0.055f; }
float JVModelRowAlpha(int row) {
    static const float a[JV_ROWS] = { 1.0f, 0.82f, 0.66f, 0.52f, 0.40f };
    if (row < 0) row = 0;
    if (row > JV_ROWS - 1) row = JV_ROWS - 1;
    return a[row];
}

JVRGB JVRGBLerp(JVRGB a, JVRGB b, float t) {
    t = clampf(t, 0.f, 1.f);
    JVRGB o = { lerpf(a.r, b.r, t), lerpf(a.g, b.g, t), lerpf(a.b, b.b, t) };
    return o;
}

JVRGB JVModelColor(int palette, float depth, float tint) {
    JVRGB near, far;
    switch (palette) {
        case JV_PALETTE_ICE:
            near = (JVRGB){ 0.88f, 0.98f, 1.00f };
            far  = (JVRGB){ 0.34f, 0.62f, 0.72f };
            break;
        case JV_PALETTE_NEON:
            near = (JVRGB){ 0.52f, 1.00f, 0.74f };
            far  = (JVRGB){ 0.08f, 0.42f, 0.30f };
            break;
        case JV_PALETTE_MAGENTA:
            near = (JVRGB){ 1.00f, 0.62f, 0.98f };
            far  = (JVRGB){ 0.38f, 0.10f, 0.46f };
            break;
        default:
            near = (JVRGB){ 0.30f, 1.00f, 1.00f };   /* 视频主色 #4DFFFF 附近 */
            far  = (JVRGB){ 0.02f, 0.36f, 0.40f };
            break;
    }
    JVRGB c = JVRGBLerp(near, far, clampf(depth, 0.f, 1.f));
    c.r = clampf(c.r * tint, 0.f, 1.f);
    c.g = clampf(c.g * tint, 0.f, 1.f);
    c.b = clampf(c.b * tint, 0.f, 1.f);
    return c;
}

JVRGB JVModelGlowColor(int palette) {
    switch (palette) {
        case JV_PALETTE_ICE:     return (JVRGB){ 0.35f, 0.72f, 0.85f };
        case JV_PALETTE_NEON:    return (JVRGB){ 0.22f, 0.85f, 0.48f };
        case JV_PALETTE_MAGENTA: return (JVRGB){ 0.78f, 0.25f, 0.85f };
        default:                 return (JVRGB){ 0.05f, 0.62f, 0.70f };
    }
}

JVRGB JVModelParticleColor(int palette) {
    switch (palette) {
        case JV_PALETTE_ICE:     return (JVRGB){ 0.80f, 0.95f, 1.00f };
        case JV_PALETTE_NEON:    return (JVRGB){ 0.62f, 1.00f, 0.70f };
        case JV_PALETTE_MAGENTA: return (JVRGB){ 1.00f, 0.72f, 0.95f };
        default:                 return (JVRGB){ 0.45f, 1.00f, 0.72f };
    }
}

float JVClampf(float v, float lo, float hi) { return clampf(v, lo, hi); }

/* ---------- 布局 ---------- */
JVRect JVLayoutCompute(float widthFrac, float aspect, float centerX, float centerY,
                       float screenW, float screenH) {
    JVRect r = { 0, 0, 0, 0 };
    if (screenW <= 0.f || screenH <= 0.f) return r;
    widthFrac = clampf(widthFrac, 0.12f, 1.0f);
    if (aspect <= 0.f) aspect = 4.0f;

    r.w = screenW * widthFrac;
    r.h = r.w / aspect;
    float minH = 56.f;
    if (r.h < minH) { r.h = minH; r.w = minH * aspect; }

    r.x = centerX - r.w * 0.5f;
    r.y = centerY - r.h * 0.5f;
    return JVRectClamp(r, screenW, screenH, 0.f);
}

JVRect JVRectClamp(JVRect r, float screenW, float screenH, float margin) {
    if (screenW <= 0.f || screenH <= 0.f) return r;
    if (margin < 0.f) margin = 0.f;
    if (r.w > screenW - margin * 2.f) r.w = screenW - margin * 2.f;
    if (r.h > screenH - margin * 2.f) r.h = screenH - margin * 2.f;
    if (r.w < 1.f) r.w = 1.f;
    if (r.h < 1.f) r.h = 1.f;
    if (r.x < margin) r.x = margin;
    if (r.y < margin) r.y = margin;
    if (r.x + r.w > screenW - margin) r.x = screenW - margin - r.w;
    if (r.y + r.h > screenH - margin) r.y = screenH - margin - r.h;
    if (r.x < 0.f) r.x = 0.f;
    if (r.y < 0.f) r.y = 0.f;
    return r;
}

int JVRectContains(JVRect r, float px, float py) {
    return (px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h);
}

int JVRectHitExpanded(JVRect r, float px, float py, float pad) {
    return JVRectContains((JVRect){ r.x - pad, r.y - pad, r.w + pad * 2.f, r.h + pad * 2.f }, px, py);
}

float JVNormX(float px, float screenW) { return (screenW > 0.f) ? clampf(px / screenW, 0.f, 1.f) : 0.f; }
float JVNormY(float py, float screenH) { return (screenH > 0.f) ? clampf(py / screenH, 0.f, 1.f) : 0.f; }
float JVDenormX(float nx, float screenW) { return clampf(nx, 0.f, 1.f) * screenW; }
float JVDenormY(float ny, float screenH) { return clampf(ny, 0.f, 1.f) * screenH; }
// JVModel.h — 季音频谱纯 C 核心（零 UIKit / 零 Apple 依赖，可在任意平台穷举测试）
// 作者：季伯腾
#ifndef JV_MODEL_H
#define JV_MODEL_H

#include <stddef.h>

#define JV_BANDS        64   /* 频带数（= 纹理宽度） */
#define JV_ROWS         5    /* 3D 深度层数 */
#define JV_MAX_STACK    15   /* 每层最多码几个方块 */

typedef struct { float x, y, w, h; } JVRect;
typedef struct { float r, g, b; } JVRGB;

/* ---------- 配色 ---------- */
enum {
    JV_PALETTE_CYAN   = 0,   /* 视频同款：青 */
    JV_PALETTE_ICE    = 1,   /* 冷白冰 */
    JV_PALETTE_NEON   = 2,   /* 荧光绿 */
    JV_PALETTE_MAGENTA= 3,   /* 品红紫 */
    JV_PALETTE_COUNT  = 4
};

/* ---------- 模型 ---------- */
typedef struct {
    float target[JV_BANDS];   /* 外部喂进来的原始能量 0..1 */
    float smooth[JV_BANDS];   /* 起音快 / 释放慢 */
    float peak[JV_BANDS];     /* 峰值保持，缓慢下落 */
    float level;              /* 总音量 */
    float levelTarget;
    float bass;               /* 低频（鼓点） */
    float bassRaw;            /* 未平滑的原始低频能量 */
    float bassRawPrev;        /* 上一帧原始低频，用于判「上升沿」 */
    float bassFast, bassSlow; /* 重拍检测包络 */
    float lastBeat;           /* 最近重拍时间戳（秒，调用方给） */
    float beatPulse;          /* 0..1 重拍闪光，指数衰减 */
    float time;
    int   style;
    float sensitivity;
    int   idleFrames;
} JVModel;

void  JVModelInit(JVModel *m, int style, float sensitivity);
void  JVModelSetStyle(JVModel *m, int style);
void  JVModelSetSensitivity(JVModel *m, float sensitivity);
void  JVModelReset(JVModel *m);

/* 喂数据：n 可以 != JV_BANDS，内部按对数重采样；任意线程由调用方保证 */
void  JVModelFeedBands(JVModel *m, const float *bands, int n);
void  JVModelFeedLevelBass(JVModel *m, float level, float bass);

/* 每帧推进：dt 秒。无数据时自然衰减到 0 */
void  JVModelTick(JVModel *m, float dt);

/* 某频带的柱高 0..1（已叠 mound 包络 + 灵敏度 + 样式整形） */
float JVModelColumn(const JVModel *m, int band);

/* 视觉效果用：h 为柱高，返回该深度层应该码几块方块（0..JV_MAX_STACK） */
int   JVModelTowerCount(float h, int row);

/* 中心隆起的包络（视频里那种圆丘轮廓）。t 为 0..1 的横向位置 */
float JVModelMoundEnvelope(float t, float strength);

/* 方块在 3D 层里的横向收缩 / 纵向收缩 / 抬高 / 不透明度 */
float JVModelRowScaleX(int row);
float JVModelRowScaleY(int row);
float JVModelRowLift(int row);
float JVModelRowAlpha(int row);

/* 配色查表：depth 0(前)..1(后)，tint 0..1 亮度 */
JVRGB JVModelColor(int palette, float depth, float tint);
JVRGB JVModelGlowColor(int palette);
JVRGB JVModelParticleColor(int palette);
JVRGB JVRGBLerp(JVRGB a, JVRGB b, float t);

/* ---------- 布局 / 交互（纯数学，便于测试） ---------- */
JVRect JVLayoutCompute(float widthFrac, float aspect,
                       float centerX, float centerY,
                       float screenW, float screenH);
JVRect JVRectClamp(JVRect r, float screenW, float screenH, float margin);
int    JVRectContains(JVRect r, float px, float py);
int    JVRectHitExpanded(JVRect r, float px, float py, float pad);

float  JVNormX(float px, float screenW);
float  JVNormY(float py, float screenH);
float  JVDenormX(float nx, float screenW);
float  JVDenormY(float ny, float screenH);
float  JVClampf(float v, float lo, float hi);

#endif /* JV_MODEL_H */
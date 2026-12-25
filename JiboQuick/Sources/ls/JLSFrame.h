/* JLSFrame.h — 帧表示（灰度降采样帧 + RGBA 帧），零依赖 */
#ifndef JLS_FRAME_H
#define JLS_FRAME_H
#include <stdint.h>
#include <stddef.h>
#include "JLSConfig.h"

/* 一帧 RGBA8888 像素（iOS 上来自 CVPixelBuffer，测试里来自 raw/PNG） */
typedef struct {
    uint8_t *px;        /* width*height*4, RGBA 顺序 */
    int      w;
    int      h;
    int      stride;    /* 每行字节数 */
    double   t;         /* 时间戳（秒） */
} JLSRGBA;

/* 灰度降采样帧。
 * 行步长取 1（精度优先）：纵向位移直接等于源图像素，
 * 不用再做"4 行网格"的取整，拼接不会错 1~3 行。
 * 列步长取 4（省算力）：位移估计只关心纵向对齐，横向抽样不影响结果。 */
typedef struct {
    uint8_t   *g;       /* 灰度缓冲, gw*gh */
    double    *prof;    /* 每行均值（行剖面），位移粗定位用 */
    int        gw, gh;
    int        topPx;   /* 对应源图起始行 */
    int        botPx;   /* 对应源图结束行（不含） */
    int        yStep;
    int        colStep;
    int        srcW;
    int        srcH;
    double     t;
} JLSGray;

int  JLSGrayFromRGBA(const JLSRGBA *src, JLSGray *out);
int  JLSGrayFromRGBABand(const JLSRGBA *src, JLSGray *out, int topPx, int botPx);
void JLSGrayFree(JLSGray *g);

/* 两帧同尺寸灰度图的重叠区平均绝对差（0~255，用于静止判定） */
double JLSMeanAbsDiff(const JLSGray *a, const JLSGray *b);

/* 帧内容方差（纹理强度），用来识别纯色页面 */
double JLSGrayVariance(const JLSGray *g);

#endif
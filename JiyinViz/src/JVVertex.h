// JVVertex.h — 帧几何构建（纯 C，零 GL / 零 UIKit，可离线测试与软光栅预览）
//
// 形态对照参考视频：**单层等距方块柱**，不是多层堆叠。
//   · 每列一根柱子，由若干等大的圆角方块从基线向上码起
//   · 柱高随频带能量变化，中央隆起成丘（末尾还有一座次峰）
//   · 基线下是密集的细碎倒影丝，越靠基线越亮
//   · 上方飘着绿色光粒
//
// 清晰度策略：CPU 只算几何（顶点少、与像素数无关），GPU 片元做解析 SDF +
// 导数抗锯齿。任何分辨率都锐利 —— 这才是真正的超清。
//
// 顶点布局（12 float）：x,y | lx,ly | sx,sy | rad | r,g,b | shade | mode
//   x,y    视图局部坐标（点，原点左上，y 向下）
//   lx,ly  归一局部坐标 -1..1（四角固定）
//   sx,sy  点空间半尺寸（sx<=0 表示不做 SDF，按纯三角形填充）
//   rad    点空间圆角半径
//   r,g,b  线性颜色
//   shade  明暗系数（顶面 >1）/ 透明度
//   mode   0=方块面 1=倒影丝 2=光粒
//
// 作者：季伯腾
#ifndef JV_VERTEX_H
#define JV_VERTEX_H

#include "JVModel.h"

#define JV_VERT_FLOATS  12
#define JV_VERTS_QUAD    6
#define JV_VERTS_CUBE   18   /* 3 个面 × 6 */

/* 顶点数上限（不是面片个数）。超了截断并置 truncated=1，不 realloc、不越界。 */
#define JV_MAX_BLOCK_VERTS    48000  /* 约 2600 个立方体 */
#define JV_MAX_THREAD_VERTS    9000  /* 1500 根丝 */
#define JV_MAX_PART_VERTS       600  /* 100 个光粒 */

typedef struct {
    float x, y;
    float lx, ly;
    float sx, sy;
    float rad;
    float r, g, b;
    float shade;
    float mode;
} JVVert;

typedef struct {
    JVVert *blocks;      int blockCap,    blockCount;
    JVVert *threads;     int threadCap,   threadCount;
    JVVert *particles;   int particleCap, particleCount;

    float baselineY;
    int   truncated;
} JVDraw;

typedef struct {
    int   bars;
    int   blocks;      /* 立方体个数 */
    int   threads;     /* 丝根数 */
    int   particles;   /* 光粒个数 */
    float maxH;
    float baselineY;
    int   truncated;
} JVStats;

typedef struct {
    float reflDepth;      /* 倒影最大长度占下半区的比例 0..1 */
    float barMaxFrac;     /* 柱区高度占视图高度的比例 */
    float baselineFrac;   /* 基线在视图高度的比例 */
    float gap;            /* 同柱相邻方块的竖向间隙比例 0..0.8 */
    float blockWidthFrac; /* 方块宽度占槽宽的比例 */
    float depthFrac;      /* 等距厚度占边长的比例 */
    int   threadPerBand;  /* 每个频带几根倒影丝 0..8 */
    int   particleCount;  /* 光粒数 0..72 */
    int   stacks;         /* 满柱最多码几块 2..16 */
} JVBuildCfg;

JVBuildCfg JVBuildDefaultCfg(void);

void JVDrawInit(JVDraw *d,
                JVVert *bv, int bcap,
                JVVert *tv, int tcap,
                JVVert *pv, int pcap);

int  JVBuildFrame(const JVModel *m, float viewW, float viewH,
                  const JVBuildCfg *cfg, JVDraw *out);

int  JVMeasureFrame(const JVModel *m, float viewW, float viewH,
                    const JVBuildCfg *cfg, JVStats *st);

JVRGB JVBuildBlockColor(int palette, int row, int rows, float h, float upT);
float JVBuildFaceShade(int face);

unsigned int JVRandNext(unsigned int *s);
float        JVRandUnit(unsigned int *s);

#endif
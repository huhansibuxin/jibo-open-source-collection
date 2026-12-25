/* JLStitch.h — 滚动拼接画布 */
#ifndef JLS_STITCH_H
#define JLS_STITCH_H
#include "JLSFrame.h"
#include "JLSTrack.h"

typedef struct {
    uint8_t *canvas;       /* RGBA8888, 宽 = w, 高 = rows */
    int      w;
    int      rows;         /* 已拼行数 */
    int      capRows;
    int      bandTop;      /* 内容带上沿（源帧坐标） */
    int      bandBottom;   /* 内容带下沿（不含） */
    int      framesIn;
    int      framesDropped;
    int      truncated;
    JLSGray  prev;         /* 上一帧灰度（内容带） */
    int      hasPrev;
    int      lastShift;    /* 上一帧的位移（降采样行），作为运动先验 */
    int      insetTop;     /* 裁掉的上栏像素，-1 = 未设置 */
    int      insetBottom;  /* 裁掉的下栏像素，-1 = 未设置 */
} JLSStitcher;

void JLSStitcherInit(JLSStitcher *st);
void JLSStitcherFree(JLSStitcher *st);

/* 裁掉上/下固定栏（状态栏、导航栏、底部工具栏），单位：源帧像素。
 * 必须在 JLSStitcherBegin 之前调用。 */
void JLSStitcherSetInsets(JLSStitcher *st, int topPx, int bottomPx);

int  JLSStitcherBegin(JLSStitcher *st, const JLSRGBA *first);
JLSTrackResult JLSStitcherPush(JLSStitcher *st, const JLSRGBA *frame);

/* 复用缓冲灰度化 */
int  JLSGrayRefill(JLSGray *g, const JLSRGBA *src);
int  JLSGrayRefillBand(JLSGray *g, const JLSRGBA *src, int topPx, int botPx);

#endif
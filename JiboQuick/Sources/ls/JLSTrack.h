/* JLSTrack.h — 帧间纵向位移估计（滚动拼接的核心） */
#ifndef JLS_TRACK_H
#define JLS_TRACK_H
#include "JLSFrame.h"

typedef struct {
    int    shift;      /* 降采样坐标系下的位移（行） */
    int    dySource;   /* 换算成原图像素的新增高度 */
    int    appended;   /* 实际拼进画布的行数 */
    double cost;       /* 最佳位移处的平均像素差，越小越可信 */
    double coverage;   /* 重叠区占新帧比例 0~1 */
    int    ok;         /* 1 = 采信，0 = 丢帧 */
    int    ambiguous;  /* 1 = 检测到周期歧义（多个等价解） */
} JLSTrackResult;

/**
 * 估计 prev -> cur 的纵向位移。
 *
 * 原理：用户向上滑动时，新内容从底部进入、旧内容从顶部离开，
 * 所以 cur 的第 0 行对应 prev 的第 s 行（s = 位移行数）。
 * 在 s 上做两级搜索：粗搜（步长 4）→ 精搜（±4 逐行），取平均绝对差最小者。
 */
JLSTrackResult JLSEstimateShift(const JLSGray *prev, const JLSGray *cur, int maxShift);

/* 带运动先验的版本。
 *
 * 为什么需要 hint：列表页/表格的行高往往整除滑动距离，
 * 滚过 1 整项后画面与原来几乎一模一样（周期歧义），
 * 纯最小代价会解出 dy=0。此时用"上一帧的位移"当先验，
 * 在代价接近的多个解里挑最接近惯性预测的那个，就能接上。
 *
 * hint：上一帧的位移（源图行），0 表示没有先验。 */
JLSTrackResult JLSEstimateShiftEx(const JLSGray *prev, const JLSGray *cur,
                                  int maxShift, int hint);

#endif
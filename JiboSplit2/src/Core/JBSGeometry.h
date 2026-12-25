#ifndef JBS_GEOMETRY_H
#define JBS_GEOMETRY_H

/* 纯 C 几何层：不依赖 UIKit，可在 iSH 里直接跑单元测试 */

typedef enum {
    JBSModeSplit = 0,      /* 上下分屏 */
    JBSModeFloat = 1,      /* 悬浮小窗 */
    JBSModeFull  = 2       /* 全屏 */
} JBSMode;

typedef struct { double x, y, w, h; } JBSRect;

typedef struct {
    JBSRect top;      /* 上半 / 主窗 */
    JBSRect bottom;   /* 下半 / 副窗 */
    JBSRect divider;  /* 分隔条 */
} JBSSplitResult;

/* 安全区域：通常是全屏 bounds 去掉状态栏与 home indicator */
int jbs_split(JBSRect bounds, double fraction, double divider,
              double minTop, double minBottom, JBSSplitResult *out);

/* 把矩形夹回边界内，并限制比例 */
int jbs_float_rect(JBSRect bounds, double scale, double anchorX, double anchorY,
                   double minSide, JBSRect *out);

/* 判断点是否在矩形内 */
int jbs_rect_contains(JBSRect r, double px, double py);

/* 把字符串 "x,y,w,h" 解析成矩形，失败返回 0 */
int jbs_rect_from_string(const char *s, JBSRect *out);

#endif
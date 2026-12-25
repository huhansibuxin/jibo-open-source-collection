#ifndef JBS_RING_GEOMETRY_H
#define JBS_RING_GEOMETRY_H

#include <math.h>
#include <stddef.h>

/* -std=c11 -pedantic 下 glibc/musl 都不保证暴露 M_PI（它是 POSIX 扩展）。
 * 自己定义，避免每加一个编译目标就要回来改 include。 */
#ifndef JBS_PI
#define JBS_PI 3.14159265358979323846
#endif

/* Pure geometry for the quick-ring callout. Units are UIKit points.
 *
 * 为什么要单独抽成纯 C：环上 4~8 个按钮的落点、贴边夹取、径向命中，
 * 全都跟"屏幕尺寸 / 安全区 / 横竖屏 / 左右手"这四件事纠缠。放在 ObjC 里
 * 就只能靠真机肉眼看，没法离线断言。这里全部做成无状态纯函数，
 * Tests/test_ring.c 可以对任意屏幕尺寸穷举性质，CI 不需要 Apple SDK。
 *
 * 角度约定：0 度 = +x（屏幕右侧），90 度 = +y（屏幕下方），顺时针为正。
 * 这和 UIKit 的 y 轴向下一致，避免每处转换都写一次 sin 取负。 */

typedef struct {
    double x;
    double y;
} JBSRingPoint;

typedef struct {
    double minX, minY, maxX, maxY;
} JBSRingRect;

static inline JBSRingRect JBSRingRectMake(double minX, double minY,
                                          double maxX, double maxY) {
    JBSRingRect r;
    r.minX = minX; r.minY = minY; r.maxX = maxX; r.maxY = maxY;
    return r;
}

/* 环心基准角：右手柄的可用半圆朝左（180 度），左手柄朝右（0 度）。
 * 手柄贴在屏幕边缘，环只能往屏幕内侧长，所以半圆是硬约束而不是偏好。 */
static inline double JBSRingBaseAngle(int edgeRight) {
    return edgeRight ? 180.0 : 0.0;
}

/* 单个条目的角度：count 个条目在 [base-spread, base+spread] 上等分。
 * count<=1 时恒落在基准角上（单条目不铺开，避免"一个点也算扇区"）。
 * spread 为 0 时全部重叠在基准角 —— 调用方应当先用 JBSRingSpreadForCount。 */
static inline double JBSRingItemAngle(double baseDeg, double spreadDeg,
                                      int index, int count) {
    if (count <= 1) return baseDeg;
    if (index < 0) index = 0;
    if (index >= count) index = count - 1;
    double t = (double)index / (double)(count - 1);
    if (!isfinite(spreadDeg) || spreadDeg < 0.0) spreadDeg = 0.0;
    return baseDeg - spreadDeg + 2.0 * spreadDeg * t;
}

/* 半张角：让 count 个直径 itemDiameter 的圆在半径 radius 的弧上不重叠，
 * 且相邻圆心间距至少 itemDiameter 的 1.08 倍（留 8% 视觉缝）。
 * 结果夹在 [48, 168]：小于 48 时条目会挤成一团、大于 168 时超出半圆。 */
static inline double JBSRingSpreadForCount(int count, double itemDiameter,
                                           double radius) {
    if (count <= 1) return 0.0;
    if (!isfinite(itemDiameter) || itemDiameter <= 0.0) itemDiameter = 56.0;
    if (!isfinite(radius) || radius <= 1.0) return 168.0;
    double need = (double)(count - 1) * itemDiameter * 1.08;
    double half = (need / radius) * (180.0 / JBS_PI) * 0.5;
    if (half < 48.0) return 48.0;
    if (half > 168.0) return 168.0;
    return half;
}

/* 环半径：按屏幕短边缩放，夹在 [64, 132]。
 * 844pt 基准（iPhone 13/14/15 的非 Pro Max 高度）下建议 86pt。 */
static inline double JBSRingRadius(double screenW, double screenH,
                                   double preferred) {
    if (!isfinite(screenW) || !isfinite(screenH) || screenW < 40.0 || screenH < 40.0)
        return 86.0;
    if (!isfinite(preferred) || preferred <= 0.0) preferred = 86.0;
    double shortSide = fmin(screenW, screenH);
    double scale = shortSide / 390.0;          /* 390 是 iPhone 12/13/14 的宽度 */
    if (scale < 0.78) scale = 0.78;
    if (scale > 1.22) scale = 1.22;
    double r = preferred * scale;
    if (r < 64.0) return 64.0;
    if (r > 132.0) return 132.0;
    return r;
}

/* 把点夹进矩形（矩形已按 itemRadius 内缩过）。环心贴边时条目会往屏幕外跑，
 * 逐条目夹取比"整体缩半径"好：整体缩会让另一侧的条目挤到一起。 */
static inline JBSRingPoint JBSRingClampToRect(JBSRingPoint p, JBSRingRect rect) {
    if (!isfinite(p.x)) p.x = rect.minX;
    if (!isfinite(p.y)) p.y = rect.minY;
    if (rect.maxX < rect.minX) { double m = (rect.minX + rect.maxX) * 0.5; rect.minX = rect.maxX = m; }
    if (rect.maxY < rect.minY) { double m = (rect.minY + rect.maxY) * 0.5; rect.minY = rect.maxY = m; }
    if (p.x < rect.minX) p.x = rect.minX;
    if (p.x > rect.maxX) p.x = rect.maxX;
    if (p.y < rect.minY) p.y = rect.minY;
    if (p.y > rect.maxY) p.y = rect.maxY;
    return p;
}

/* 单条目落点：先在环上算，再夹进可用区。
 * avail 应已按 safeAreaInsets 让过刘海/小白条，再按 itemRadius 内缩。 */
static inline JBSRingPoint JBSRingItemCenter(double cx, double cy, double radius,
                                             double angleDeg, JBSRingRect avail) {
    double rad = angleDeg * (JBS_PI / 180.0);
    JBSRingPoint p;
    p.x = cx + radius * cos(rad);
    p.y = cy + radius * sin(rad);
    return JBSRingClampToRect(p, avail);
}

/* 径向命中：手指位置离哪个条目最近。
 * 返回 -1 表示超出 tolerance（调用方据此画"未选中"态）。
 * tolerance 是绝对点数，推荐 itemRadius * 1.35；不要按圆心距 < itemRadius
 * 判定，那是圆形命中区，环上相邻条目的缝隙会互相吃掉。 */
static inline int JBSRingHitTest(JBSRingPoint finger, const JBSRingPoint *centers,
                                 int count, double tolerance) {
    if (!centers || count <= 0) return -1;
    if (!isfinite(tolerance) || tolerance <= 0.0) return -1;
    int best = -1;
    double bestD = tolerance;
    for (int i = 0; i < count; i++) {
        double dx = finger.x - centers[i].x;
        double dy = finger.y - centers[i].y;
        double d = sqrt(dx * dx + dy * dy);
        if (d <= bestD) {          /* <= 让"完全等距"落到后一个，保持可预测 */
            bestD = d;
            best = i;
        }
    }
    return best;
}

/* 常用的"径向"命中：手柄拖出一段距离后才展开环形菜单。
 * progress 0→1，返回 >0 才算过了起始阈值。低于阈值时环不出现，
 * 保证轻点短柄（打开旧面板）和长按拖出（开环）不打架。 */
static inline double JBSRingRevealProgress(double travel, double threshold) {
    if (!isfinite(travel) || travel < 0.0) travel = 0.0;
    if (!isfinite(threshold) || threshold <= 0.0) threshold = 28.0;
    double p = travel / threshold;
    if (p > 1.0) p = 1.0;
    return p;
}

/* ease-out-back：先冲过头再回弹，环"弹出来"的手感就靠它。
 *
 * 注意它**不是单调函数**：在 p≈0.58 处到达峰值约 1.10，之后回落收敛到 1.0。
 * 这正是 "back" 的定义，不要试图"修"成单调 —— 改成单调就变成普通 ease-out，
 * 弹出手感就没了。条目落点已由 JBSRingClampToRect 兜住，过冲不会跑出屏幕。
 * 上限夹到 1.10 只为挡住病态输入的极端值。 */
static inline double JBSRingEase(double p) {
    if (!isfinite(p)) return 0.0;
    if (p <= 0.0) return 0.0;
    if (p >= 1.0) return 1.0;
    const double c1 = 1.70158;
    const double c3 = c1 + 1.0;
    double u = p - 1.0;
    double v = 1.0 + c3 * u * u * u + c1 * u * u;
    if (v < 0.0) return 0.0;
    if (v > 1.10) return 1.10;
    return v;
}

/* 夹角判定：手指在环内绕动的方向（用于"滑到哪就选哪"）。
 * 返回 [-180,180]，以 base 为 0。避免 atan2 在 180 度处跳变导致选错条目。 */
static inline double JBSRingDeltaAngle(double baseDeg, double rawDeg) {
    double d = rawDeg - baseDeg;
    while (d > 180.0) d -= 360.0;
    while (d < -180.0) d += 360.0;
    return d;
}

/* 上下分屏 / 横竖屏切换后环要不要重排：仅当宽度或高度变化超过 1pt。 */
static inline int JBSRingNeedsRelayout(double oldW, double oldH,
                                       double newW, double newH) {
    if (!isfinite(oldW) || !isfinite(oldH) || !isfinite(newW) || !isfinite(newH))
        return 1;
    return (fabs(oldW - newW) > 1.0 || fabs(oldH - newH) > 1.0) ? 1 : 0;
}

#endif /* JBS_RING_GEOMETRY_H */
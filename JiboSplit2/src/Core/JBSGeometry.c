#include "JBSGeometry.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

static double clampd(double v, double lo, double hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

int jbs_split(JBSRect bounds, double fraction, double divider,
              double minTop, double minBottom, JBSSplitResult *out) {
    if (!out) return 0;
    if (bounds.w <= 0 || bounds.h <= 0) return 0;
    if (divider < 0) divider = 0;
    if (divider > bounds.h) return 0;

    double usable = bounds.h - divider;
    if (usable < minTop + minBottom) return 0;

    double frac = clampd(fraction, 0.25, 0.95);
    double topH = usable * frac;
    if (topH < minTop) topH = minTop;
    if (usable - topH < minBottom) topH = usable - minBottom;
    double botH = usable - topH;
    if (botH <= 0) return 0;

    out->top.x = bounds.x;
    out->top.y = bounds.y;
    out->top.w = bounds.w;
    out->top.h = topH;

    out->divider.x = bounds.x;
    out->divider.y = bounds.y + topH;
    out->divider.w = bounds.w;
    out->divider.h = divider;

    out->bottom.x = bounds.x;
    out->bottom.y = bounds.y + topH + divider;
    out->bottom.w = bounds.w;
    out->bottom.h = botH;
    return 1;
}

int jbs_float_rect(JBSRect bounds, double scale, double anchorX, double anchorY,
                   double minSide, JBSRect *out) {
    if (!out || bounds.w <= 0 || bounds.h <= 0) return 0;
    if (minSide <= 0) minSide = 60.0;

    double s = clampd(scale, 0.25, 1.0);
    double w = bounds.w * s;
    double h = bounds.h * s;
    double aspect = bounds.w / bounds.h;
    /* 保持屏幕比例，避免窗口变形 */
    if (w / h > aspect) w = h * aspect; else h = w / aspect;
    if (w < minSide) { w = minSide; h = w / aspect; }
    if (h < minSide) { h = minSide; w = h * aspect; }

    double ax = clampd(anchorX, 0.0, 1.0);
    double ay = clampd(anchorY, 0.0, 1.0);

    double x = bounds.x + (bounds.w - w) * ax;
    double y = bounds.y + (bounds.h - h) * ay;

    double maxX = bounds.x + bounds.w - w;
    double maxY = bounds.y + bounds.h - h;
    x = clampd(x, bounds.x, maxX < bounds.x ? bounds.x : maxX);
    y = clampd(y, bounds.y, maxY < bounds.y ? bounds.y : maxY);

    out->x = x; out->y = y; out->w = w; out->h = h;
    return 1;
}

int jbs_rect_contains(JBSRect r, double px, double py) {
    return px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h;
}

int jbs_rect_from_string(const char *s, JBSRect *out) {
    if (!s || !out) return 0;
    double x, y, w, h;
    if (sscanf(s, "%lf,%lf,%lf,%lf", &x, &y, &w, &h) != 4) return 0;
    if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h)) return 0;
    if (w <= 0 || h <= 0) return 0;
    out->x = x; out->y = y; out->w = w; out->h = h;
    return 1;
}
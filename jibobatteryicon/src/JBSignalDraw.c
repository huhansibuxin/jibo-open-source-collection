/*
 * JBSignalDraw.c —— 季伯信号 · 五款蜂窝信号主题的纯 CoreGraphics 矢量绘制
 *
 * 设计权威来源：tools/render_signal_preview.py（Pillow 定稿）。
 * 本文件只依赖 CoreGraphics（纯 C），同时被 SpringBoard 主 dylib 与 Preferences
 * 设置 dylib 编译，保证「设置页卡片预览」和「状态栏真机渲染」是同一套几何/配色，
 * 所见即所得。后期加款：在 JBSignalStyleName/Desc 表、JBSignalDraw 的 switch 里各加一项。
 *
 * 坐标系：统一在 120 x 96 的设计盒里绘制，绘制前由 JBSignalDraw 做等比 fit 并翻转
 * y 轴，使本文件内所有坐标都与 Pillow 脚本一致（原点左上、y 向下、底部基线 84）。
 * 状态栏实际视图很小，调用方把 host.bounds 或卡片尺寸传进来即可，矢量自动缩放。
 */

#include "JBSignalDraw.h"
#include <math.h>
#include <string.h>
#include <stdio.h>
#include <limits.h>
#include <dlfcn.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ---------------- 设计盒几何（与 render_signal_preview.py 一致） ---------------- */
#define SIG_W      120.0
#define SIG_H      96.0
#define SIG_BASE   84.0   /* 四根条共同的底部基线（逻辑坐标，y 向下） */
#define SIG_BW     20.0   /* 通用条宽 */
#define SIG_GAP    9.0    /* 条间距 */
#define SIG_X0     6.5    /* 第一根条左缘 */
static const double SIG_HS[4] = {26.0, 42.0, 58.0, 74.0}; /* 四根条高度，递增 */

static double sigCenterX(int i) {
    return SIG_X0 + (double)i * (SIG_BW + SIG_GAP) + SIG_BW * 0.5;
}
static double sigTopY(int i) {
    return SIG_BASE - SIG_HS[i];
}

/* ---------------- 基础绘制辅助 ---------------- */

static void sigFillRGB(CGContextRef c, double r, double g, double b, double a) {
    CGContextSetRGBFillColor(c, r, g, b, a);
}
static void sigStrokeRGB(CGContextRef c, double r, double g, double b, double a) {
    CGContextSetRGBStrokeColor(c, r, g, b, a);
}

/* 把圆角矩形路径追加到当前 path（不绘制）。
 * 真机崩溃教训（iOS16.5 Preferences SIGABRT，CGPathAddRoundedRect 断言）：
 * CoreGraphics 要求 2*cornerWidth<=rect.width 且 2*cornerHeight<=rect.height，
 * 尺寸为负/NaN 或半径超过短边一半都会 _CGHandleAssert→abort。
 * 这里统一做合法性校验并把半径 clamp 到短边一半，保证任何调用点（含后期新增款式）都安全。 */
static void sigAddRoundRect(CGContextRef c, double x, double y, double w, double h, double r) {
    if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) || !isfinite(r)) return;
    if (w <= 0.0 || h <= 0.0) return;
    if (r < 0.0) r = 0.0;
    double maxR = (w < h ? w : h) * 0.5;
    if (r > maxR) r = maxR;
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathAddRoundedRect(p, NULL, CGRectMake(x, y, w, h), r, r);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

static void sigFillRoundRect(CGContextRef c, double x, double y, double w, double h, double r,
                             double r_, double g, double b, double a) {
    sigAddRoundRect(c, x, y, w, h, r);
    sigFillRGB(c, r_, g, b, a);
    CGContextFillPath(c);
}

/* 在 rect 内画竖向线性渐变：逻辑顶部 = top，逻辑底部 = bot（CTM 已翻转 y） */
static void sigVerticalGradient(CGContextRef c, double x, double y, double w, double h,
                               const double top[3], const double bot[3], double alpha) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = {
        top[0], top[1], top[2], alpha,
        bot[0], bot[1], bot[2], alpha
    };
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGColorSpaceRelease(cs);
    if (!grad) return;
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(x, y, w, h));
    CGContextDrawLinearGradient(c, grad, CGPointMake(x, y), CGPointMake(x, y + h), 0);
    CGContextRestoreGState(c);
    CGGradientRelease(grad);
}

/* 椭圆填充（逻辑坐标，y 向下） */
static void sigFillEllipse(CGContextRef c, double cx, double cy, double rx, double ry,
                           double r_, double g, double b, double a) {
    CGRect rect = CGRectMake(cx - rx, cy - ry, rx * 2.0, ry * 2.0);
    sigFillRGB(c, r_, g, b, a);
    CGContextFillEllipseInRect(c, rect);
}

/* 未激活格统一压到 25% 不透明度；返回是否激活，方便调用方决定装饰是否绘制 */
static int sigBarActive(int i, int activeBars) {
    return i < activeBars;
}

/* ---------------- 01 霓虹能量：青蓝紫粉渐变胶囊 + 外发光 + 顶部高光 ---------------- */

static const double NEON_MAIN[4][3] = {
    {45.0/255.0, 212.0/255.0, 191.0/255.0},
    {56.0/255.0, 189.0/255.0, 248.0/255.0},
    {167.0/255.0, 139.0/255.0, 250.0/255.0},
    {244.0/255.0, 114.0/255.0, 182.0/255.0}
};
static const double NEON_LIGHT[4][3] = {
    {190.0/255.0, 250.0/255.0, 244.0/255.0},
    {200.0/255.0, 235.0/255.0, 255.0/255.0},
    {226.0/255.0, 220.0/255.0, 255.0/255.0},
    {255.0/255.0, 214.0/255.0, 236.0/255.0}
};

static void sigDrawNeon(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double x = SIG_X0 + (double)i * (SIG_BW + SIG_GAP);
        double y = sigTopY(i);
        double h = SIG_BASE - y;
        const double *main = NEON_MAIN[i];
        const double *light = NEON_LIGHT[i];

        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        /* 外发光：用同色圆角条做 shadow 源，blur 6（设计盒单位） */
        CGContextSaveGState(c);
        CGColorRef glow = CGColorCreateGenericRGB(main[0], main[1], main[2], 120.0/255.0);
        CGContextSetShadowWithColor(c, CGSizeMake(0, 0), 6.0, glow);
        CGColorRelease(glow);
        sigFillRoundRect(c, x, y, SIG_BW, h, SIG_BW * 0.5,
                         main[0], main[1], main[2], 1.0);
        CGContextRestoreGState(c);

        /* 主体：圆角裁剪后竖向渐变（与 Pillow 定稿一致：顶部饱和 main、底部浅亮 light）+ 顶部胶囊高光 */
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, SIG_BW, h, SIG_BW * 0.5);
        CGContextClip(c);
        sigVerticalGradient(c, x, y, SIG_BW, h, main, light, 1.0);
        double hw = SIG_BW * 0.56;
        double hx = x + (SIG_BW - hw) * 0.5;
        double hy = y + 3.0;
        double hh = h * 0.30;
        double hr = hw * 0.5;
        if (hr > hh * 0.5) hr = hh * 0.5; /* 矮条高光半径不超过其高度一半，与 Pillow 自动 clamp 后一致 */
        sigFillRoundRect(c, hx, hy, hw, hh, hr, 1.0, 1.0, 1.0, 95.0/255.0);
        CGContextRestoreGState(c);

        CGContextRestoreGState(c);
    }
}

/* ---------------- 02 糖果萌系：粉彩粗描边胶囊 + 高光 + 最高格笑脸 ---------------- */

static const double CANDY_COL[4][3] = {
    {255.0/255.0, 143.0/255.0, 179.0/255.0},
    {255.0/255.0, 209.0/255.0, 102.0/255.0},
    {110.0/255.0, 231.0/255.0, 183.0/255.0},
    {124.0/255.0, 196.0/255.0, 255.0/255.0}
};
#define CANDY_INK_R (43.0/255.0)
#define CANDY_INK_G (43.0/255.0)
#define CANDY_INK_B (58.0/255.0)

static void sigDrawCandy(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double x = SIG_X0 + (double)i * (SIG_BW + SIG_GAP);
        double y = sigTopY(i);
        double h = SIG_BASE - y;
        const double *col = CANDY_COL[i];

        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        /* 填充 + 粗描边（一次 FillStroke） */
        sigAddRoundRect(c, x, y, SIG_BW, h, SIG_BW * 0.5);
        sigFillRGB(c, col[0], col[1], col[2], 1.0);
        sigStrokeRGB(c, CANDY_INK_R, CANDY_INK_G, CANDY_INK_B, 1.0);
        CGContextSetLineWidth(c, 4.5);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextDrawPath(c, kCGPathFillStroke);

        /* 糖果反光：偏左上方的柔和椭圆，裁在胶囊内 */
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, SIG_BW, h, SIG_BW * 0.5);
        CGContextClip(c);
        double ew = SIG_BW * 0.36;
        double eh = fmax(5.0, h * 0.18);
        double ecx = x + SIG_BW * 0.38;
        double ecy = y + h * 0.26;
        sigFillEllipse(c, ecx, ecy, ew * 0.5, eh * 0.5, 1.0, 1.0, 1.0, 140.0/255.0);
        CGContextRestoreGState(c);

        /* 最高格（第 4 根）笑脸：两只眼睛 + 微笑弧线 */
        if (i == 3) {
            double ex = sigCenterX(3);
            double ey = y; /* = stop(3) = 10 */
            sigFillEllipse(c, ex - 4.2, ey + 34.0, 1.9, 1.9,
                           CANDY_INK_R, CANDY_INK_G, CANDY_INK_B, 1.0);
            sigFillEllipse(c, ex + 4.2, ey + 34.0, 1.9, 1.9,
                           CANDY_INK_R, CANDY_INK_G, CANDY_INK_B, 1.0);
            CGContextBeginPath(c);
            CGContextAddArc(c, ex, ey + 43.0, 5.0,
                             20.0 * M_PI / 180.0, 160.0 * M_PI / 180.0, 0);
            sigStrokeRGB(c, CANDY_INK_R, CANDY_INK_G, CANDY_INK_B, 1.0);
            CGContextSetLineWidth(c, 2.6);
            CGContextSetLineCap(c, kCGLineCapRound);
            CGContextStrokePath(c);
        }
        CGContextRestoreGState(c);
    }
}

/* ---------------- 03 爱心信号：四颗爱心递增 + 玫红渐变 + 深描边 + 高光 ---------------- */

static const double HEART_CX[4] = {16.5, 45.5, 74.5, 103.5};
static const double HEART_W[4]  = {15.0, 20.0, 25.0, 29.0};
static const double HEART_H[4]  = {17.0, 23.0, 29.0, 34.0};
static const double HEART_COL[4][3] = {
    {255.0/255.0, 183.0/255.0, 200.0/255.0},
    {255.0/255.0, 120.0/255.0, 155.0/255.0},
    {244.0/255.0,  63.0/255.0,  94.0/255.0},
    {225.0/255.0,  29.0/255.0,  72.0/255.0}
};
#define HEART_EDGE_R (159.0/255.0)
#define HEART_EDGE_G (18.0/255.0)
#define HEART_EDGE_B (57.0/255.0)

/* 用心形参数方程生成路径，映射到 (cx, base) 底部对齐、宽 w 高 h 的逻辑盒 */
static void sigAddHeartPath(CGContextRef c, double cx, double base, double w, double h) {
    const int N = 90;
    double rx[90], ry[90];
    double minX = 1e9, maxX = -1e9, minY = 1e9, maxY = -1e9;
    for (int i = 0; i < N; i++) {
        double t = 2.0 * M_PI * (double)i / (double)N;
        double s = sin(t);
        double x = 16.0 * s * s * s;
        double y = 13.0 * cos(t) - 5.0 * cos(2.0*t) - 2.0 * cos(3.0*t) - cos(4.0*t);
        rx[i] = x; ry[i] = y;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
    }
    CGMutablePathRef p = CGPathCreateMutable();
    for (int i = 0; i < N; i++) {
        double px = cx + (rx[i] - minX) / (maxX - minX) * w - w * 0.5;
        double py = base - (ry[i] - minY) / (maxY - minY) * h;
        if (i == 0) CGPathMoveToPoint(p, NULL, px, py);
        else CGPathAddLineToPoint(p, NULL, px, py);
    }
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

static void sigDrawHeart(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double cx = HEART_CX[i], w = HEART_W[i], h = HEART_H[i];
        const double *col = HEART_COL[i];

        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        sigAddHeartPath(c, cx, SIG_BASE, w, h);
        sigFillRGB(c, col[0], col[1], col[2], 1.0);
        sigStrokeRGB(c, HEART_EDGE_R, HEART_EDGE_G, HEART_EDGE_B, 1.0);
        CGContextSetLineWidth(c, 3.2);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextDrawPath(c, kCGPathFillStroke);

        /* 左上高光 */
        double hx = cx - w * 0.18;
        double hy = SIG_BASE - h * 0.72;
        sigFillEllipse(c, hx, hy, 2.4, 3.2, 1.0, 1.0, 1.0, 140.0/255.0);

        CGContextRestoreGState(c);
    }
}

/* ---------------- 04 电摩速度：荧光绿切角条 + 速度线 + 头顶闪电 ---------------- */

static const double MOTO_TOP[3] = {217.0/255.0, 249.0/255.0, 157.0/255.0};
static const double MOTO_BOT[3] = {101.0/255.0, 163.0/255.0, 13.0/255.0};
static const double MOTO_HS[4]  = {24.0, 38.0, 50.0, 60.0};
#define MOTO_INK_R (15.0/255.0)
#define MOTO_INK_G (23.0/255.0)
#define MOTO_INK_B (42.0/255.0)

/* 右上角斜切的五边形条 */
static void sigAddMotoBarPath(CGContextRef c, double x, double y, double w, double h, double cut) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, NULL, x, y);
    CGPathAddLineToPoint(p, NULL, x + w - cut, y);
    CGPathAddLineToPoint(p, NULL, x + w, y + cut);
    CGPathAddLineToPoint(p, NULL, x + w, y + h);
    CGPathAddLineToPoint(p, NULL, x, y + h);
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

/* 闪电多边形（归一化 0..1 点），映射到中心 (cx,cy)、宽 w 高 h */
static void sigAddBoltPath(CGContextRef c, double cx, double cy, double w, double h) {
    static const double pts[7][2] = {
        {0.55, 0.00}, {0.12, 0.56}, {0.42, 0.56}, {0.30, 1.00},
        {0.92, 0.38}, {0.60, 0.38}, {0.74, 0.00}
    };
    CGMutablePathRef p = CGPathCreateMutable();
    for (int i = 0; i < 7; i++) {
        double px = cx + (pts[i][0] - 0.5) * w;
        double py = cy + (pts[i][1] - 0.5) * h;
        if (i == 0) CGPathMoveToPoint(p, NULL, px, py);
        else CGPathAddLineToPoint(p, NULL, px, py);
    }
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

static void sigDrawMoto(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double x = SIG_X0 + (double)i * (SIG_BW + SIG_GAP);
        double y = SIG_BASE - MOTO_HS[i];
        double h = MOTO_HS[i];
        double cut = 7.0;

        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        /* 渐变主体（裁在切角多边形内） */
        CGContextSaveGState(c);
        sigAddMotoBarPath(c, x, y, SIG_BW, h, cut);
        CGContextClip(c);
        /* 与 Pillow 定稿一致：顶部深绿 MOTO_BOT(green_bot) → 底部浅黄绿 MOTO_TOP(green_top) */
        sigVerticalGradient(c, x, y, SIG_BW, h, MOTO_BOT, MOTO_TOP, 1.0);

        /* 速度线：矮条 1 条、高条 2 条，斜向右上，不伸出条外 */
        int lines = (h < 30.0) ? 1 : 2;
        CGContextSetLineWidth(c, 2.0);
        CGContextSetLineCap(c, kCGLineCapRound);
        sigStrokeRGB(c, 1.0, 1.0, 1.0, 110.0/255.0);
        for (int k = 0; k < lines; k++) {
            double yy = y + h * (0.34 + 0.30 * (double)k);
            CGContextBeginPath(c);
            CGContextMoveToPoint(c, x + 4.0, yy + 6.0);
            CGContextAddLineToPoint(c, x + SIG_BW - 5.0, yy);
            CGContextStrokePath(c);
        }
        CGContextRestoreGState(c);

        /* 深色描边 */
        sigAddMotoBarPath(c, x, y, SIG_BW, h, cut);
        sigStrokeRGB(c, MOTO_INK_R, MOTO_INK_G, MOTO_INK_B, 1.0);
        CGContextSetLineWidth(c, 3.0);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextStrokePath(c);

        CGContextRestoreGState(c);
    }

    /* 头顶闪电：跟随最高格激活状态，与条顶留缝 */
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    sigAddBoltPath(c, sigCenterX(3), 9.0, 14.0, 15.0);
    sigFillRGB(c, 250.0/255.0, 204.0/255.0, 21.0/255.0, 1.0);
    sigStrokeRGB(c, MOTO_INK_R, MOTO_INK_G, MOTO_INK_B, 1.0);
    CGContextSetLineWidth(c, 2.6);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextDrawPath(c, kCGPathFillStroke);
    CGContextRestoreGState(c);
}

/* ---------------- 05 像素复古：8-bit 像素柱 + 投影 + 高光 + 纹理点 ---------------- */

#define PIX_PW 18.0
static const double PIX_HS[4] = {24.0, 36.0, 48.0, 60.0};
#define PIX_DARK_R (15.0/255.0)
#define PIX_DARK_G (56.0/255.0)
#define PIX_DARK_B (15.0/255.0)
#define PIX_BODY_R (139.0/255.0)
#define PIX_BODY_G (172.0/255.0)
#define PIX_BODY_B (15.0/255.0)
#define PIX_LITE_R (188.0/255.0)
#define PIX_LITE_G (220.0/255.0)
#define PIX_LITE_B (15.0/255.0)
#define PIX_DOT_R (48.0/255.0)
#define PIX_DOT_G (98.0/255.0)
#define PIX_DOT_B (48.0/255.0)

static void sigDrawPixel(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double cx = sigCenterX(i);
        double x = cx - PIX_PW * 0.5;
        double y = SIG_BASE - PIX_HS[i];
        double h = PIX_HS[i];

        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        /* 右下投影 */
        sigFillRoundRect(c, x + 3.0, y + 3.0, PIX_PW, h, 0.0,
                         PIX_DARK_R, PIX_DARK_G, PIX_DARK_B, 1.0);

        /* 主体 + 深色描边 */
        sigAddRoundRect(c, x, y, PIX_PW, h, 0.0);
        sigFillRGB(c, PIX_BODY_R, PIX_BODY_G, PIX_BODY_B, 1.0);
        sigStrokeRGB(c, PIX_DARK_R, PIX_DARK_G, PIX_DARK_B, 1.0);
        CGContextSetLineWidth(c, 3.0);
        CGContextDrawPath(c, kCGPathFillStroke);

        /* 顶部亮条 */
        sigFillRoundRect(c, x + 2.0, y + 2.0, PIX_PW - 4.0, 4.0, 0.0,
                         PIX_LITE_R, PIX_LITE_G, PIX_LITE_B, 1.0);

        /* 左侧高光列 */
        sigFillRoundRect(c, x + 2.0, y + 8.0, 3.0, h - 10.0, 0.0,
                         PIX_LITE_R, PIX_LITE_G, PIX_LITE_B, 120.0/255.0);

        /* 像素纹理点 */
        for (double ry = y + 12.0; ry < SIG_BASE - 4.0; ry += 10.0) {
            sigFillRoundRect(c, x + 8.0, ry, 4.0, 4.0, 0.0,
                             PIX_DOT_R, PIX_DOT_G, PIX_DOT_B, 200.0/255.0);
        }

        CGContextRestoreGState(c);
    }
}

/* ==========================================================================
 * 第二~五套通用原语（多边形 / 多段水平渐变 / 贝塞尔 / 螺旋 / 采样弧）
 * 全部做 finite 与尺寸校验；弧与曲线用采样折线，避免 CTM 翻转 y 后
 * CGContextAddArc 角度方向与 Pillow 设计稿不一致。
 * ==========================================================================*/

/* 追加多边形路径（不绘制），pts 为 n 个 [x,y] */
static void sigAddPoly(CGContextRef c, const double pts[][2], int n) {
    if (!pts || n < 2) return;
    for (int k = 0; k < n; k++)
        if (!isfinite(pts[k][0]) || !isfinite(pts[k][1])) return;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int k = 0; k < n; k++) {
        if (k == 0) CGPathMoveToPoint(p, NULL, pts[k][0], pts[k][1]);
        else CGPathAddLineToPoint(p, NULL, pts[k][0], pts[k][1]);
    }
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}
static void sigFillPoly(CGContextRef c, const double pts[][2], int n,
                        double r, double g, double b, double a) {
    sigAddPoly(c, pts, n);
    sigFillRGB(c, r, g, b, a);
    CGContextFillPath(c);
}
static void sigStrokePoly(CGContextRef c, const double pts[][2], int n,
                          double r, double g, double b, double a, double lw) {
    sigAddPoly(c, pts, n);
    sigStrokeRGB(c, r, g, b, a);
    CGContextSetLineWidth(c, lw);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextStrokePath(c);
}

/* 多段水平线性渐变（chrome 金属用），stops 为 n 个 RGB，locs 为对应 0..1 位置 */
static void sigHorizontalGradient(CGContextRef c, double x, double y, double w, double h,
                                  const double stops[][3], const double *locs, int n, double alpha) {
    if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) || w <= 0.0 || h <= 0.0 || n < 2) return;
    if (n > 8) n = 8;
    CGFloat comps[32];
    CGFloat locations[8];
    for (int k = 0; k < n; k++) {
        comps[k*4+0] = stops[k][0]; comps[k*4+1] = stops[k][1];
        comps[k*4+2] = stops[k][2]; comps[k*4+3] = alpha;
        locations[k] = locs ? locs[k] : (double)k / (double)(n - 1);
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, locations, (size_t)n);
    CGColorSpaceRelease(cs);
    if (!grad) return;
    CGContextSaveGState(c);
    CGContextClipToRect(c, CGRectMake(x, y, w, h));
    CGContextDrawLinearGradient(c, grad, CGPointMake(x, y), CGPointMake(x + w, y), 0);
    CGContextRestoreGState(c);
    CGGradientRelease(grad);
}

/* 三次贝塞尔采样成折线路径（不绘制），与 Pillow signal_common.bezier 一致 */
static void sigAddBezier(CGContextRef c, double p0x, double p0y, double p1x, double p1y,
                         double p2x, double p2y, double p3x, double p3y, int n) {
    if (n < 2) n = 2;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int k = 0; k <= n; k++) {
        double t = (double)k / (double)n, u = 1.0 - t;
        double x = u*u*u*p0x + 3*u*u*t*p1x + 3*u*t*t*p2x + t*t*t*p3x;
        double y = u*u*u*p0y + 3*u*u*t*p1y + 3*u*t*t*p2y + t*t*t*p3y;
        if (k == 0) CGPathMoveToPoint(p, NULL, x, y);
        else CGPathAddLineToPoint(p, NULL, x, y);
    }
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

/* 螺旋线采样（祥云），r0 内半径 r1 外半径 */
static void sigAddSpiral(CGContextRef c, double cx, double cy, double r0, double r1,
                          double turns, int n) {
    if (n < 4) n = 22;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int k = 0; k <= n; k++) {
        double t = (double)k / (double)n;
        double a = t * turns * 2.0 * M_PI;
        double r = r0 + (r1 - r0) * t;
        double x = cx + cos(a) * r, y = cy + sin(a) * r;
        if (k == 0) CGPathMoveToPoint(p, NULL, x, y);
        else CGPathAddLineToPoint(p, NULL, x, y);
    }
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

/* 圆弧采样（PIL 角度约定：0=右，y 向下时正角顺时针），a0/a1 为角度制 */
static void sigAddArcSamples(CGContextRef c, double cx, double cy, double r,
                             double a0deg, double a1deg, int n) {
    if (r <= 0.0 || n < 4) return;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int k = 0; k <= n; k++) {
        double t = (double)k / (double)n;
        double a = (a0deg + (a1deg - a0deg) * t) * M_PI / 180.0;
        double x = cx + cos(a) * r, y = cy + sin(a) * r;
        if (k == 0) CGPathMoveToPoint(p, NULL, x, y);
        else CGPathAddLineToPoint(p, NULL, x, y);
    }
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

/* 条柱几何：第 i 根的左缘 x、顶 y、高 h（统一 SIG_HS，与第一套同源） */
static void sigBarGeom(int i, double *x, double *y, double *h) {
    if (x) *x = SIG_X0 + (double)i * (SIG_BW + SIG_GAP);
    if (y) *y = sigTopY(i);
    if (h) *h = SIG_HS[i];
}

/* ==========================================================================
 * 06 赛博脉冲：品红×青 故障错位切角 + 深紫渐变 + 速度线
 * ==========================================================================*/
static const double CYBER_MAG[3] = {255.0/255.0, 46.0/255.0, 147.0/255.0};
static const double CYBER_CYN[3] = {0.0, 229.0/255.0, 255.0/255.0};
static const double CYBER_DARK[3] = {30.0/255.0, 26.0/255.0, 52.0/255.0};
static const double CYBER_DARK2[3] = {14.0/255.0, 14.0/255.0, 30.0/255.0};

static void sigDrawCyber(CGContextRef c, int activeBars) {
    const double cut = 6.0, sh = 2.4;
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        /* 青色错位投影 */
        double shPts[5][2] = {
            {x+sh, y+sh}, {x+w-cut+sh, y+sh}, {x+w+sh, y+cut+sh},
            {x+w+sh, SIG_BASE+sh}, {x+sh, SIG_BASE+sh}
        };
        sigFillPoly(c, shPts, 5, CYBER_CYN[0], CYBER_CYN[1], CYBER_CYN[2], 150.0/255.0);

        /* 主体切角五边形 + 竖向渐变 */
        double body[5][2] = {
            {x, y}, {x+w-cut, y}, {x+w, y+cut}, {x+w, SIG_BASE}, {x, SIG_BASE}
        };
        CGContextSaveGState(c);
        sigAddPoly(c, body, 5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, CYBER_DARK, CYBER_DARK2, 1.0);
        CGContextRestoreGState(c);
        sigStrokePoly(c, body, 5, CYBER_MAG[0], CYBER_MAG[1], CYBER_MAG[2], 1.0, 3.2);

        /* 速度线 */
        int lines = (h < 30.0) ? 1 : 2;
        CGContextSetLineWidth(c, 1.6);
        CGContextSetLineCap(c, kCGLineCapRound);
        sigStrokeRGB(c, CYBER_CYN[0], CYBER_CYN[1], CYBER_CYN[2], 100.0/255.0);
        for (int k = 0; k < lines; k++) {
            double yy = y + h * (0.42 + 0.26 * (double)k);
            CGContextBeginPath(c);
            CGContextMoveToPoint(c, x + 3.5, yy);
            CGContextAddLineToPoint(c, x + w - 3.5, yy);
            CGContextStrokePath(c);
        }
        /* 顶部高光 */
        CGContextSetLineWidth(c, 1.8);
        sigStrokeRGB(c, 255.0/255.0, 190.0/255.0, 225.0/255.0, 210.0/255.0);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, x + 2.0, y + 1.6);
        CGContextAddLineToPoint(c, x + w - cut - 1.0, y + 1.6);
        CGContextStrokePath(c);

        CGContextRestoreGState(c);
    }
}

/* ==========================================================================
 * 07 赤焰流光：红橙黄火焰渐变 + 焰尖 + 内高光
 * ==========================================================================*/
static const double FLAME_RED[3] = {196.0/255.0, 34.0/255.0, 24.0/255.0};
static const double FLAME_ORG[3] = {255.0/255.0, 122.0/255.0, 24.0/255.0};
static const double FLAME_YEL[3] = {255.0/255.0, 214.0/255.0, 74.0/255.0};

static void sigDrawFlame(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w * 0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        /* 外发光 */
        CGContextSaveGState(c);
        CGColorRef glow = CGColorCreateGenericRGB(FLAME_ORG[0], FLAME_ORG[1], FLAME_ORG[2], 110.0/255.0);
        CGContextSetShadowWithColor(c, CGSizeMake(0, 0), 5.0, glow);
        CGColorRelease(glow);
        sigFillRoundRect(c, x, y, w, h, w * 0.5, FLAME_ORG[0], FLAME_ORG[1], FLAME_ORG[2], 1.0);
        CGContextRestoreGState(c);

        /* 主体黄→红竖向渐变胶囊 */
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w * 0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, FLAME_YEL, FLAME_RED, 1.0);
        CGContextRestoreGState(c);

        /* 焰尖 */
        double th = 9.0, tw = w * 0.66;
        double fl[7][2] = {
            {cx - tw*0.5, y + 2.5}, {cx - tw*0.34, y - th*0.42},
            {cx - tw*0.14, y - th*0.18}, {cx, y - th},
            {cx + tw*0.15, y - th*0.20}, {cx + tw*0.34, y - th*0.46},
            {cx + tw*0.5, y + 2.5}
        };
        sigFillPoly(c, fl, 7, FLAME_YEL[0], FLAME_YEL[1], FLAME_YEL[2], 1.0);
        sigStrokePoly(c, fl, 7, FLAME_ORG[0], FLAME_ORG[1], FLAME_ORG[2], 1.0, 2.2);

        /* 内部高光 */
        double hw = w * 0.26, hx = x + w * 0.32, hy = y + h * 0.22, hh = h * 0.36;
        sigFillRoundRect(c, hx, hy, hw, hh, hw * 0.5, 1.0, 1.0, 225.0/255.0, 120.0/255.0);

        CGContextRestoreGState(c);
    }
}

/* ==========================================================================
 * 08 冰晶棱镜：冰蓝多面切割 + 顶部棱面 + 白色棱线
 * ==========================================================================*/
static const double FROST_ICE[3] = {150.0/255.0, 224.0/255.0, 255.0/255.0};
static const double FROST_CYN[3] = {34.0/255.0, 211.0/255.0, 238.0/255.0};
static const double FROST_DEEP[3] = {12.0/255.0, 104.0/255.0, 138.0/255.0};
static const double FROST_PALE[3] = {224.0/255.0, 246.0/255.0, 255.0/255.0};

static void sigDrawFrost(CGContextRef c, int activeBars) {
    const double cut = 5.0;
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w * 0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        double body[6][2] = {
            {x, y+cut}, {x+cut, y}, {x+w-cut, y}, {x+w, y+cut},
            {x+w, SIG_BASE}, {x, SIG_BASE}
        };
        CGContextSaveGState(c);
        sigAddPoly(c, body, 6); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, FROST_ICE, FROST_CYN, 1.0);
        CGContextRestoreGState(c);

        /* 顶部棱面 */
        double top[4][2] = {
            {x+cut, y}, {x+w-cut, y}, {x+w, y+cut}, {x, y+cut}
        };
        CGContextSaveGState(c);
        sigAddPoly(c, top, 4); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, cut, FROST_PALE, FROST_ICE, 215.0/255.0);
        CGContextRestoreGState(c);

        /* 棱线 */
        CGContextSetLineCap(c, kCGLineCapRound);
        sigStrokeRGB(c, 1.0, 1.0, 1.0, 195.0/255.0);
        CGContextSetLineWidth(c, 1.8);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx, y);
        CGContextAddLineToPoint(c, x + w*0.30, y + h*0.46);
        CGContextMoveToPoint(c, cx, y);
        CGContextAddLineToPoint(c, x + w*0.70, y + h*0.46);
        CGContextStrokePath(c);
        CGContextSetLineWidth(c, 1.4);
        sigStrokeRGB(c, 1.0, 1.0, 1.0, 120.0/255.0);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx, y + h*0.12);
        CGContextAddLineToPoint(c, cx, SIG_BASE - 2.0);
        CGContextStrokePath(c);
        CGContextSetLineWidth(c, 1.8);
        sigStrokeRGB(c, 1.0, 1.0, 1.0, 110.0/255.0);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, x + 3.2, y + cut + 2.0);
        CGContextAddLineToPoint(c, x + 3.2, SIG_BASE - 3.0);
        CGContextStrokePath(c);

        sigStrokePoly(c, body, 6, FROST_DEEP[0], FROST_DEEP[1], FROST_DEEP[2], 1.0, 2.6);
        CGContextRestoreGState(c);
    }
}

/* ==========================================================================
 * 09 曜银金属：五段水平金属渐变 + 顶高光 + 底暗部 + 深描边
 * ==========================================================================*/
static const double CHROME_STOPS[5][3] = {
    {48.0/255.0, 48.0/255.0, 56.0/255.0},
    {148.0/255.0, 148.0/255.0, 160.0/255.0},
    {240.0/255.0, 240.0/255.0, 246.0/255.0},
    {138.0/255.0, 138.0/255.0, 150.0/255.0},
    {44.0/255.0, 44.0/255.0, 52.0/255.0}
};
static const double CHROME_LOCS[5] = {0.0, 0.26, 0.5, 0.74, 1.0};

static void sigDrawChrome(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigHorizontalGradient(c, x, y, w, h, CHROME_STOPS, CHROME_LOCS, 5, 1.0);
        CGContextRestoreGState(c);

        /* 顶部高光 */
        sigFillRoundRect(c, x + w*0.20, y + h*0.10, w*0.60, h*0.17, w*0.30,
                         1.0, 1.0, 1.0, 150.0/255.0);
        /* 底部暗部 */
        double bh = h*0.12;
        sigFillRoundRect(c, x + w*0.14, SIG_BASE - bh - 1.0, w*0.72, bh, w*0.28,
                         0.0, 0.0, 0.0, 70.0/255.0);
        /* 描边 */
        sigAddRoundRect(c, x, y, w, h, w*0.5);
        sigStrokeRGB(c, 26.0/255.0, 26.0/255.0, 32.0/255.0, 1.0);
        CGContextSetLineWidth(c, 3.0);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextStrokePath(c);

        CGContextRestoreGState(c);
    }
}

/* ==========================================================================
 * 10 星空极光：深紫夜空 + 极光带 + 星点 + 顶部四角星
 * ==========================================================================*/
static const double STELLAR_TOP[3] = {58.0/255.0, 54.0/255.0, 132.0/255.0};
static const double STELLAR_BOT[3] = {20.0/255.0, 18.0/255.0, 52.0/255.0};
static const double STELLAR_A1[3] = {52.0/255.0, 211.0/255.0, 153.0/255.0};
static const double STELLAR_A2[3] = {167.0/255.0, 139.0/255.0, 250.0/255.0};
static const double STELLAR_EDGE[3] = {156.0/255.0, 138.0/255.0, 235.0/255.0};

static void sigDrawStellar(CGContextRef c, int activeBars) {
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);

        /* 外发光 */
        CGContextSaveGState(c);
        CGColorRef glow = CGColorCreateGenericRGB(120.0/255.0, 100.0/255.0, 220.0/255.0, 90.0/255.0);
        CGContextSetShadowWithColor(c, CGSizeMake(0, 0), 5.0, glow);
        CGColorRelease(glow);
        sigFillRoundRect(c, x, y, w, h, w*0.5, STELLAR_TOP[0], STELLAR_TOP[1], STELLAR_TOP[2], 1.0);
        CGContextRestoreGState(c);

        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, STELLAR_TOP, STELLAR_BOT, 1.0);

        /* 极光带 */
        double band[4][2] = {
            {x+1.5, y+h*0.58}, {x+w-1.5, y+h*0.30},
            {x+w-1.5, y+h*0.50}, {x+1.5, y+h*0.80}
        };
        sigAddPoly(c, band, 4); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, STELLAR_A1, STELLAR_A2, 165.0/255.0);
        CGContextRestoreGState(c);

        /* 星点 */
        double stars[3][3] = {
            {x+w*0.34, y+h*0.24, 1.7}, {x+w*0.66, y+h*0.42, 1.3}, {x+w*0.52, y+h*0.72, 1.2}
        };
        for (int k = 0; k < 3; k++)
            sigFillEllipse(c, stars[k][0], stars[k][1], stars[k][2], stars[k][2],
                           1.0, 1.0, 1.0, 235.0/255.0);

        /* 描边 */
        sigAddRoundRect(c, x, y, w, h, w*0.5);
        sigStrokeRGB(c, STELLAR_EDGE[0], STELLAR_EDGE[1], STELLAR_EDGE[2], 1.0);
        CGContextSetLineWidth(c, 2.6);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextStrokePath(c);

        CGContextRestoreGState(c);
    }

    /* 最高格上方四角星，跟随第 4 格激活 */
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    double cx = sigCenterX(3), ty = sigTopY(3) - 3.0;
    double star[8][2] = {
        {cx, ty-5}, {cx+1.6, ty-1.6}, {cx+5, ty}, {cx+1.6, ty+1.6},
        {cx, ty+5}, {cx-1.6, ty+1.6}, {cx-5, ty}, {cx-1.6, ty-1.6}
    };
    sigFillPoly(c, star, 8, 255.0/255.0, 244.0/255.0, 180.0/255.0, 1.0);
    CGContextRestoreGState(c);
}

static void sigDrawSet2(CGContextRef c, int style, int activeBars) {
    switch (style) {
        case 5:  sigDrawCyber(c, activeBars); break;
        case 6:  sigDrawFlame(c, activeBars); break;
        case 7:  sigDrawFrost(c, activeBars); break;
        case 8:  sigDrawChrome(c, activeBars); break;
        default: sigDrawStellar(c, activeBars); break;
    }
}

/* 第二套副卡点（双卡副卡 host / 组合预览下半部）。外层已 SetAlpha。 */
static void sigDrawDotSet2(CGContextRef c, int style, int i,
                           double cx, double top, double d, int active) {
    (void)i; (void)active;
    double x = cx - d * 0.5, y = top;
    if (style == 5) {
        /* 赛博：错位青影 + 切角深紫块 + 品红描边 */
        double cut = d * 0.26, sh = d * 0.12;
        double sp[5][2] = {
            {x+sh, y+sh}, {x+d-cut+sh, y+sh}, {x+d+sh, y+cut+sh},
            {x+d+sh, y+d+sh}, {x+sh, y+d+sh}
        };
        sigFillPoly(c, sp, 5, CYBER_CYN[0], CYBER_CYN[1], CYBER_CYN[2], 150.0/255.0);
        double body[5][2] = {
            {x, y}, {x+d-cut, y}, {x+d, y+cut}, {x+d, y+d}, {x, y+d}
        };
        CGContextSaveGState(c);
        sigAddPoly(c, body, 5); CGContextClip(c);
        sigVerticalGradient(c, x, y, d, d, CYBER_DARK, CYBER_DARK2, 1.0);
        CGContextRestoreGState(c);
        sigStrokePoly(c, body, 5, CYBER_MAG[0], CYBER_MAG[1], CYBER_MAG[2], 1.0, d*0.14);
    } else if (style == 6) {
        /* 赤焰：黄红渐变圆角块 + 橙描边 + 高光 */
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, d, d, d*0.30); CGContextClip(c);
        sigVerticalGradient(c, x, y, d, d, FLAME_YEL, FLAME_RED, 1.0);
        CGContextRestoreGState(c);
        sigAddRoundRect(c, x, y, d, d, d*0.30);
        sigStrokeRGB(c, FLAME_ORG[0], FLAME_ORG[1], FLAME_ORG[2], 1.0);
        CGContextSetLineWidth(c, d*0.14); CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextStrokePath(c);
        sigFillEllipse(c, cx - d*0.09, y + d*0.29, d*0.11, d*0.11, 1.0, 1.0, 225.0/255.0, 150.0/255.0);
    } else if (style == 7) {
        /* 冰晶：六边形冰蓝块 + 深蓝描边 + 棱线 */
        double cut = d * 0.22;
        double body[6][2] = {
            {x, y+cut}, {x+cut, y}, {x+d-cut, y}, {x+d, y+cut}, {x+d, y+d}, {x, y+d}
        };
        CGContextSaveGState(c);
        sigAddPoly(c, body, 6); CGContextClip(c);
        sigVerticalGradient(c, x, y, d, d, FROST_ICE, FROST_CYN, 1.0);
        CGContextRestoreGState(c);
        sigStrokePoly(c, body, 6, FROST_DEEP[0], FROST_DEEP[1], FROST_DEEP[2], 1.0, d*0.14);
        CGContextSetLineWidth(c, d*0.10); CGContextSetLineCap(c, kCGLineCapRound);
        sigStrokeRGB(c, 1.0, 1.0, 1.0, 200.0/255.0);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx, y);
        CGContextAddLineToPoint(c, x + d*0.30, y + d*0.55);
        CGContextStrokePath(c);
    } else if (style == 8) {
        /* 曜银：水平金属渐变 + 深描边 + 顶高光 */
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, d, d, d*0.30); CGContextClip(c);
        sigHorizontalGradient(c, x, y, d, d, CHROME_STOPS, CHROME_LOCS, 5, 1.0);
        CGContextRestoreGState(c);
        sigAddRoundRect(c, x, y, d, d, d*0.30);
        sigStrokeRGB(c, 26.0/255.0, 26.0/255.0, 32.0/255.0, 1.0);
        CGContextSetLineWidth(c, d*0.14); CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextStrokePath(c);
        sigFillRoundRect(c, x + d*0.22, y + d*0.16, d*0.56, d*0.18, d*0.12,
                         1.0, 1.0, 1.0, 150.0/255.0);
    } else {
        /* 星空：深紫渐变 + 极光带 + 紫描边 + 星点 */
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, d, d, d*0.30); CGContextClip(c);
        sigVerticalGradient(c, x, y, d, d, STELLAR_TOP, STELLAR_BOT, 1.0);
        double band[4][2] = {
            {x+d*0.12, y+d*0.62}, {x+d*0.88, y+d*0.34},
            {x+d*0.88, y+d*0.52}, {x+d*0.12, y+d*0.80}
        };
        sigAddPoly(c, band, 4); CGContextClip(c);
        sigVerticalGradient(c, x, y, d, d, STELLAR_A1, STELLAR_A2, 170.0/255.0);
        CGContextRestoreGState(c);
        sigAddRoundRect(c, x, y, d, d, d*0.30);
        sigStrokeRGB(c, STELLAR_EDGE[0], STELLAR_EDGE[1], STELLAR_EDGE[2], 1.0);
        CGContextSetLineWidth(c, d*0.14); CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextStrokePath(c);
        sigFillEllipse(c, cx, y + d*0.30, d*0.10, d*0.10, 1.0, 1.0, 1.0, 235.0/255.0);
    }
}

/* ==========================================================================
 * 第三套 · 国潮东方（10-14）：朱砂祥云 / 青花缠枝 / 鎏金回纹 / 水墨远山 / 敦煌飞天
 * ==========================================================================*/
static const double GUO_GOLD[3] = {232.0/255.0, 196.0/255.0, 96.0/255.0};

/* 祥云：螺旋 + 底部横线 */
static void sigCloud(CGContextRef c, double cx, double cy, double r,
                      double cr, double cg, double cb, double a, double lw) {
    sigAddSpiral(c, cx, cy, r, r * 0.22, 1.25, 26);
    sigStrokeRGB(c, cr, cg, cb, a);
    CGContextSetLineWidth(c, lw);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextStrokePath(c);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, cx - r * 1.15, cy + r * 0.95);
    CGContextAddLineToPoint(c, cx + r * 1.15, cy + r * 0.95);
    CGContextStrokePath(c);
}
/* 回字纹：外方框 + 内方框 */
static void sigHui(CGContextRef c, double cx, double cy, double s,
                    double cr, double cg, double cb, double a, double lw) {
    double h = s * 0.5;
    sigAddRoundRect(c, cx - h, cy - h, s, s, 0.0);
    sigStrokeRGB(c, cr, cg, cb, a);
    CGContextSetLineWidth(c, lw); CGContextSetLineJoin(c, kCGLineJoinMiter);
    CGContextStrokePath(c);
    double h2 = s * 0.22;
    sigAddRoundRect(c, cx - h2, cy - h2, s * 0.44, s * 0.44, 0.0);
    CGContextSetLineWidth(c, lw > 1.0 ? lw - 1.0 : 1.0);
    CGContextStrokePath(c);
}
/* 远山多边形（base 为山底 y，h 为山高） */
static void sigMountain(CGContextRef c, double cx, double base, double w, double h,
                        double cr, double cg, double cb, double a) {
    double pts[6][2] = {
        {cx - w*0.5, base}, {cx - w*0.28, base - h*0.62}, {cx - w*0.08, base - h*0.30},
        {cx + w*0.12, base - h}, {cx + w*0.34, base - h*0.42}, {cx + w*0.5, base}
    };
    sigFillPoly(c, pts, 6, cr, cg, cb, a);
}
/* 五瓣莲花 + 中心圆 */
static void sigLotus(CGContextRef c, double cx, double cy, double s,
                      double pr, double pg, double pb, double pa,
                      double cr, double cg, double cb, double ca) {
    for (int k = 0; k < 5; k++) {
        double ang = -M_PI/2.0 + (double)(k - 2) * 0.52;
        double px = cx + cos(ang) * s * 0.40;
        double py = cy + sin(ang) * s * 0.40;
        sigFillEllipse(c, px, py, s * 0.24, s * 0.36, pr, pg, pb, pa);
    }
    sigFillEllipse(c, cx, cy, s * 0.18, s * 0.18, cr, cg, cb, ca);
}
/* 胶囊描边 */
static void sigFrameCapsule(CGContextRef c, double x, double y, double w, double h,
                            double cr, double cg, double cb, double a, double lw) {
    sigAddRoundRect(c, x, y, w, h, w * 0.5);
    sigStrokeRGB(c, cr, cg, cb, a);
    CGContextSetLineWidth(c, lw);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextStrokePath(c);
}

/* 10 朱砂祥云 */
static void sigDrawZhusha(CGContextRef c, int activeBars) {
    static const double top[3] = {214.0/255.0, 52.0/255.0, 46.0/255.0};
    static const double bot[3] = {138.0/255.0, 22.0/255.0, 26.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w * 0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigFrameCapsule(c, x, y, w, h, GUO_GOLD[0], GUO_GOLD[1], GUO_GOLD[2], 1.0, 2.8);
        int clouds = (i >= 2) ? 2 : 1;
        for (int k = 0; k < clouds; k++)
            sigCloud(c, cx, y + h * (0.38 + 0.30 * (double)k), 3.4,
                     GUO_GOLD[0], GUO_GOLD[1], GUO_GOLD[2], 235.0/255.0, 1.8);
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    sigCloud(c, sigCenterX(3), sigTopY(3) - 4.0, 4.2,
             GUO_GOLD[0], GUO_GOLD[1], GUO_GOLD[2], 1.0, 2.0);
    CGContextRestoreGState(c);
}

/* 11 青花缠枝 */
static void sigDrawQinghua(CGContextRef c, int activeBars) {
    static const double top[3] = {246.0/255.0, 251.0/255.0, 253.0/255.0};
    static const double bot[3] = {204.0/255.0, 227.0/255.0, 238.0/255.0};
    static const double blue[3] = {28.0/255.0, 78.0/255.0, 158.0/255.0};
    static const double leaf[3] = {70.0/255.0, 130.0/255.0, 190.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w * 0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigFrameCapsule(c, x, y, w, h, blue[0], blue[1], blue[2], 1.0, 2.8);
        /* 缠枝贝塞尔 */
        sigAddBezier(c, cx-2, y+h*0.86, cx+6, y+h*0.62, cx-6, y+h*0.38, cx+2, y+h*0.14, 20);
        sigStrokeRGB(c, blue[0], blue[1], blue[2], 220.0/255.0);
        CGContextSetLineWidth(c, 1.8); CGContextSetLineCap(c, kCGLineCapRound);
        CGContextStrokePath(c);
        sigFillEllipse(c, cx-4, y+h*0.60, 2.2, 1.4, leaf[0], leaf[1], leaf[2], 230.0/255.0);
        sigFillEllipse(c, cx+4, y+h*0.40, 2.2, 1.4, leaf[0], leaf[1], leaf[2], 230.0/255.0);
        sigFillEllipse(c, cx, y+h*0.20, 1.2, 1.2, blue[0], blue[1], blue[2], 1.0);
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    sigLotus(c, sigCenterX(3), sigTopY(3) - 3.0, 5.0,
             120.0/255.0, 170.0/255.0, 220.0/255.0, 1.0,
             GUO_GOLD[0], GUO_GOLD[1], GUO_GOLD[2], 1.0);
    CGContextRestoreGState(c);
}

/* 12 鎏金回纹 */
static void sigDrawLiujin(CGContextRef c, int activeBars) {
    static const double top[3] = {255.0/255.0, 226.0/255.0, 146.0/255.0};
    static const double bot[3] = {172.0/255.0, 120.0/255.0, 34.0/255.0};
    static const double dark[3] = {58.0/255.0, 38.0/255.0, 20.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w * 0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigFrameCapsule(c, x, y, w, h, dark[0], dark[1], dark[2], 1.0, 2.8);
        int huiN = (h >= 40.0) ? 2 : 1;
        for (int k = 0; k < huiN; k++)
            sigHui(c, cx, y + h * (0.34 + 0.34 * (double)k), 8.0,
                   dark[0], dark[1], dark[2], 235.0/255.0, 1.7);
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    sigHui(c, sigCenterX(3), sigTopY(3) - 4.0, 7.0,
           dark[0], dark[1], dark[2], 1.0, 1.8);
    CGContextRestoreGState(c);
}

/* 13 水墨远山 */
static void sigDrawShuimo(CGContextRef c, int activeBars) {
    static const double top[3] = {212.0/255.0, 212.0/255.0, 220.0/255.0};
    static const double bot[3] = {112.0/255.0, 112.0/255.0, 122.0/255.0};
    static const double ink[3] = {44.0/255.0, 44.0/255.0, 52.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w * 0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigMountain(c, cx, y + h*0.42, w*0.92, h*0.34, ink[0], ink[1], ink[2], 235.0/255.0);
        CGContextSetLineWidth(c, 1.4); CGContextSetLineCap(c, kCGLineCapRound);
        sigStrokeRGB(c, 1.0, 1.0, 1.0, 90.0/255.0);
        for (int k = 0; k < 2; k++) {
            double yy = y + h * (0.64 + 0.16 * (double)k);
            CGContextBeginPath(c);
            CGContextMoveToPoint(c, x + 3.5, yy);
            CGContextAddLineToPoint(c, x + w - 3.5, yy + 1.5);
            CGContextStrokePath(c);
        }
        sigFrameCapsule(c, x, y, w, h, 28.0/255.0, 28.0/255.0, 34.0/255.0, 1.0, 2.6);
        CGContextRestoreGState(c);
    }
}

/* 14 敦煌飞天 */
static void sigDrawDunhuang(CGContextRef c, int activeBars) {
    static const double top[3] = {52.0/255.0, 120.0/255.0, 158.0/255.0};
    static const double bot[3] = {28.0/255.0, 78.0/255.0, 118.0/255.0};
    static const double ochre[3] = {202.0/255.0, 98.0/255.0, 56.0/255.0};
    static const double green[3] = {96.0/255.0, 158.0/255.0, 116.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w * 0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        /* 赭石主飘带 */
        sigAddBezier(c, cx-3, y+h*0.88, cx+7, y+h*0.66, cx-7, y+h*0.40, cx+3, y+h*0.12, 22);
        sigStrokeRGB(c, ochre[0], ochre[1], ochre[2], 240.0/255.0);
        CGContextSetLineWidth(c, 3.0); CGContextSetLineCap(c, kCGLineCapRound);
        CGContextStrokePath(c);
        /* 金色细飘带 */
        sigAddBezier(c, cx+3, y+h*0.86, cx-5, y+h*0.64, cx+6, y+h*0.42, cx-2, y+h*0.16, 22);
        sigStrokeRGB(c, GUO_GOLD[0], GUO_GOLD[1], GUO_GOLD[2], 220.0/255.0);
        CGContextSetLineWidth(c, 1.4);
        CGContextStrokePath(c);
        sigFrameCapsule(c, x, y, w, h, GUO_GOLD[0], GUO_GOLD[1], GUO_GOLD[2], 1.0, 2.6);
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    sigLotus(c, sigCenterX(3), sigTopY(3) - 3.0, 5.2,
             green[0], green[1], green[2], 1.0,
             GUO_GOLD[0], GUO_GOLD[1], GUO_GOLD[2], 1.0);
    CGContextRestoreGState(c);
}

static void sigDrawSet3(CGContextRef c, int style, int activeBars) {
    switch (style) {
        case 10: sigDrawZhusha(c, activeBars); break;
        case 11: sigDrawQinghua(c, activeBars); break;
        case 12: sigDrawLiujin(c, activeBars); break;
        case 13: sigDrawShuimo(c, activeBars); break;
        default: sigDrawDunhuang(c, activeBars); break;
    }
}

/* 第三套副卡点。外层已 SetAlpha。 */
static void sigDrawDotSet3(CGContextRef c, int style, int i,
                           double cx, double top, double d, int active) {
    (void)i; (void)active;
    double x = cx - d * 0.5, y = top;
    if (style == 10) {
        static const double t[3]={214.0/255.0,52.0/255.0,46.0/255.0};
        static const double b[3]={138.0/255.0,22.0/255.0,26.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,GUO_GOLD[0],GUO_GOLD[1],GUO_GOLD[2],1.0);
        CGContextSetLineWidth(c,d*0.14); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
        sigCloud(c,cx,top+d*0.52,d*0.20,GUO_GOLD[0],GUO_GOLD[1],GUO_GOLD[2],1.0,d*0.10);
    } else if (style == 11) {
        static const double t[3]={246.0/255.0,251.0/255.0,253.0/255.0};
        static const double b[3]={204.0/255.0,227.0/255.0,238.0/255.0};
        static const double bl[3]={28.0/255.0,78.0/255.0,158.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigAddBezier(c,cx-d*0.12,top+d*0.78,cx+d*0.22,top+d*0.60,
                     cx-d*0.22,top+d*0.40,cx+d*0.12,top+d*0.22,16);
        sigStrokeRGB(c,bl[0],bl[1],bl[2],230.0/255.0);
        CGContextSetLineWidth(c,d*0.10); CGContextSetLineCap(c,kCGLineCapRound); CGContextStrokePath(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,bl[0],bl[1],bl[2],1.0);
        CGContextSetLineWidth(c,d*0.14); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    } else if (style == 12) {
        static const double t[3]={255.0/255.0,226.0/255.0,146.0/255.0};
        static const double b[3]={172.0/255.0,120.0/255.0,34.0/255.0};
        static const double dk[3]={58.0/255.0,38.0/255.0,20.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,dk[0],dk[1],dk[2],1.0);
        CGContextSetLineWidth(c,d*0.14); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
        sigHui(c,cx,top+d*0.5,d*0.52,dk[0],dk[1],dk[2],240.0/255.0,d*0.10);
    } else if (style == 13) {
        static const double t[3]={212.0/255.0,212.0/255.0,220.0/255.0};
        static const double b[3]={112.0/255.0,112.0/255.0,122.0/255.0};
        static const double ink[3]={44.0/255.0,44.0/255.0,52.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigMountain(c,cx,top+d*0.74,d*0.72,d*0.42,ink[0],ink[1],ink[2],240.0/255.0);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,28.0/255.0,28.0/255.0,34.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.14); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    } else {
        static const double t[3]={52.0/255.0,120.0/255.0,158.0/255.0};
        static const double b[3]={28.0/255.0,78.0/255.0,118.0/255.0};
        static const double oc[3]={202.0/255.0,98.0/255.0,56.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigAddBezier(c,cx-d*0.14,top+d*0.80,cx+d*0.24,top+d*0.62,
                     cx-d*0.24,top+d*0.38,cx+d*0.14,top+d*0.20,16);
        sigStrokeRGB(c,oc[0],oc[1],oc[2],245.0/255.0);
        CGContextSetLineWidth(c,d*0.16); CGContextSetLineCap(c,kCGLineCapRound); CGContextStrokePath(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,GUO_GOLD[0],GUO_GOLD[1],GUO_GOLD[2],1.0);
        CGContextSetLineWidth(c,d*0.14); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    }
}

/* ==========================================================================
 * 第四套 · 自然森系（15-19）：森林叶脉 / 海浪波纹 / 落日余晖 / 樱花纷飞 / 薄荷气泡
 * ==========================================================================*/

/* 叶形路径（叶尖在 y-2，叶底到 base） */
static void sigAddLeafPath(CGContextRef c, double cx, double y, double w, double h, double base) {
    double pts[7][2] = {
        {cx, y - 2.0}, {cx + w*0.42, y + h*0.16}, {cx + w*0.50, y + h*0.55},
        {cx + w*0.40, base}, {cx - w*0.40, base},
        {cx - w*0.50, y + h*0.55}, {cx - w*0.42, y + h*0.16}
    };
    sigAddPoly(c, pts, 7);
}
/* 波浪顶 + 底部闭合路径，amp 浪高、peaks 波峰数 */
static void sigAddWavePath(CGContextRef c, double x, double y, double w,
                           double base, double amp, double peaks) {
    const int N = 26;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int k = 0; k <= N; k++) {
        double t = (double)k / (double)N;
        double yy = y + amp * (sin(t * peaks * 2.0 * M_PI - M_PI/2.0) + 1.0);
        double xx = x + w * t;
        if (k == 0) CGPathMoveToPoint(p, NULL, xx, yy);
        else CGPathAddLineToPoint(p, NULL, xx, yy);
    }
    CGPathAddLineToPoint(p, NULL, x + w, base);
    CGPathAddLineToPoint(p, NULL, x, base);
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}
/* 五瓣樱花 + 花心 */
static void sigSakura(CGContextRef c, double cx, double cy, double s,
                      double pr, double pg, double pb,
                      double cr, double cg, double cb) {
    for (int k = 0; k < 5; k++) {
        double ang = -M_PI/2.0 + (double)k * 2.0 * M_PI / 5.0;
        double px = cx + cos(ang) * s * 0.42;
        double py = cy + sin(ang) * s * 0.42;
        sigFillEllipse(c, px, py, s*0.27, s*0.27, pr, pg, pb, 1.0);
    }
    sigFillEllipse(c, cx, cy, s*0.16, s*0.16, cr, cg, cb, 1.0);
}
/* 透明气泡：白环 + 左上高光 */
static void sigBubble(CGContextRef c, double cx, double cy, double r) {
    if (r <= 0.0) return;
    double lw = fmin(1.6, fmax(1.0, r * 0.6));
    CGContextSaveGState(c);
    CGContextSetLineWidth(c, lw);
    sigStrokeRGB(c, 1.0, 1.0, 1.0, 215.0/255.0);
    CGContextStrokeEllipseInRect(c, CGRectMake(cx - r, cy - r, 2*r, 2*r));
    CGContextRestoreGState(c);
    sigFillEllipse(c, cx - r*0.28, cy - r*0.38, r*0.20, r*0.20, 1.0, 1.0, 1.0, 205.0/255.0);
}

/* 15 森林叶脉 */
static void sigDrawLeaf(CGContextRef c, int activeBars) {
    static const double top[3]={156.0/255.0,226.0/255.0,122.0/255.0};
    static const double bot[3]={30.0/255.0,116.0/255.0,62.0/255.0};
    static const double edge[3]={18.0/255.0,74.0/255.0,42.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddLeafPath(c, cx, y, w, h, SIG_BASE); CGContextClip(c);
        sigVerticalGradient(c, x, y - 2.0, w, h + 2.0, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigAddLeafPath(c, cx, y, w, h, SIG_BASE);
        sigStrokeRGB(c, edge[0], edge[1], edge[2], 1.0);
        CGContextSetLineWidth(c, 2.6); CGContextSetLineJoin(c, kCGLineJoinRound); CGContextStrokePath(c);
        /* 主叶脉 */
        CGContextSetLineWidth(c, 1.6); CGContextSetLineCap(c, kCGLineCapRound);
        sigStrokeRGB(c, 226.0/255.0, 250.0/255.0, 214.0/255.0, 200.0/255.0);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx, y + 2.0);
        CGContextAddLineToPoint(c, cx, SIG_BASE - 2.0);
        CGContextStrokePath(c);
        /* 侧脉 */
        CGContextSetLineWidth(c, 1.3);
        sigStrokeRGB(c, 226.0/255.0, 250.0/255.0, 214.0/255.0, 170.0/255.0);
        for (int k = 0; k < 2; k++) {
            double yy = y + h * (0.34 + 0.24 * (double)k);
            CGContextBeginPath(c);
            CGContextMoveToPoint(c, cx, yy);
            CGContextAddLineToPoint(c, cx - w*0.30, yy + h*0.12);
            CGContextMoveToPoint(c, cx, yy);
            CGContextAddLineToPoint(c, cx + w*0.30, yy + h*0.12);
            CGContextStrokePath(c);
        }
        CGContextRestoreGState(c);
    }
}

/* 16 海浪波纹 */
static void sigDrawWave(CGContextRef c, int activeBars) {
    static const double top[3]={132.0/255.0,224.0/255.0,238.0/255.0};
    static const double bot[3]={22.0/255.0,100.0/255.0,172.0/255.0};
    static const double edge[3]={14.0/255.0,66.0/255.0,126.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddWavePath(c, x, y, w, SIG_BASE, 3.0, 1.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, SIG_BASE - y, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigAddWavePath(c, x, y, w, SIG_BASE, 3.0, 1.5);
        sigStrokeRGB(c, edge[0], edge[1], edge[2], 1.0);
        CGContextSetLineWidth(c, 2.6); CGContextSetLineJoin(c, kCGLineJoinRound); CGContextStrokePath(c);
        /* 波纹线 */
        CGContextSetLineWidth(c, 1.6); CGContextSetLineCap(c, kCGLineCapRound);
        sigStrokeRGB(c, 1.0, 1.0, 1.0, 185.0/255.0);
        for (int k = 0; k < 2; k++) {
            double yy = y + h * (0.42 + 0.24 * (double)k);
            CGContextBeginPath(c);
            for (int t = 0; t <= 16; t++) {
                double tt = (double)t / 16.0;
                double xx = x + 3.0 + (w - 6.0) * tt;
                double yyy = yy + 1.6 * sin(tt * 2.0 * M_PI);
                if (t == 0) CGContextMoveToPoint(c, xx, yyy);
                else CGContextAddLineToPoint(c, xx, yyy);
            }
            CGContextStrokePath(c);
        }
        sigBubble(c, cx + w*0.18, y + h*0.24, 2.0);
        CGContextRestoreGState(c);
    }
}

/* 17 落日余晖 */
static void sigDrawSunset(CGContextRef c, int activeBars) {
    static const double top[3]={255.0/255.0,208.0/255.0,98.0/255.0};
    static const double bot[3]={172.0/255.0,84.0/255.0,168.0/255.0};
    static const double edge[3]={88.0/255.0,38.0/255.0,108.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        /* 落日 */
        double sy = y + h*0.34, sr = w*0.34;
        sigFillEllipse(c, cx, sy, sr, sr, 255.0/255.0, 238.0/255.0, 176.0/255.0, 1.0);
        /* 云带 */
        sigFillRoundRect(c, x+1.5, y+h*0.30-1.6, w-3.0, 3.2, 1.6,
                         255.0/255.0, 140.0/255.0, 120.0/255.0, 170.0/255.0);
        sigFillRoundRect(c, x+1.5, y+h*0.46-1.6, w-3.0, 3.2, 1.6,
                         150.0/255.0, 80.0/255.0, 160.0/255.0, 150.0/255.0);
        sigFrameCapsule(c, x, y, w, h, edge[0], edge[1], edge[2], 1.0, 2.6);
        CGContextRestoreGState(c);
    }
}

/* 18 樱花纷飞 */
static void sigDrawSakura(CGContextRef c, int activeBars) {
    static const double top[3]={255.0/255.0,216.0/255.0,230.0/255.0};
    static const double bot[3]={236.0/255.0,124.0/255.0,166.0/255.0};
    static const double edge[3]={188.0/255.0,66.0/255.0,118.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigSakura(c, cx, y + h*0.40, 4.2,
                  255.0/255.0, 168.0/255.0, 200.0/255.0,
                  255.0/255.0, 224.0/255.0, 120.0/255.0);
        for (int k = 0; k < 2; k++) {
            double px = cx + (k == 0 ? -1.0 : 1.0) * w*0.26;
            double py = y + h * (0.66 + 0.14 * (double)k);
            sigFillEllipse(c, px, py, 1.6, 1.0, 255.0/255.0, 190.0/255.0, 214.0/255.0, 230.0/255.0);
        }
        sigFrameCapsule(c, x, y, w, h, edge[0], edge[1], edge[2], 1.0, 2.6);
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    sigSakura(c, sigCenterX(3), sigTopY(3) - 3.0, 5.0,
              255.0/255.0, 168.0/255.0, 200.0/255.0,
              255.0/255.0, 224.0/255.0, 120.0/255.0);
    CGContextRestoreGState(c);
}

/* 19 薄荷气泡 */
static void sigDrawMint(CGContextRef c, int activeBars) {
    static const double top[3]={202.0/255.0,250.0/255.0,232.0/255.0};
    static const double bot[3]={72.0/255.0,204.0/255.0,176.0/255.0};
    static const double edge[3]={18.0/255.0,128.0/255.0,108.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        sigBubble(c, cx - w*0.14, y + h*0.34, 2.6);
        sigBubble(c, cx + w*0.16, y + h*0.62, 1.9);
        sigFrameCapsule(c, x, y, w, h, edge[0], edge[1], edge[2], 1.0, 2.6);
        CGContextRestoreGState(c);
    }
    CGContextSaveGState(c);
    CGContextSetAlpha(c, activeBars >= 4 ? 1.0 : 0.25);
    sigBubble(c, sigCenterX(3), sigTopY(3) - 3.0, 3.4);
    CGContextRestoreGState(c);
}

static void sigDrawSet4(CGContextRef c, int style, int activeBars) {
    switch (style) {
        case 15: sigDrawLeaf(c, activeBars); break;
        case 16: sigDrawWave(c, activeBars); break;
        case 17: sigDrawSunset(c, activeBars); break;
        case 18: sigDrawSakura(c, activeBars); break;
        default: sigDrawMint(c, activeBars); break;
    }
}

/* 第四套副卡点。外层已 SetAlpha。 */
static void sigDrawDotSet4(CGContextRef c, int style, int i,
                           double cx, double top, double d, int active) {
    (void)i; (void)active;
    double x = cx - d * 0.5, y = top;
    if (style == 15) {
        static const double t[3]={156.0/255.0,226.0/255.0,122.0/255.0};
        static const double b[3]={30.0/255.0,116.0/255.0,62.0/255.0};
        double ly = top + d*0.12, lh = d*0.78;
        CGContextSaveGState(c);
        sigAddLeafPath(c, cx, ly, d*0.86, lh, top + d); CGContextClip(c);
        sigVerticalGradient(c, x, ly, d, lh + 2.0, t, b, 1.0);
        CGContextRestoreGState(c);
        sigAddLeafPath(c, cx, ly, d*0.86, lh, top + d);
        sigStrokeRGB(c, 18.0/255.0,74.0/255.0,42.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.13); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
        CGContextSetLineWidth(c,d*0.09); CGContextSetLineCap(c,kCGLineCapRound);
        sigStrokeRGB(c,226.0/255.0,250.0/255.0,214.0/255.0,210.0/255.0);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c,cx,top+d*0.18);
        CGContextAddLineToPoint(c,cx,top+d*0.92);
        CGContextStrokePath(c);
    } else if (style == 16) {
        static const double t[3]={132.0/255.0,224.0/255.0,238.0/255.0};
        static const double b[3]={22.0/255.0,100.0/255.0,172.0/255.0};
        CGContextSaveGState(c);
        sigAddWavePath(c, x, top+d*0.10, d, top+d, d*0.14, 1.5); CGContextClip(c);
        sigVerticalGradient(c, x, top+d*0.10, d, d*0.90, t, b, 1.0);
        CGContextRestoreGState(c);
        sigAddWavePath(c, x, top+d*0.10, d, top+d, d*0.14, 1.5);
        sigStrokeRGB(c,14.0/255.0,66.0/255.0,126.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.13); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
        double yy = top + d*0.58;
        CGContextSetLineWidth(c,d*0.09); CGContextSetLineCap(c,kCGLineCapRound);
        sigStrokeRGB(c,1.0,1.0,1.0,200.0/255.0);
        CGContextBeginPath(c);
        for (int t2=0;t2<=12;t2++){
            double tt=(double)t2/12.0;
            double xx=x+d*0.14+d*0.72*tt;
            double yyy=yy+d*0.05*sin(tt*2.0*M_PI);
            if(t2==0)CGContextMoveToPoint(c,xx,yyy); else CGContextAddLineToPoint(c,xx,yyy);
        }
        CGContextStrokePath(c);
    } else if (style == 17) {
        static const double t[3]={255.0/255.0,208.0/255.0,98.0/255.0};
        static const double b[3]={172.0/255.0,84.0/255.0,168.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        double sr=d*0.20, sy=top+d*0.40;
        sigFillEllipse(c,cx,sy,sr,sr,255.0/255.0,238.0/255.0,176.0/255.0,1.0);
        sigFillRoundRect(c,x,top+d*0.52,d,d*0.10,d*0.05,150.0/255.0,80.0/255.0,160.0/255.0,170.0/255.0);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,88.0/255.0,38.0/255.0,108.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.13); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    } else if (style == 18) {
        static const double t[3]={255.0/255.0,216.0/255.0,230.0/255.0};
        static const double b[3]={236.0/255.0,124.0/255.0,166.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigSakura(c,cx,top+d*0.5,d*0.30,255.0/255.0,168.0/255.0,200.0/255.0,
                  255.0/255.0,224.0/255.0,120.0/255.0);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,188.0/255.0,66.0/255.0,118.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.13); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    } else {
        static const double t[3]={202.0/255.0,250.0/255.0,232.0/255.0};
        static const double b[3]={72.0/255.0,204.0/255.0,176.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigBubble(c,cx,top+d*0.5,d*0.22);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,18.0/255.0,128.0/255.0,108.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.13); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    }
}

/* ==========================================================================
 * 第五套 · 机甲航天（20-24）：机甲装甲 / 火箭升空 / 能量核心 / 雷达扫描 / 宇航舷窗
 * ==========================================================================*/

/* 顶部双切角装甲多边形 */
static void sigAddChamferPath(CGContextRef c, double x, double y, double w,
                              double base, double cut) {
    double pts[6][2] = {
        {x, y+cut}, {x+cut, y}, {x+w-cut, y}, {x+w, y+cut},
        {x+w, base}, {x, base}
    };
    sigAddPoly(c, pts, 6);
}
/* 椭圆弧采样（PIL 角度约定） */
static void sigAddEllipseArcSamples(CGContextRef c, double cx, double cy,
                                    double rx, double ry, double a0deg, double a1deg, int n) {
    if (rx <= 0.0 || ry <= 0.0 || n < 4) return;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int k = 0; k <= n; k++) {
        double t = (double)k / (double)n;
        double a = (a0deg + (a1deg - a0deg) * t) * M_PI / 180.0;
        double xx = cx + cos(a) * rx, yy = cy + sin(a) * ry;
        if (k == 0) CGPathMoveToPoint(p, NULL, xx, yy);
        else CGPathAddLineToPoint(p, NULL, xx, yy);
    }
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

/* 20 机甲装甲 */
static void sigDrawArmor(CGContextRef c, int activeBars) {
    static const double top[3]={156.0/255.0,162.0/255.0,174.0/255.0};
    static const double bot[3]={60.0/255.0,64.0/255.0,76.0/255.0};
    static const double edge[3]={28.0/255.0,30.0/255.0,38.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddChamferPath(c, x, y, w, SIG_BASE, 5.0); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        /* 装甲分割线 */
        for (int k = 1; k <= 2; k++) {
            double yy = y + h * (double)k / 3.0;
            CGContextSetLineWidth(c, 2.0); CGContextSetLineCap(c, kCGLineCapRound);
            sigStrokeRGB(c, edge[0], edge[1], edge[2], 230.0/255.0);
            CGContextBeginPath(c);
            CGContextMoveToPoint(c, x+2.0, yy); CGContextAddLineToPoint(c, x+w-2.0, yy);
            CGContextStrokePath(c);
            CGContextSetLineWidth(c, 1.2);
            sigStrokeRGB(c, 214.0/255.0, 220.0/255.0, 230.0/255.0, 120.0/255.0);
            CGContextBeginPath(c);
            CGContextMoveToPoint(c, x+2.0, yy+1.6); CGContextAddLineToPoint(c, x+w-2.0, yy+1.6);
            CGContextStrokePath(c);
        }
        /* 铆钉 */
        double rxs[2] = {x+3.2, x+w-3.2}, rys[2] = {y+4.0, SIG_BASE-4.0};
        for (int a = 0; a < 2; a++) for (int b = 0; b < 2; b++)
            sigFillEllipse(c, rxs[a], rys[b], 1.1, 1.1, 222.0/255.0, 228.0/255.0, 238.0/255.0, 230.0/255.0);
        /* 中央能量灯 */
        double lw = 3.2, ey0 = y + h*0.18, ey1 = SIG_BASE - h*0.16;
        CGContextSaveGState(c);
        CGColorRef glow = CGColorCreateGenericRGB(80.0/255.0, 210.0/255.0, 255.0/255.0, 150.0/255.0);
        CGContextSetShadowWithColor(c, CGSizeMake(0,0), 4.0, glow);
        CGColorRelease(glow);
        sigFillRoundRect(c, cx-lw*0.5, ey0, lw, ey1-ey0, lw*0.5,
                         126.0/255.0, 228.0/255.0, 255.0/255.0, 1.0);
        CGContextRestoreGState(c);
        /* 外描边 */
        sigAddChamferPath(c, x, y, w, SIG_BASE, 5.0);
        sigStrokeRGB(c, edge[0], edge[1], edge[2], 1.0);
        CGContextSetLineWidth(c, 2.8); CGContextSetLineJoin(c, kCGLineJoinRound); CGContextStrokePath(c);
        CGContextRestoreGState(c);
    }
}

/* 21 火箭升空 */
static void sigDrawRocket(CGContextRef c, int activeBars) {
    static const double bodyT[3]={244.0/255.0,248.0/255.0,252.0/255.0};
    static const double bodyB[3]={178.0/255.0,186.0/255.0,198.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        double bw = w*0.62, bx0 = cx - bw*0.5, bx1 = cx + bw*0.5;
        double fy0 = SIG_BASE - h*0.30;
        /* 尾焰（带发光） */
        double flame[5][2] = {
            {cx-bw*0.30, fy0}, {cx-bw*0.16, fy0+h*0.10}, {cx, SIG_BASE},
            {cx+bw*0.16, fy0+h*0.10}, {cx+bw*0.30, fy0}
        };
        CGContextSaveGState(c);
        CGColorRef glow = CGColorCreateGenericRGB(255.0/255.0, 150.0/255.0, 40.0/255.0, 140.0/255.0);
        CGContextSetShadowWithColor(c, CGSizeMake(0,0), 5.0, glow);
        CGColorRelease(glow);
        sigFillPoly(c, flame, 5, 255.0/255.0, 150.0/255.0, 40.0/255.0, 1.0);
        CGContextRestoreGState(c);
        sigFillPoly(c, flame, 5, 255.0/255.0, 150.0/255.0, 40.0/255.0, 1.0);
        double inner[3][2] = {
            {cx-bw*0.16, fy0}, {cx, SIG_BASE-h*0.06}, {cx+bw*0.16, fy0}
        };
        sigFillPoly(c, inner, 3, 255.0/255.0, 226.0/255.0, 124.0/255.0, 1.0);
        /* 箭体 */
        double bt = y + h*0.16, bb = fy0 + 1.0;
        CGContextSaveGState(c);
        sigAddRoundRect(c, bx0, bt, bw, bb-bt, bw*0.5); CGContextClip(c);
        sigVerticalGradient(c, bx0, bt, bw, bb-bt, bodyT, bodyB, 1.0);
        CGContextRestoreGState(c);
        /* 红锥头 */
        double nose[3][2] = {
            {bx0, bt+2.0}, {cx, y-1.0}, {bx1, bt+2.0}
        };
        sigFillPoly(c, nose, 3, 224.0/255.0, 72.0/255.0, 64.0/255.0, 1.0);
        /* 尾翼 */
        double finL[3][2] = {{bx0, bb-2.0},{bx0-3.2, bb+3.0},{bx0, bb+1.0}};
        double finR[3][2] = {{bx1, bb-2.0},{bx1+3.2, bb+3.0},{bx1, bb+1.0}};
        sigFillPoly(c, finL, 3, 200.0/255.0, 56.0/255.0, 52.0/255.0, 1.0);
        sigFillPoly(c, finR, 3, 200.0/255.0, 56.0/255.0, 52.0/255.0, 1.0);
        /* 舷窗 */
        double wy = bt + h*0.10;
        sigFillEllipse(c, cx, wy+2.0, 2.0, 2.0, 96.0/255.0, 184.0/255.0, 232.0/255.0, 1.0);
        sigAddEllipseArcSamples(c, cx, wy+2.0, 2.0, 2.0, 0, 360, 20);
        sigStrokeRGB(c, 40.0/255.0, 60.0/255.0, 90.0/255.0, 1.0);
        CGContextSetLineWidth(c, 1.2); CGContextStrokePath(c);
        /* 箭体描边 */
        sigAddRoundRect(c, bx0, bt, bw, bb-bt, bw*0.5);
        sigStrokeRGB(c, 70.0/255.0, 80.0/255.0, 96.0/255.0, 1.0);
        CGContextSetLineWidth(c, 2.0); CGContextSetLineJoin(c, kCGLineJoinRound); CGContextStrokePath(c);
        CGContextRestoreGState(c);
    }
}

/* 22 能量核心 */
static void sigDrawCore(CGContextRef c, int activeBars) {
    static const double top[3]={40.0/255.0,44.0/255.0,56.0/255.0};
    static const double bot[3]={16.0/255.0,18.0/255.0,26.0/255.0};
    static const double eT[3]={126.0/255.0,232.0/255.0,255.0/255.0};
    static const double eB[3]={110.0/255.0,110.0/255.0,255.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddChamferPath(c, x, y, w, SIG_BASE, 5.0); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        /* 能量柱 */
        double ew = w*0.52, ex0 = cx-ew*0.5, ey0 = y + h*0.16, ey1 = SIG_BASE-2.0;
        CGContextSaveGState(c);
        CGColorRef glow = CGColorCreateGenericRGB(90.0/255.0, 200.0/255.0, 255.0/255.0, 150.0/255.0);
        CGContextSetShadowWithColor(c, CGSizeMake(0,0), 5.0, glow);
        CGColorRelease(glow);
        sigFillRoundRect(c, ex0, ey0, ew, ey1-ey0, ew*0.5, eT[0], eT[1], eT[2], 1.0);
        CGContextRestoreGState(c);
        CGContextSaveGState(c);
        sigAddRoundRect(c, ex0, ey0, ew, ey1-ey0, ew*0.5); CGContextClip(c);
        sigVerticalGradient(c, ex0, ey0, ew, ey1-ey0, eT, eB, 1.0);
        CGContextRestoreGState(c);
        /* 顶部菱形 */
        double cy = ey0 - 2.0;
        double dia[4][2] = {{cx,cy-3.2},{cx+3.2,cy},{cx,cy+3.2},{cx-3.2,cy}};
        sigFillPoly(c, dia, 4, 186.0/255.0, 246.0/255.0, 255.0/255.0, 1.0);
        /* 外描边 */
        sigAddChamferPath(c, x, y, w, SIG_BASE, 5.0);
        sigStrokeRGB(c, 74.0/255.0, 84.0/255.0, 104.0/255.0, 1.0);
        CGContextSetLineWidth(c, 2.6); CGContextSetLineJoin(c, kCGLineJoinRound); CGContextStrokePath(c);
        CGContextRestoreGState(c);
    }
}

/* 23 雷达扫描 */
static void sigDrawRadar(CGContextRef c, int activeBars) {
    static const double top[3]={14.0/255.0,48.0/255.0,36.0/255.0};
    static const double bot[3]={6.0/255.0,22.0/255.0,18.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        /* 底部同心弧 */
        double cy = SIG_BASE - 3.0;
        CGContextSetLineCap(c, kCGLineCapRound);
        for (int k = 0; k < 2; k++) {
            double r = w * (k == 0 ? 0.30 : 0.52);
            sigAddArcSamples(c, cx, cy, r, 200.0, 340.0, 24);
            sigStrokeRGB(c, 90.0/255.0, 255.0/255.0, 170.0/255.0, 150.0/255.0);
            CGContextSetLineWidth(c, 1.4); CGContextStrokePath(c);
        }
        /* 扫描线 */
        sigStrokeRGB(c, 140.0/255.0, 255.0/255.0, 190.0/255.0, 230.0/255.0);
        CGContextSetLineWidth(c, 2.0);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx, SIG_BASE-3.0);
        CGContextAddLineToPoint(c, cx + w*0.30, y + h*0.20);
        CGContextStrokePath(c);
        /* 顶部弧 */
        sigAddArcSamples(c, cx, y - 2.0 + w*0.42, w*0.42, 200.0, 340.0, 24);
        sigStrokeRGB(c, 90.0/255.0, 255.0/255.0, 170.0/255.0, 200.0/255.0);
        CGContextSetLineWidth(c, 1.8); CGContextStrokePath(c);
        /* 外描边 */
        sigFrameCapsule(c, x, y, w, h, 80.0/255.0, 255.0/255.0, 160.0/255.0, 1.0, 2.4);
        CGContextRestoreGState(c);
    }
}

/* 24 宇航舷窗 */
static void sigDrawPorthole(CGContextRef c, int activeBars) {
    static const double top[3]={32.0/255.0,46.0/255.0,100.0/255.0};
    static const double bot[3]={12.0/255.0,18.0/255.0,48.0/255.0};
    for (int i = 0; i < 4; i++) {
        double x, y, h; sigBarGeom(i, &x, &y, &h);
        double w = SIG_BW, cx = x + w*0.5;
        CGContextSaveGState(c);
        CGContextSetAlpha(c, sigBarActive(i, activeBars) ? 1.0 : 0.25);
        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, w, h, w*0.5); CGContextClip(c);
        sigVerticalGradient(c, x, y, w, h, top, bot, 1.0);
        CGContextRestoreGState(c);
        double r = w*0.36, cy = y + h*0.42;
        /* 金属外圈 + 深色窗 */
        sigFillEllipse(c, cx, cy, r+1.6, r+1.6, 178.0/255.0, 188.0/255.0, 208.0/255.0, 1.0);
        sigFillEllipse(c, cx, cy, r, r, 10.0/255.0, 16.0/255.0, 40.0/255.0, 1.0);
        /* 高光 */
        sigFillEllipse(c, cx-r*0.25, cy-r*0.32, r*0.10, r*0.10, 1.0, 1.0, 1.0, 230.0/255.0);
        sigFillEllipse(c, cx+r*0.27, cy-r*0.05, r*0.07, r*0.07, 1.0, 1.0, 1.0, 200.0/255.0);
        /* 底部椭圆弧 */
        sigAddEllipseArcSamples(c, cx, cy + r*0.80, r*0.80, r*0.70, 200.0, 340.0, 20);
        sigStrokeRGB(c, 96.0/255.0, 182.0/255.0, 232.0/255.0, 220.0/255.0);
        CGContextSetLineWidth(c, 1.6); CGContextSetLineCap(c, kCGLineCapRound); CGContextStrokePath(c);
        /* 铆钉 */
        for (int k = 0; k < 4; k++) {
            double a = (double)k * M_PI/2.0;
            double rx = cx + cos(a)*(r+0.8), ry = cy + sin(a)*(r+0.8);
            sigFillEllipse(c, rx, ry, 0.9, 0.9, 70.0/255.0, 80.0/255.0, 100.0/255.0, 1.0);
        }
        sigFrameCapsule(c, x, y, w, h, 172.0/255.0, 182.0/255.0, 202.0/255.0, 1.0, 2.4);
        CGContextRestoreGState(c);
    }
}

static void sigDrawSet5(CGContextRef c, int style, int activeBars) {
    switch (style) {
        case 20: sigDrawArmor(c, activeBars); break;
        case 21: sigDrawRocket(c, activeBars); break;
        case 22: sigDrawCore(c, activeBars); break;
        case 23: sigDrawRadar(c, activeBars); break;
        default: sigDrawPorthole(c, activeBars); break;
    }
}

/* 第五套副卡点。外层已 SetAlpha。 */
static void sigDrawDotSet5(CGContextRef c, int style, int i,
                           double cx, double top, double d, int active) {
    (void)i; (void)active;
    double x = cx - d * 0.5, y = top;
    if (style == 20) {
        static const double t[3]={156.0/255.0,162.0/255.0,174.0/255.0};
        static const double b[3]={60.0/255.0,64.0/255.0,76.0/255.0};
        double cut = d*0.24;
        double body[6][2] = {
            {x,y+cut},{x+cut,y},{x+d-cut,y},{x+d,y+cut},{x+d,y+d},{x,y+d}
        };
        CGContextSaveGState(c);
        sigAddPoly(c,body,6); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigStrokePoly(c,body,6,28.0/255.0,30.0/255.0,38.0/255.0,1.0,d*0.13);
        sigFillEllipse(c,cx,top+d*0.5,d*0.12,d*0.12,126.0/255.0,228.0/255.0,255.0/255.0,1.0);
    } else if (style == 21) {
        /* 火箭：尾焰 + 箭体 + 红锥 */
        double fl[3][2] = {
            {cx-d*0.22,top+d*0.52},{cx,top+d},{cx+d*0.22,top+d*0.52}
        };
        sigFillPoly(c,fl,3,255.0/255.0,150.0/255.0,40.0/255.0,1.0);
        sigFillRoundRect(c,cx-d*0.16,top+d*0.20,d*0.32,d*0.36,d*0.10,
                         244.0/255.0,248.0/255.0,252.0/255.0,1.0);
        double nose[3][2] = {
            {cx-d*0.16,top+d*0.24},{cx,top+d*0.06},{cx+d*0.16,top+d*0.24}
        };
        sigFillPoly(c,nose,3,224.0/255.0,72.0/255.0,64.0/255.0,1.0);
    } else if (style == 22) {
        static const double t[3]={40.0/255.0,44.0/255.0,56.0/255.0};
        static const double b[3]={16.0/255.0,18.0/255.0,26.0/255.0};
        double cut = d*0.24;
        double body[6][2] = {
            {x,y+cut},{x+cut,y},{x+d-cut,y},{x+d,y+cut},{x+d,y+d},{x,y+d}
        };
        CGContextSaveGState(c);
        sigAddPoly(c,body,6); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigStrokePoly(c,body,6,74.0/255.0,84.0/255.0,104.0/255.0,1.0,d*0.13);
        sigFillEllipse(c,cx,top+d*0.5,d*0.16,d*0.16,126.0/255.0,232.0/255.0,255.0/255.0,1.0);
    } else if (style == 23) {
        static const double t[3]={14.0/255.0,48.0/255.0,36.0/255.0};
        static const double b[3]={6.0/255.0,22.0/255.0,18.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        sigAddArcSamples(c,cx,top+d*0.58,d*0.30,200.0,340.0,20);
        sigStrokeRGB(c,90.0/255.0,255.0/255.0,170.0/255.0,220.0/255.0);
        CGContextSetLineWidth(c,d*0.10); CGContextSetLineCap(c,kCGLineCapRound); CGContextStrokePath(c);
        sigFillEllipse(c,cx,top+d*0.60,d*0.08,d*0.08,140.0/255.0,255.0/255.0,190.0/255.0,1.0);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,80.0/255.0,255.0/255.0,160.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.13); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    } else {
        static const double t[3]={32.0/255.0,46.0/255.0,100.0/255.0};
        static const double b[3]={12.0/255.0,18.0/255.0,48.0/255.0};
        CGContextSaveGState(c);
        sigAddRoundRect(c,x,y,d,d,d*0.30); CGContextClip(c);
        sigVerticalGradient(c,x,y,d,d,t,b,1.0);
        CGContextRestoreGState(c);
        double r = d*0.30, cy = top + d*0.5;
        sigFillEllipse(c,cx,cy,r+1.0,r+1.0,178.0/255.0,188.0/255.0,208.0/255.0,1.0);
        sigFillEllipse(c,cx,cy,r,r,10.0/255.0,16.0/255.0,40.0/255.0,1.0);
        sigFillEllipse(c,cx-d*0.05,cy-d*0.08,d*0.04,d*0.04,1.0,1.0,1.0,230.0/255.0);
        sigAddRoundRect(c,x,y,d,d,d*0.30);
        sigStrokeRGB(c,172.0/255.0,182.0/255.0,202.0/255.0,1.0);
        CGContextSetLineWidth(c,d*0.13); CGContextSetLineJoin(c,kCGLineJoinRound); CGContextStrokePath(c);
    }
}

/* ---------------- 主题表（后期加款只改这里 + switch） ---------------- */

static const char *const SIG_NAMES[JB_SIGNAL_STYLE_COUNT] = {
    "霓虹能量", "糖果萌系", "爱心信号", "电摩速度", "像素复古",
    "赛博脉冲", "赤焰流光", "冰晶棱镜", "曜银金属", "星空极光",
    "朱砂祥云", "青花缠枝", "鎏金回纹", "水墨远山", "敦煌飞天",
    "森林叶脉", "海浪波纹", "落日余晖", "樱花纷飞", "薄荷气泡",
    "机甲装甲", "火箭升空", "能量核心", "雷达扫描", "宇航舷窗",
    /* 25..29 奇葩双卡 · 彩色（整图位图，上排 SIM1 / 下排 SIM2） */
    "独眼蹭网", "骷髅满格", "赛博漏电", "触手偷网", "咸鱼接收",
    /* 30..34 奇葩双卡 · 黑色（浅色状态栏底；原白色组 1.0.33 下线，黑色由 35..39 前移） */
    "独眼蹭网", "骷髅满格", "赛博漏电", "触手偷网", "咸鱼接收"
};
static const char *const SIG_DESCS[JB_SIGNAL_STYLE_COUNT] = {
    "青蓝紫粉渐变 · 外发光",
    "粉彩胶囊 · 粗描边 · 笑脸",
    "四颗爱心递增 · 玫红渐变",
    "黑底荧光绿切角 · 闪电",
    "8-bit 像素柱 · GameBoy 绿",
    "品红×青 故障错位切角",
    "红橙黄 火焰渐变焰尖",
    "冰蓝多面切割棱线",
    "银灰圆柱金属反光",
    "深紫夜空极光星点",
    "朱砂红描金 · 祥云纹",
    "青白瓷钴蓝 · 缠枝莲",
    "鎏金深褐 · 回字纹",
    "浓淡墨色 · 远山飞白",
    "石青石绿 · 赭石飘带",
    "嫩绿深绿 · 叶形叶脉",
    "海蓝浪尖 · 波纹气泡",
    "橙粉紫霞 · 落日云带",
    "樱粉花瓣 · 飘落樱花",
    "薄荷青绿 · 透明气泡",
    "灰金属装甲 · 铆钉能量灯",
    "白箭体红锥 · 橙黄尾焰",
    "深色槽 · 青蓝能量柱核心",
    "荧光绿雷达屏 · 扫描波",
    "深空蓝 · 金属舷窗星空",
    /* 25..29 奇葩双卡 · 彩色 */
    "奇葩双卡整图·彩色：独眼怪兽，上卡/下卡独立格数",
    "奇葩双卡整图·彩色：骷髅骨头，上卡/下卡独立格数",
    "奇葩双卡整图·彩色：赛博闪电，上卡/下卡独立格数",
    "奇葩双卡整图·彩色：粉色触手，上卡/下卡独立格数",
    "奇葩双卡整图·彩色：咸鱼三角，上卡/下卡独立格数",
    /* 30..34 奇葩双卡 · 黑色（浅底；原白色组 1.0.33 下线，黑色由 35..39 前移） */
    "奇葩双卡整图·黑色：浅底状态栏，独眼怪兽",
    "奇葩双卡整图·黑色：浅底状态栏，骷髅骨头",
    "奇葩双卡整图·黑色：浅底状态栏，赛博闪电",
    "奇葩双卡整图·黑色：浅底状态栏，粉色触手",
    "奇葩双卡整图·黑色：浅底状态栏，咸鱼三角"
};

const char *JBSignalStyleName(int style) {
    if (style < 0 || style >= JB_SIGNAL_STYLE_COUNT) return "";
    return SIG_NAMES[style];
}
const char *JBSignalStyleDesc(int style) {
    if (style < 0 || style >= JB_SIGNAL_STYLE_COUNT) return "";
    return SIG_DESCS[style];
}

/* ==========================================================================
 * 奇葩双卡位图系列（Weird Signal Icons Dual SIM，index 25..34）
 *
 * 与前 25 款矢量主题不同，这 10 款是现成 PNG 整图（一张图内上排 SIM1、下排
 * SIM2，各 0..4 格），资源在 JiboBatteryIconResources.bundle/weird/。
 * 1.0.33 起只保留 color(25..29) 与 black(30..34) 两组；white 组因纯白线条在浅色
 * 设置页预览不可见而下线（素材与 ModeName 映射保留，便于恢复）。
 * 本文件同时编入 SB 与 Prefs 两个 dylib：用 dladdr 取本函数所在 dylib 目录，
 * 两个 dylib 都与 Resources.bundle 同处 TweakInject 目录，故拼出的路径一致。
 * 纯 C + CoreGraphics（CGDataProvider / CGImageCreateWithPNGDataProvider），
 * 不依赖 ImageIO framework，也不引入 ObjC 字符串字面量。
 * ==========================================================================*/

int JBWeirdIsStyle(int style) {
    return style >= JB_WEIRD_START && style < JB_WEIRD_START + JB_WEIRD_COUNT;
}

void JBWeirdDecode(int style, int *design, int *mode) {
    int k = style - JB_WEIRD_START;
    if (k < 0 || k >= JB_WEIRD_COUNT) k = 0;
    if (k < JB_WEIRD_DESIGNS) {
        /* 25..29 彩色 color（素材目录 mode=0） */
        if (mode) *mode = 0;
        if (design) *design = k;
    } else {
        /* 30..34 黑色 black（素材目录 mode=2；跳过已下线的 white mode=1） */
        if (mode) *mode = 2;
        if (design) *design = k - JB_WEIRD_DESIGNS;
    }
}

/* 旧版 SignalShape 索引归一化（1.0.33 下线白色组、黑色由 35..39 前移到 30..34）。
 * 0..29 原样；30..34 为新黑色组（旧白色 30..34 也按黑色解释）；35..39 旧黑色减 5；
 * 其余越界值钳到末项。SB 与 Prefs 读偏好后都调用，避免旧偏好越界/错位。 */
int JBSignalNormalizeStyle(int style) {
    if (style < 0) return 0;
    if (style <= 29) return style;
    if (style <= 34) return style;
    if (style <= 39) return style - 5;
    return JB_SIGNAL_STYLE_COUNT - 1;
}

const char *JBWeirdModeName(int mode) {
    static const char *const names[JB_WEIRD_MODES] = {"color", "white", "black"};
    if (mode < 0 || mode >= JB_WEIRD_MODES) return names[0];
    return names[mode];
}

/* 定位 <dylib目录>/JiboBatteryIconResources.bundle/weird，成功返回 1。 */
static int JBWeirdBundleDir(char *out, size_t outSize) {
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (!dladdr((const void *)&JBWeirdSignalCreateImage, &info) || !info.dli_fname)
        return 0;
    const char *slash = strrchr(info.dli_fname, '/');
    if (!slash) return 0;
    size_t dirLen = (size_t)(slash - info.dli_fname);
    int n = snprintf(out, outSize, "%.*s/JiboBatteryIconResources.bundle/weird",
                     (int)dirLen, info.dli_fname);
    return n > 0 && (size_t)n < outSize;
}

CGImageRef JBWeirdSignalCreateImage(int style, int sim1, int sim2,
                                    double wPt, double hPt, double scale) {
    if (!JBWeirdIsStyle(style)) return NULL;
    if (wPt <= 0.0 || hPt <= 0.0) return NULL;
    if (scale <= 0.0) scale = 2.0;
    if (sim1 < 0) sim1 = 0; else if (sim1 > 4) sim1 = 4;
    if (sim2 < 0) sim2 = 0; else if (sim2 > 4) sim2 = 4;

    int design = 0, mode = 0;
    JBWeirdDecode(style, &design, &mode);
    int pickScale = (scale >= 2.5) ? 3 : 2;   /* 主流 @3x，老设备 @2x */

    char dir[PATH_MAX];
    if (!JBWeirdBundleDir(dir, sizeof(dir))) return NULL;
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/w%02d_%s_%d_%d@%dx.png",
                     dir, design + 1, JBWeirdModeName(mode), sim1, sim2, pickScale);
    if (n <= 0 || (size_t)n >= sizeof(path)) return NULL;

    CGDataProviderRef provider = CGDataProviderCreateWithFilename(path);
    if (!provider) return NULL;
    CGImageRef src = CGImageCreateWithPNGDataProvider(provider, NULL, true,
                                                      kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    if (!src) return NULL;

    size_t wPx = (size_t)ceil(wPt * scale);
    size_t hPx = (size_t)ceil(hPt * scale);
    if (wPx < 2 || hPx < 2) { CGImageRelease(src); return NULL; }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, wPx, hPx, 8, 0, cs,
                                            kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) { CGImageRelease(src); return NULL; }

    /* aspect-fit：源图与目标盒比例不一致时居中留边，绝不拉伸变形 */
    size_t sw = CGImageGetWidth(src), sh = CGImageGetHeight(src);
    double dw = (double)wPx, dh = (double)hPx;
    if (sw > 0 && sh > 0) {
        double ar = (double)sw / (double)sh;
        if (dw / dh > ar) dw = dh * ar;
        else dh = dw / ar;
    }
    CGRect dst = CGRectMake(((double)wPx - dw) * 0.5, ((double)hPx - dh) * 0.5, dw, dh);

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    /* bitmap context 原点在左下，PNG 原点在左上：翻转 y 后按左上坐标绘制 */
    CGContextTranslateCTM(ctx, 0.0, (CGFloat)hPx);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CGContextDrawImage(ctx, dst, src);
    CGImageRelease(src);

    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}

/* ---------------- 主绘制入口 ---------------- */

/* 五款主题分发。调用前 CTM 必须已进入「120x96 设计盒、原点左上、y 向下」坐标系。
 * 抽出独立函数是为了让双卡组合预览能把主卡嵌套映射到子 rect 后复用同一套画法。 */
static void sigDrawStyle(CGContextRef ctx, int style, int activeBars) {
    switch (style) {
        case 0: sigDrawNeon(ctx, activeBars); break;
        case 1: sigDrawCandy(ctx, activeBars); break;
        case 2: sigDrawHeart(ctx, activeBars); break;
        case 3: sigDrawMoto(ctx, activeBars); break;
        case 4: sigDrawPixel(ctx, activeBars); break;
        case 5: case 6: case 7: case 8: case 9:
            sigDrawSet2(ctx, style, activeBars); break;
        case 10: case 11: case 12: case 13: case 14:
            sigDrawSet3(ctx, style, activeBars); break;
        case 15: case 16: case 17: case 18: case 19:
            sigDrawSet4(ctx, style, activeBars); break;
        case 20: case 21: case 22: case 23: case 24:
            sigDrawSet5(ctx, style, activeBars); break;
        default: sigDrawPixel(ctx, activeBars); break;
    }
}

void JBSignalDraw(CGContextRef ctx, CGRect rect, int style,
                  int activeBars, int totalBars, int dark) {
    (void)totalBars; (void)dark;
    if (!ctx || rect.size.width <= 0.0 || rect.size.height <= 0.0) return;
    if (JBWeirdIsStyle(style)) return; /* 位图系列不走矢量绘制 */
    if (style < 0 || style >= JB_SIGNAL_STYLE_COUNT) style = 0;
    if (activeBars < 0) activeBars = 0;
    if (activeBars > 4) activeBars = 4; /* iOS 蜂窝信号固定 4 格 */

    /* 120x96 设计盒等比 fit 到 rect 并居中 */
    double s = fmin(rect.size.width / SIG_W, rect.size.height / SIG_H);
    if (!isfinite(s) || s <= 0.0) s = 1.0;
    double dw = SIG_W * s, dh = SIG_H * s;
    double tx = rect.origin.x + (rect.size.width - dw) * 0.5;
    double ty = rect.origin.y + (rect.size.height - dh) * 0.5;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, tx, ty);
    CGContextScaleCTM(ctx, s, s);
    /* 翻转 y：之后所有坐标都按 Pillow 设计稿（原点左上、y 向下）书写 */
    CGContextTranslateCTM(ctx, 0.0, SIG_H);
    CGContextScaleCTM(ctx, 1.0, -1.0);

    sigDrawStyle(ctx, style, activeBars);

    CGContextRestoreGState(ctx);
}

/* ---------------- 位图导出（SB layer.contents / 设置页 UIImageView 共用） ---------------- */

CGImageRef JBSignalCreateImage(int style, int activeBars, int totalBars,
                               double wPt, double hPt, double scale) {
    if (JBWeirdIsStyle(style)) return NULL; /* 位图系列走 JBWeirdSignalCreateImage */
    if (wPt <= 0.0 || hPt <= 0.0) return NULL;
    if (scale <= 0.0) scale = 2.0;
    size_t wPx = (size_t)ceil(wPt * scale);
    size_t hPx = (size_t)ceil(hPt * scale);
    if (wPx < 2 || hPx < 2) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, wPx, hPx, 8, 0, cs,
                                             kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    CGContextScaleCTM(ctx, scale, scale); /* 之后用 pt 坐标 */
    JBSignalDraw(ctx, CGRectMake(0.0, 0.0, wPt, hPt), style, activeBars, totalBars, 0);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

/* ==========================================================================
 * 双卡副卡「点状」方案（定稿：tools/render_signal_dual_dots_preview.py 方案 A）
 * 主卡 = 各款 4 格递增条（复用 sigDrawStyle）；副卡 = 4 个等大圆角方块点，
 * 点随主题配色/质感，与主卡逐列对齐。本区块同时服务：
 *   - 设置页双卡组合预览（JBSignalDrawDualCombo，固定几何对齐）
 *   - SpringBoard 双卡副卡 host（JBSignalDrawDots，在小 rect 内自适应填满）
 * ==========================================================================*/

/* 画一个副卡方块点。调用前 CTM 必须已进入「y 向下」设计坐标系；
 * cx=中心点 x，top=点顶 y，d=边长。active=0 时整体压到 25% 不透明度。 */
static void sigDrawOneDotAt(CGContextRef c, int style, int i,
                            double cx, double top, double d, int active) {
    if (!isfinite(cx) || !isfinite(top) || !isfinite(d) || d <= 0.0) return;
    double x = cx - d * 0.5;
    double y = top;
    double r = d * 0.30;

    CGContextSaveGState(c);
    CGContextSetAlpha(c, active ? 1.0 : 0.25);

    if (style == 0) {
        /* 霓虹：同色 shadow 外发光 + 顶部主色→底部浅色竖向渐变 + 顶部高光 */
        const double *main = NEON_MAIN[i];
        const double *light = NEON_LIGHT[i];
        CGContextSaveGState(c);
        CGColorRef glow = CGColorCreateGenericRGB(main[0], main[1], main[2], 110.0/255.0);
        CGContextSetShadowWithColor(c, CGSizeMake(0, 0), d * 0.22, glow);
        CGColorRelease(glow);
        sigFillRoundRect(c, x, y, d, d, r, main[0], main[1], main[2], 1.0);
        CGContextRestoreGState(c);

        CGContextSaveGState(c);
        sigAddRoundRect(c, x, y, d, d, r);
        CGContextClip(c);
        sigVerticalGradient(c, x, y, d, d, main, light, 1.0);
        double hw = d * 0.42, hh = d * 0.26;
        sigFillRoundRect(c, cx - hw * 0.5, y + d * 0.16, hw, hh, hw * 0.5,
                         1.0, 1.0, 1.0, 110.0/255.0);
        CGContextRestoreGState(c);
    } else if (style == 1) {
        /* 糖果：粉彩填充 + 墨色粗描边 + 顶部椭圆高光 */
        const double *col = CANDY_COL[i];
        sigAddRoundRect(c, x, y, d, d, r);
        sigFillRGB(c, col[0], col[1], col[2], 1.0);
        sigStrokeRGB(c, CANDY_INK_R, CANDY_INK_G, CANDY_INK_B, 1.0);
        CGContextSetLineWidth(c, d * 0.17);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextDrawPath(c, kCGPathFillStroke);
        sigFillEllipse(c, cx, y + d * 0.34, d * 0.17, d * 0.10,
                       1.0, 1.0, 1.0, 150.0/255.0);
    } else if (style == 2) {
        /* 爱心款副卡：玫红圆角方块点（保持「点」的统一形态）+ 深玫红描边 + 高光 */
        sigAddRoundRect(c, x, y, d, d, r);
        sigFillRGB(c, 225.0/255.0, 29.0/255.0, 72.0/255.0, 1.0);
        sigStrokeRGB(c, HEART_EDGE_R, HEART_EDGE_G, HEART_EDGE_B, 1.0);
        CGContextSetLineWidth(c, d * 0.16);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextDrawPath(c, kCGPathFillStroke);
        sigFillEllipse(c, cx - d * 0.09, y + d * 0.31, d * 0.11, d * 0.11,
                       1.0, 1.0, 1.0, 150.0/255.0);
    } else if (style == 3) {
        /* 电摩：右上切角五边形 + 顶浅黄绿→底深绿竖向渐变 + 深色描边 */
        double cut = d * 0.26;
        CGMutablePathRef p = CGPathCreateMutable();
        CGPathMoveToPoint(p, NULL, x, y);
        CGPathAddLineToPoint(p, NULL, x + d - cut, y);
        CGPathAddLineToPoint(p, NULL, x + d, y + cut);
        CGPathAddLineToPoint(p, NULL, x + d, y + d);
        CGPathAddLineToPoint(p, NULL, x, y + d);
        CGPathCloseSubpath(p);
        CGContextAddPath(c, p);
        CGContextSaveGState(c);
        CGContextClip(c);
        sigVerticalGradient(c, x, y, d, d, MOTO_TOP, MOTO_BOT, 1.0);
        CGContextRestoreGState(c);
        CGContextAddPath(c, p);
        sigStrokeRGB(c, MOTO_INK_R, MOTO_INK_G, MOTO_INK_B, 1.0);
        CGContextSetLineWidth(c, d * 0.16);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextStrokePath(c);
        CGPathRelease(p);
    } else if (style >= 5 && style <= 9) {
        sigDrawDotSet2(c, style, i, cx, top, d, active);
    } else if (style >= 10 && style <= 14) {
        sigDrawDotSet3(c, style, i, cx, top, d, active);
    } else if (style >= 15 && style <= 19) {
        sigDrawDotSet4(c, style, i, cx, top, d, active);
    } else if (style >= 20 && style <= 24) {
        sigDrawDotSet5(c, style, i, cx, top, d, active);
    } else {
        /* 像素：直角方块 + 深绿描边 + 顶部亮条 + 内部像素点 */
        sigAddRoundRect(c, x, y, d, d, 0.0);
        sigFillRGB(c, PIX_BODY_R, PIX_BODY_G, PIX_BODY_B, 1.0);
        sigStrokeRGB(c, PIX_DARK_R, PIX_DARK_G, PIX_DARK_B, 1.0);
        CGContextSetLineWidth(c, d * 0.16);
        CGContextDrawPath(c, kCGPathFillStroke);
        double inset = d * 0.13;
        sigFillRoundRect(c, x + inset, y + inset, d - 2.0 * inset, d * 0.30, 0.0,
                         PIX_LITE_R, PIX_LITE_G, PIX_LITE_B, 1.0);
        sigFillRoundRect(c, cx - d * 0.12, y + d * 0.52, d * 0.24, d * 0.20, 0.0,
                         PIX_DOT_R, PIX_DOT_G, PIX_DOT_B, 220.0/255.0);
    }

    CGContextRestoreGState(c);
}

/* 副卡 host：在任意 rect 内自适应画 4 个等大点（均匀填满、垂直居中）。
 * 与设置页组合预览不同，这里不要求与主卡逐列对齐——主/副是状态栏里两个独立视图，
 * iOS 已各自定位，副卡只需在自己的小 bounds 内把 4 个点画饱满。 */
void JBSignalDrawDots(CGContextRef ctx, CGRect rect, int style,
                      int activeBars, int totalBars, int dark) {
    (void)totalBars; (void)dark;
    if (!ctx || rect.size.width <= 0.0 || rect.size.height <= 0.0) return;
    if (JBWeirdIsStyle(style)) return;
    if (style < 0 || style >= JB_SIGNAL_STYLE_COUNT) style = 0;
    if (activeBars < 0) activeBars = 0;
    if (activeBars > 4) activeBars = 4;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, rect.origin.x, rect.origin.y);
    CGContextTranslateCTM(ctx, 0.0, rect.size.height);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    /* 此后坐标：原点在 rect 左上角，x 向右、y 向下，范围 W x H */
    double W = rect.size.width, H = rect.size.height;
    const double gapRatio = 0.62;
    double dByW = W * 0.92 / (4.0 + 3.0 * gapRatio);
    double d = fmin(dByW, H * 0.86);
    if (!isfinite(d) || d <= 0.0) d = fmin(W / 6.0, H * 0.8);
    double gap = d * gapRatio;
    double totalW = 4.0 * d + 3.0 * gap;
    double x0 = (W - totalW) * 0.5;
    double top = (H - d) * 0.5;
    for (int i = 0; i < 4; i++) {
        double cx = x0 + d * 0.5 + (double)i * (d + gap);
        sigDrawOneDotAt(ctx, style, i, cx, top, d, i < activeBars);
    }
    CGContextRestoreGState(ctx);
}

/* 双卡组合预览：120x112 设计盒，主卡条在上、副卡点在下且逐列对齐。 */
void JBSignalDrawDualCombo(CGContextRef ctx, CGRect rect, int style,
                           int activeBars, int totalBars, int dark) {
    (void)totalBars; (void)dark;
    if (!ctx || rect.size.width <= 0.0 || rect.size.height <= 0.0) return;
    if (JBWeirdIsStyle(style)) return;
    if (style < 0 || style >= JB_SIGNAL_STYLE_COUNT) style = 0;
    if (activeBars < 0) activeBars = 0;
    if (activeBars > 4) activeBars = 4;

    const double DW = 120.0, DH = 112.0;
    double s = fmin(rect.size.width / DW, rect.size.height / DH);
    if (!isfinite(s) || s <= 0.0) s = 1.0;
    double dw = DW * s, dh = DH * s;
    double tx = rect.origin.x + (rect.size.width - dw) * 0.5;
    double ty = rect.origin.y + (rect.size.height - dh) * 0.5;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, tx, ty);
    CGContextScaleCTM(ctx, s, s);
    CGContextTranslateCTM(ctx, 0.0, DH);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    /* 此后进入 120x112 组合盒、原点左上、y 向下 */

    /* 主卡：把 120x96 单卡盒映射到 (M_X,M_Y,M_W,M_H)，K=M_W/120。
     * 内外都是 y 向下，只需平移+缩放，不能再翻转。 */
    const double M_X = 11.0, M_Y = 6.0, M_W = 98.0, M_H = 78.4;
    /* 98:78.4 = 120:96，宽高缩放一致；用 fmin 兜底，比例万一偏差也不会拉伸变形 */
    const double K = fmin(M_W / SIG_W, M_H / SIG_H);
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, M_X, M_Y);
    CGContextScaleCTM(ctx, K, K);
    sigDrawStyle(ctx, style, activeBars);
    CGContextRestoreGState(ctx);

    /* 副卡点：点中心与主卡第 i 根条中心同列（M_X + scx(i)*K），几何与 Pillow 定稿一致 */
    double dotD = SIG_BW * K * 0.92;
    double dotTop = M_Y + SIG_BASE * K + 9.0 * K;
    for (int i = 0; i < 4; i++) {
        double cx = M_X + sigCenterX(i) * K;
        sigDrawOneDotAt(ctx, style, i, cx, dotTop, dotD, i < activeBars);
    }

    CGContextRestoreGState(ctx);
}

CGImageRef JBSignalCreateDotsImage(int style, int activeBars, int totalBars,
                                   double wPt, double hPt, double scale) {
    if (JBWeirdIsStyle(style)) return NULL;
    if (wPt <= 0.0 || hPt <= 0.0) return NULL;
    if (scale <= 0.0) scale = 2.0;
    size_t wPx = (size_t)ceil(wPt * scale);
    size_t hPx = (size_t)ceil(hPt * scale);
    if (wPx < 2 || hPx < 2) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, wPx, hPx, 8, 0, cs,
                                             kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    CGContextScaleCTM(ctx, scale, scale);
    JBSignalDrawDots(ctx, CGRectMake(0.0, 0.0, wPt, hPt), style, activeBars, totalBars, 0);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

CGImageRef JBSignalCreateDualImage(int style, int activeBars, int totalBars,
                                   double wPt, double hPt, double scale) {
    if (JBWeirdIsStyle(style)) return NULL;
    if (wPt <= 0.0 || hPt <= 0.0) return NULL;
    if (scale <= 0.0) scale = 2.0;
    size_t wPx = (size_t)ceil(wPt * scale);
    size_t hPx = (size_t)ceil(hPt * scale);
    if (wPx < 2 || hPx < 2) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, wPx, hPx, 8, 0, cs,
                                             kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;

    CGContextScaleCTM(ctx, scale, scale);
    JBSignalDrawDualCombo(ctx, CGRectMake(0.0, 0.0, wPt, hPt), style, activeBars, totalBars, 0);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

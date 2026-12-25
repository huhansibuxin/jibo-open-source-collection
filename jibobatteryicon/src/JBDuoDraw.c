/*
 * JBDuoDraw.c — 季伯状态栏 · iPhone Duo 三合一圆形图标绘制层（纯 C + CG + CT）
 *
 * 几何权威：Duo图标/duo_render.py（官方线稿拟合，1080x540 坐标系）
 * 布局权威：Duo图标/duo_enhance_preview.py（16 态预览，已逐像素核对）
 *
 * 坐标系：直接使用 1080x540 原始几何（零换算，便于与 Python 对照），
 *         可视方形窗为 x∈[270,810]（540x540）。JBDuoDraw 入口把 540 窗
 *         等比 fit 到目标 rect、翻转 y，再平移 -270 进入 1080 坐标。
 *
 * 与 JBWifiDraw/JBCellularDraw 同构：入口整体翻转 y（图形用 y 向下设计坐标），
 *         CoreText 文字在 duoText 内再做局部翻转（Translate+Scale(1,-1)），
 *         并显式设置 kCTForegroundColorAttributeName（仅靠 context fill 着色
 *         在真机不可靠，见 JBCellularDraw.c 注释）。
 *
 * 安全：所有尺寸/半径 finite 与正值校验，偏移/字号/格数统一 clamp，
 *       防真机 _CGHandleAssert -> SIGABRT。
 */
#include "JBDuoDraw.h"

#include <math.h>
#include <stdio.h>
#include <string.h>
#include <CoreText/CoreText.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ---------------- 几何常量（1080x540，与 duo_render.py 同源，勿凭记忆改） ---------------- */
#define DUO_WIN_X0    270.0    /* 可视方形窗左边界（窗 270..810，边长 540） */
#define DUO_BOX       540.0    /* 可视方形窗边长（fit 盒） */

#define DUO_CX        540.56   /* 环心 */
#define DUO_CY        266.38
#define DUO_RING_R    212.0    /* 环中线半径 */
#define DUO_RING_W    31.5     /* 环线宽 */
#define DUO_A_L       148.0    /* 环起点角（左下，PIL/CG 角 0=右、90=下、180=左、270=上） */
#define DUO_A_END     392.0    /* 环终点角（=32+360，经顶部大弧，底部 32..148 为开口） */
#define DUO_GAP_L     232.0    /* 环顶数字缺口左沿 */
#define DUO_GAP_R     308.0    /* 环顶数字缺口右沿 */

#define DUO_DOT_R     22.5     /* 单卡信号点半径 */
#define DUO_TRACK_A   0.28     /* 1.0.43#38 未填充轨道/暗槽透明度（原 0.20 偏淡） */
static const double DUO_DOT_ANG[4] = { 121.0, 100.0, 80.0, 60.0 }; /* 单卡 4 点，从左到右 */
/* 双卡 8 点：竞品真机实测共圆、关于 90° 垂直轴对称，角度 44.1..135.9（左->右），
 * 间隔约 13.1°。左半 4 点(i0..3)=主卡，右半 4 点(i4..7)=副卡，各自从外侧向中间点亮。 */
#define DUO_DOT_R8    19.0
static const double DUO_DOT_ANG8[8] = { 135.9, 123.0, 110.3, 97.4, 82.6, 69.7, 56.8, 44.1 };

#define DUO_WX        540.02   /* WiFi 圆心 */
#define DUO_WY        343.43
#define DUO_W_W       27.0     /* WiFi 弧线宽 */
static const double DUO_W_R[3] = { 32.2, 80.5, 133.2 }; /* 内 -> 外（点亮顺序） */
#define DUO_W_A0      229.7
#define DUO_W_A1      310.7

/* 水滴四段三次贝塞尔（1080 坐标，与 duo_enhance_preview.py DROP_SEG 一致） */
/* M540 303
 * C552 303 569 310 569 320
 * C569 330 548 342 540 349
 * C532 342 511 330 511 320
 * C511 310 528 303 540 303 Z */

/* ---------------- 全局状态 / 默认偏好 ---------------- */
static JBDuoState g_duoState;

void JBDuoStateUpdate(const JBDuoState *s) {
    if (s) g_duoState = *s;
}
JBDuoState JBDuoStateGet(void) {
    return g_duoState;
}

JBDuoPrefs JBDuoDefaultPrefs(void) {
    JBDuoPrefs p;
    memset(&p, 0, sizeof(p));
    p.scale = 1.0;
    p.offX = 0.0;
    p.offY = 0.0;
    p.centerX = 0.0;
    p.centerY = 0.0;
    p.numPos = JB_DUO_NUM_OFF;   /* 默认原装极简：无数字 */
    p.fontScale = 1.0;
    p.bolt = 0;                  /* 默认无闪电 */
    p.stateColor = 0;            /* 默认统一前景色，不做状态配色 */
    p.netType = 0;               /* 默认不显示制式 */
    p.expanded = 0;
    p.adaptive = 1;              /* 1.0.43#37 默认跟随系统前景色自适应黑白 */
    p.colorMode = 0;             /* 默认自适应（与 adaptive=1 一致） */
    p.airplane = 1;             /* 飞行模式默认显示飞机剪影 */
    return p;
}

/* ---------------- 基础工具 ---------------- */
typedef struct { double r, g, b; } DuoCol;

static DuoCol duoCol(double r, double g, double b) {
    DuoCol c = { r, g, b };
    return c;
}
static DuoCol duoInk(int dark) {
    /* 浅底用近黑 (20,20,22)，深底用纯白 */
    return dark ? duoCol(1.0, 1.0, 1.0)
                : duoCol(20.0/255.0, 20.0/255.0, 22.0/255.0);
}
static double duoClampD(double v, double lo, double hi) {
    if (!isfinite(v)) v = lo;
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    return v;
}
static int duoClampI(int v, int lo, int hi) {
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    return v;
}

/* 状态配色：充电绿 > 低电红 > 省电黄 > 前景色（与 HyperDuo 优先级一致）。
 * stateColor=0 时一律返回前景色（默认原装黑白极简）。 */
static DuoCol duoActiveColor(const JBDuoState *st, const JBDuoPrefs *pf, DuoCol ink) {
    if (!pf->stateColor) return ink;
    if (st->charging)
        return duoCol(52.0/255.0, 199.0/255.0, 89.0/255.0);   /* 充电绿 */
    if (st->batteryPct <= 20)
        return duoCol(255.0/255.0, 59.0/255.0, 48.0/255.0);   /* 危险红 */
    if (st->lowPower)
        return duoCol(255.0/255.0, 204.0/255.0, 0.0/255.0);   /* 省电黄 */
    return ink;
}

/* 颜色模式：0=自适应（跟随 st->dark，深底白 / 浅底黑）、1=固定白、2=固定近黑。 */
static DuoCol duoInkFor(const JBDuoState *st, const JBDuoPrefs *pf) {
    switch (pf->colorMode) {
        case 1: return duoCol(1.0, 1.0, 1.0);
        case 2: return duoCol(20.0/255.0, 20.0/255.0, 22.0/255.0);
        case 0:
        default:
            /* 自适应：无条件跟随采集侧 st->dark（深底白 / 浅底黑）。旧 pf.adaptive
             * 字段仅保留兼容，不再参与判定，避免盘上残留的旧 DuoAdaptiveColor=0
             * 把「自适应」拉回固定黑。 */
            return duoInk(st->dark);
    }
}

/* ---------------- 图元 ---------------- */

/* 圆弧（采样折线 + 圆头，CG 抗锯齿；与 JBWifiDraw.wfArcPath 同法，真机平滑）。
 * 角度按 y 向下数学约定（cos/sin），调用时 CTM 已翻转 y。 */
static void duoArc(CGContextRef c, double cx, double cy, double r,
                   double a0, double a1, double w, DuoCol col, double alpha) {
    if (!c || r <= 0.0 || w <= 0.0) return;
    if (!isfinite(cx) || !isfinite(cy) || !isfinite(r) || !isfinite(w)) return;
    const int N = 120;
    CGContextSaveGState(c);
    CGContextSetRGBStrokeColor(c, col.r, col.g, col.b, alpha);
    CGContextSetLineWidth(c, w);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextBeginPath(c);
    for (int i = 0; i <= N; i++) {
        double t = (double)i / (double)N;
        double a = (a0 + (a1 - a0) * t) * (double)M_PI / 180.0;
        double x = cx + r * cos(a);
        double y = cy + r * sin(a);
        if (i == 0) CGContextMoveToPoint(c, x, y);
        else CGContextAddLineToPoint(c, x, y);
    }
    CGContextStrokePath(c);
    CGContextRestoreGState(c);
}

/* 实心圆点（信号点）。 */
static void duoDot(CGContextRef c, double x, double y, double r,
                   DuoCol col, double alpha) {
    if (!c || r <= 0.0) return;
    if (!isfinite(x) || !isfinite(y) || !isfinite(r)) return;
    CGContextSaveGState(c);
    CGContextSetRGBFillColor(c, col.r, col.g, col.b, alpha);
    CGContextFillEllipseInRect(c, CGRectMake(x - r, y - r, 2.0 * r, 2.0 * r));
    CGContextRestoreGState(c);
}

/* 水滴路径（四段 cubic），调用方负责 fill。 */
static void duoDropPath(CGContextRef c) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, NULL, 540.0, 303.0);
    CGPathAddCurveToPoint(p, NULL, 552.0, 303.0, 569.0, 310.0, 569.0, 320.0);
    CGPathAddCurveToPoint(p, NULL, 569.0, 330.0, 548.0, 342.0, 540.0, 349.0);
    CGPathAddCurveToPoint(p, NULL, 532.0, 342.0, 511.0, 330.0, 511.0, 320.0);
    CGPathAddCurveToPoint(p, NULL, 511.0, 310.0, 528.0, 303.0, 540.0, 303.0);
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    CGPathRelease(p);
}

static void duoDrop(CGContextRef c, DuoCol col, double alpha) {
    CGContextSaveGState(c);
    CGContextSetRGBFillColor(c, col.r, col.g, col.b, alpha);
    duoDropPath(c);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
}

/* 充电闪电（7 点归一化多边形，与 JBWifiDraw.wfDecoBolt 同形）。 */
static void duoBolt(CGContextRef c, double cx, double cy, double w, double h,
                     DuoCol col, double alpha) {
    static const double q[7][2] = {
        {0.55, 0.00}, {0.10, 0.56}, {0.42, 0.56}, {0.30, 1.00},
        {0.92, 0.38}, {0.60, 0.38}, {0.74, 0.00}
    };
    if (!c || w <= 0.0 || h <= 0.0) return;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int i = 0; i < 7; i++) {
        double x = cx + (q[i][0] - 0.5) * w;
        double y = cy + (q[i][1] - 0.5) * h;
        if (i == 0) CGPathMoveToPoint(p, NULL, x, y);
        else CGPathAddLineToPoint(p, NULL, x, y);
    }
    CGPathCloseSubpath(p);
    CGContextSaveGState(c);
    CGContextSetRGBFillColor(c, col.r, col.g, col.b, alpha);
    CGContextAddPath(c, p);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
    CGPathRelease(p);
}

/* 飞行模式飞机剪影（移植竞品 DuoBarView.m:146-176 贝塞尔，436 设计空间、中心
 * (237,211)；局部 CTM 缩放到本层 1080 坐标并对齐中心内容区 y≈318）。
 * 调用时已在中心组 CTM（含 centerX/Y 偏移）内；竞品坐标已含 YA(v)=v-18 上移。 */
static void duoAirplane(CGContextRef c, DuoCol col, double alpha) {
    if (!c || alpha <= 0.0) return;
    const double k = DUO_RING_R / 163.0;   /* 436 空间 -> 1080 空间比例 */
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, NULL, 237.0, 125.0);
    CGPathAddCurveToPoint(p, NULL, 230.0,125.0, 226.0,133.0, 225.0,145.0);
    CGPathAddLineToPoint(p, NULL, 221.0,187.0);
    CGPathAddLineToPoint(p, NULL, 165.0,221.0);
    CGPathAddCurveToPoint(p, NULL, 157.0,226.0, 154.0,233.0, 156.0,239.0);
    CGPathAddCurveToPoint(p, NULL, 158.0,245.0, 166.0,246.0, 174.0,243.0);
    CGPathAddLineToPoint(p, NULL, 221.0,226.0);
    CGPathAddLineToPoint(p, NULL, 220.0,260.0);
    CGPathAddLineToPoint(p, NULL, 196.0,279.0);
    CGPathAddCurveToPoint(p, NULL, 191.0,283.0, 190.0,289.0, 193.0,293.0);
    CGPathAddCurveToPoint(p, NULL, 196.0,297.0, 202.0,296.0, 207.0,294.0);
    CGPathAddLineToPoint(p, NULL, 237.0,282.0);
    CGPathAddLineToPoint(p, NULL, 267.0,294.0);
    CGPathAddCurveToPoint(p, NULL, 272.0,296.0, 278.0,297.0, 281.0,293.0);
    CGPathAddCurveToPoint(p, NULL, 284.0,289.0, 283.0,283.0, 278.0,279.0);
    CGPathAddLineToPoint(p, NULL, 254.0,260.0);
    CGPathAddLineToPoint(p, NULL, 253.0,226.0);
    CGPathAddLineToPoint(p, NULL, 300.0,243.0);
    CGPathAddCurveToPoint(p, NULL, 308.0,246.0, 316.0,245.0, 318.0,239.0);
    CGPathAddCurveToPoint(p, NULL, 320.0,233.0, 317.0,226.0, 309.0,221.0);
    CGPathAddLineToPoint(p, NULL, 253.0,187.0);
    CGPathAddLineToPoint(p, NULL, 249.0,145.0);
    CGPathAddCurveToPoint(p, NULL, 248.0,133.0, 244.0,125.0, 237.0,125.0);
    CGPathCloseSubpath(p);

    CGContextSaveGState(c);
    /* 竞品 (237,211) -> 本层中心内容区 (DUO_CX,318)，再按 k 缩放 */
    CGContextTranslateCTM(c, DUO_CX, 318.0);
    CGContextScaleCTM(c, k, k);
    CGContextTranslateCTM(c, -237.0, -211.0);
    CGContextSetRGBFillColor(c, col.r, col.g, col.b, alpha);
    CGContextAddPath(c, p);
    CGContextFillPath(c);
    CGContextRestoreGState(c);
    CGPathRelease(p);
}

/* WiFi 三弧 + 水滴。scale/dx/dy 围绕 WiFi 圆心做缩放平移（环内居中模式用
 * scale=0.60, dy=-96 把 WiFi 缩到环内上部，给大数字让位）。 */
static void duoWifi(CGContextRef c, int bars, DuoCol ink,
                    double scale, double dx, double dy) {
    if (!c || scale <= 0.0) return;
    double ccx = DUO_WX + dx;
    double ccy = DUO_WY + dy;
    for (int k = 0; k < 3; k++) {
        /* 内 -> 外：k < bars 点亮，其余画 20% 暗槽 */
        double alpha = (k < bars) ? 1.0 : DUO_TRACK_A;
        duoArc(c, ccx, ccy, DUO_W_R[k] * scale,
               DUO_W_A0, DUO_W_A1, DUO_W_W * scale, ink, alpha);
    }
    /* 水滴围绕 WiFi 圆心同步缩放/平移 */
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, DUO_WX + dx, DUO_WY + dy);
    CGContextScaleCTM(c, scale, scale);
    CGContextTranslateCTM(c, -DUO_WX, -DUO_WY);
    duoDrop(c, ink, 1.0);
    CGContextRestoreGState(c);
}

/* 纯色文字（CoreText）。在已整体翻转 y 的设计坐标系里，于 (cx,cy) 中心绘制；
 * 内部再做一次局部 y 翻转让 CoreText 正向。必须显式设前景色属性。 */
static void duoText(CGContextRef c, const char *utf8,
                    double cx, double cy, double size, DuoCol col) {
    if (!c || !utf8 || !*utf8 || size <= 0.0) return;
    if (!isfinite(cx) || !isfinite(cy) || !isfinite(size)) return;

    CFStringRef str = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    if (!str) return;
    /* 1.0.43#38：优先系统强调粗体（iOS 上即 SF Pro Bold，与竞品/系统数字一致），
     * 不可用时回退 Helvetica-Bold。纯 C CoreText，SB/Prefs 双进程安全。 */
    CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontEmphasizedSystem,
                                                   size, NULL);
    if (!font) {
        CFStringRef fontName = CFStringCreateWithCString(NULL, "Helvetica-Bold",
                                                         kCFStringEncodingUTF8);
        font = fontName ? CTFontCreateWithName(fontName, size, NULL) : NULL;
        if (fontName) CFRelease(fontName);
    }
    if (!font) { CFRelease(str); return; }

    CGColorRef fg = CGColorCreateGenericRGB(col.r, col.g, col.b, 1.0);
    CFTypeRef keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    CFTypeRef vals[2] = { font, fg };
    CFDictionaryRef attr = CFDictionaryCreate(NULL, keys, vals, 2,
                            &kCFTypeDictionaryKeyCallBacks,
                            &kCFTypeDictionaryValueCallBacks);
    if (fg) CFRelease(fg);

    CFAttributedStringRef as = CFAttributedStringCreate(NULL, str, attr);
    CTLineRef line = as ? CTLineCreateWithAttributedString(as) : NULL;
    if (line) {
        CGFloat ascent = 0.0, descent = 0.0;
        double width = CTLineGetTypographicBounds(line, &ascent, &descent, NULL);

        CGContextSaveGState(c);
        CGContextTranslateCTM(c, cx, cy);
        CGContextScaleCTM(c, 1.0, -1.0);
        CGFloat px = (CGFloat)(-width * 0.5);
        CGFloat py = (CGFloat)((descent - ascent) * 0.5); /* 视觉中心对齐 */
        CGContextSetTextPosition(c, px, py);
        CGContextSetTextDrawingMode(c, kCGTextFill);
        CTLineDraw(line, c);
        CGContextRestoreGState(c);
    }

    if (line) CFRelease(line);
    if (as) CFRelease(as);
    if (attr) CFRelease(attr);
    CFRelease(font);
    CFRelease(str);
}

/* ---------------- 主绘制（CTM 已进入 1080 坐标、y 向下） ---------------- */
static void duoDrawContent(CGContextRef c, const JBDuoState *st,
                           const JBDuoPrefs *pf, double s) {
    /* 1.0.43#37 自适应黑白：adaptive=1 时按采集侧写入的 st->dark 取白/黑；
     * 关闭时固定近黑（保持原装极简外观，与旧版一致）。 */
    DuoCol ink = duoInkFor(st, pf);
    DuoCol active = duoActiveColor(st, pf, ink);

    int pct = duoClampI(st->batteryPct, 0, 100);
    int cell = duoClampI(st->cellBars, 0, 4);
    int cell2 = duoClampI(st->cellBars2, 0, 4);
    /* 1.0.43#35：dualSim 由 STStatusBarData.secondaryCellularEntry 权威给出，
     * 双卡机即使副卡 0 格也画 8 点（右 4 点全暗）；cell2>0 兼容旧 host 采集。 */
    int dual = (st->dualSim || cell2 > 0);
    int wifiBars = duoClampI(st->wifiBars, 0, 3);
    int numPos = duoClampI(pf->numPos, 0, 2);
    double fs = duoClampD(pf->fontScale, 0.7, 1.5);
    int centerMode = (numPos == JB_DUO_NUM_CENTER) || pf->expanded;

    /* 1) C 形电量环：底轨（20% 前景色）+ 按电量填充的激活弧。
     *    RING 模式顶部留数字缺口 [232,308]，轨道与激活弧都在缺口处断开。
     *    1.0.43 修正"环电量不准"：缺口是给数字让位的空段，不占电量进度，
     *    激活填充按两段【可见轨道】总弧长 (GAP_L-A_L)+(A_END-GAP_R) 映射，
     *    先填左段、填满后跨缺口填右段，保证环填充比例与环顶数字严格一致。 */
    if (numPos == JB_DUO_NUM_RING) {
        double l1 = DUO_GAP_L - DUO_A_L;          /* 左段轨道长（84°） */
        double l2 = DUO_A_END - DUO_GAP_R;        /* 右段轨道长（84°） */
        double lTot = l1 + l2;
        double prog = ((double)pct / 100.0) * lTot;
        duoArc(c, DUO_CX, DUO_CY, DUO_RING_R, DUO_A_L, DUO_GAP_L,
               DUO_RING_W, ink, DUO_TRACK_A);
        duoArc(c, DUO_CX, DUO_CY, DUO_RING_R, DUO_GAP_R, DUO_A_END,
               DUO_RING_W, ink, DUO_TRACK_A);
        if (prog > 0.0) {
            double leftEnd = DUO_A_L + fmin(prog, l1);
            duoArc(c, DUO_CX, DUO_CY, DUO_RING_R, DUO_A_L, leftEnd,
                   DUO_RING_W, active, 1.0);
            if (prog > l1) {
                double rightProg = fmin(prog - l1, l2);
                duoArc(c, DUO_CX, DUO_CY, DUO_RING_R, DUO_GAP_R,
                       DUO_GAP_R + rightProg, DUO_RING_W, active, 1.0);
            }
        }
    } else {
        /* OFF / CENTER：顶部无数字缺口，完整 C 形环，按 C 弧总长映射 */
        double end = DUO_A_L + (DUO_A_END - DUO_A_L) * ((double)pct / 100.0);
        duoArc(c, DUO_CX, DUO_CY, DUO_RING_R, DUO_A_L, DUO_A_END,
               DUO_RING_W, ink, DUO_TRACK_A);
        if (end > DUO_A_L)
            duoArc(c, DUO_CX, DUO_CY, DUO_RING_R, DUO_A_L, end,
                   DUO_RING_W, active, 1.0);
    }

    /* 2) 底部信号圆点：
     *    单卡（cellBars2=0）：原装 4 点 [121,100,80,60]，从左到右点亮；
     *    双卡（cellBars2>0）：竞品同款 8 点宽弧，左半 4 点主卡、右半 4 点副卡，
     *    主卡从最左向中间、副卡从最右向中间对称点亮。 */
    if (dual) {
        for (int i = 0; i < 8; i++) {
            double a = DUO_DOT_ANG8[i] * (double)M_PI / 180.0;
            double x = DUO_CX + DUO_RING_R * cos(a);
            double y = DUO_CY + DUO_RING_R * sin(a);
            int lit;
            if (i < 4) lit = (i < cell);                 /* 主卡：i0 最左=第1格 */
            else       lit = ((7 - i) < cell2);         /* 副卡：i7 最右=第1格 */
            duoDot(c, x, y, DUO_DOT_R8, ink, lit ? 1.0 : DUO_TRACK_A);
        }
    } else {
        for (int i = 0; i < 4; i++) {
            double a = DUO_DOT_ANG[i] * (double)M_PI / 180.0;
            double x = DUO_CX + DUO_RING_R * cos(a);
            double y = DUO_CY + DUO_RING_R * sin(a);
            duoDot(c, x, y, DUO_DOT_R, ink, (i < cell) ? 1.0 : DUO_TRACK_A);
        }
    }

    /* 3) 中心组（WiFi / 闪电 / 数字 / 制式），随 centerX/Y 整体偏移。
     *    centerX/Y 是 pt，除以当前缩放 s 换算成 1080 设计单位。 */
    double cxOff = pf->centerX / s;
    double cyOff = pf->centerY / s;
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, cxOff, cyOff);

    int showBolt = pf->bolt && st->charging;
    int showAirplane = pf->airplane && st->airplane;
    int showNet = pf->netType && !st->wifiOn && !st->airplane && st->netType[0] != '\0';

    if (showBolt) {
        /* 充电：有 WiFi 则保留弧（center 模式缩小上移），中心叠闪电 */
        if (st->wifiOn)
            duoWifi(c, wifiBars, ink,
                    centerMode ? 0.60 : 1.0, 0.0, centerMode ? -96.0 : 0.0);
        if (centerMode)
            duoBolt(c, DUO_CX, 344.0, 96.0, 132.0, active, 1.0);
        else
            duoBolt(c, DUO_CX, 328.0, 72.0, 100.0, active, 1.0);
    } else if (showAirplane) {
        /* 飞行模式：环心飞机剪影（不画 WiFi/制式/中心数字，避免拥挤） */
        duoAirplane(c, ink, 1.0);
    } else if (showNet) {
        /* 无 WiFi 且开启制式：环心显示 5G/4G/LTE（垂直居中） */
        duoText(c, st->netType, DUO_CX, 306.0, 104.0 * fs, ink);
    } else {
        /* 常规：WiFi（center 模式缩小上移）+ 环内大数字 */
        if (st->wifiOn)
            duoWifi(c, wifiBars, ink,
                    centerMode ? 0.60 : 1.0, 0.0, centerMode ? -96.0 : 0.0);
        if (centerMode) {
            char buf[16];
            snprintf(buf, sizeof(buf), "%d", pct);
            duoText(c, buf, DUO_CX, 352.0, 108.0 * fs, ink);
        }
    }
    CGContextRestoreGState(c);

    /* 4) 环顶缺口数字（仅 RING 模式；不随中心偏移，属于环的一部分） */
    if (numPos == JB_DUO_NUM_RING) {
        char buf[16];
        snprintf(buf, sizeof(buf), "%d", pct);
        duoText(c, buf, DUO_CX, 76.0, 54.0 * fs, ink);
    }
}

/* ---------------- 对外入口 ---------------- */

void JBDuoDraw(CGContextRef ctx, CGRect rect,
               const JBDuoState *st, const JBDuoPrefs *pf) {
    if (!ctx || rect.size.width <= 0.0 || rect.size.height <= 0.0) return;

    JBDuoState localState;
    if (!st) { localState = g_duoState; st = &localState; }

    JBDuoPrefs localPrefs;
    if (!pf) { localPrefs = JBDuoDefaultPrefs(); pf = &localPrefs; }

    /* 钳制偏好，防脏数据 / 异常值触发 CG 断言 */
    JBDuoPrefs p = *pf;
    p.scale     = duoClampD(p.scale, 0.5, 1.5);
    p.offX      = duoClampD(p.offX, -60.0, 60.0);
    p.offY      = duoClampD(p.offY, -60.0, 60.0);
    p.centerX   = duoClampD(p.centerX, -30.0, 30.0);
    p.centerY   = duoClampD(p.centerY, -30.0, 30.0);
    p.fontScale = duoClampD(p.fontScale, 0.7, 1.5);
    p.numPos    = duoClampI(p.numPos, 0, 2);
    p.bolt       = p.bolt ? 1 : 0;
    p.stateColor = p.stateColor ? 1 : 0;
    p.netType    = p.netType ? 1 : 0;
    p.expanded   = p.expanded ? 1 : 0;
    p.adaptive   = p.adaptive ? 1 : 0;
    p.colorMode  = duoClampI(p.colorMode, 0, 2);
    p.airplane   = p.airplane ? 1 : 0;

    /* 540 方形窗等比 fit 到 rect 并居中。
     * 1.0.44：scale 只由视图层通过 rect 尺寸（imageView/drawView 的 frame 已乘
     * DuoScale）应用一次，绘制层不再乘 p.scale——旧实现 frame 乘一次、这里又乘一次，
     * 当 DuoScale≠1 时环在屏上被二次缩小（真机表现为图标只有约一半大）。
     * 设置页预览 / 命令行自检器都以 scale=1.0 调用，行为不变。 */
    double s = fmin(rect.size.width / DUO_BOX, rect.size.height / DUO_BOX);
    if (!isfinite(s) || s <= 0.0) s = 1.0;
    double dw = DUO_BOX * s;
    double dh = DUO_BOX * s;
    double tx = rect.origin.x + (rect.size.width - dw) * 0.5;
    double ty = rect.origin.y + (rect.size.height - dh) * 0.5;

    /* 注意：整体偏移 offX/offY 由 SpringBoard 视图层（JBDuoBarView）作用于
     * imageView.frame，让整个图标在状态栏移动；绘制层内部不再叠加，避免双重
     * 偏移以及内容偏移后超出 imageView 被裁切。centerX/centerY 仍在内容层做
     * 中心元素（WiFi/数字/闪电/制式）的微调。 */

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, tx, ty);
    CGContextScaleCTM(ctx, s, s);
    /* 翻转 y：之后坐标按 y 向下设计稿书写（与 JBWifiDraw/JBCellularDraw 一致） */
    CGContextTranslateCTM(ctx, 0.0, DUO_BOX);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    /* 进入 1080 权威坐标系：可视窗左边界 270 */
    CGContextTranslateCTM(ctx, -DUO_WIN_X0, 0.0);

    duoDrawContent(ctx, st, &p, s);

    CGContextRestoreGState(ctx);
}

CGImageRef JBDuoCreateImage(double wPt, double hPt, double scale,
                           const JBDuoState *st, const JBDuoPrefs *pf) {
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
    JBDuoDraw(ctx, CGRectMake(0.0, 0.0, wPt, hPt), st, pf);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

/*
 * JBWifiDraw.c — 季伯状态栏 · WiFi 图标矢量绘制（25 款，5 套 × 5 款）
 * 与 tools/render_wifi_preview.py v2 设计稿 1:1 对应。
 *
 * 设计盒 72x54，原点左上、y 向下（JBWifiDraw 内做 CTM 翻转）。
 * 主体：底部圆点 + 3 道同心弧（半径 11.5/20/28.5，角度 200°->340° 成 ∩ 形），
 * activeBars=0..3 控制从内向外点亮几道弧，未激活弧画同色暗槽。
 *
 * 纯 C + CoreGraphics。所有圆角 clamp 到 min(r,w/2,h/2)，尺寸/有限性校验，
 * 防止真机 _CGHandleAssert -> SIGABRT（与 JBCellularDraw 同一安全规范）。
 */
#include "JBWifiDraw.h"
#include <math.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ---------------- 几何常量（必须与预览脚本一致） ---------------- */
#define WF_W       72.0f
#define WF_H       54.0f
#define WF_CX      36.0f
#define WF_CY      44.0f
#define WF_DOT_R   3.2f
#define WF_ARC_W   4.2f
#define WF_A0      200.0f
#define WF_A1      340.0f
static const float WF_R[3] = { 11.5f, 20.0f, 28.5f };

typedef struct { float r, g, b; } WFColor;
#define WF_C(r,g,b) ((WFColor){ (float)(r)/255.0f, (float)(g)/255.0f, (float)(b)/255.0f })

enum { WF_ARC_ROUND=0, WF_ARC_BOLD, WF_ARC_THIN, WF_ARC_DOUBLE,
       WF_ARC_PIXEL, WF_ARC_DASH, WF_ARC_FILL };
enum { WF_DECO_NONE=0, WF_DECO_BOLT, WF_DECO_STAR, WF_DECO_HEART,
       WF_DECO_ROCKET, WF_DECO_CHIP, WF_DECO_RING, WF_DECO_RADAR,
       WF_DECO_FLOWER, WF_DECO_SUN, WF_DECO_BUBBLE };
enum { WF_PLATE_NONE=0, WF_PLATE_RR, WF_PLATE_POLY };

typedef struct {
    const char *name;
    const char *desc;
    WFColor c0, c1, glow;
    int hasGlow;
    int arc;
    int deco;
    int plate;
    WFColor pt, pb, pe;
    int hasEdge;
    float rad;
} WFTheme;

static const WFTheme WF_THEMES[JB_WIFI_STYLE_COUNT] = {
 [0]  = { "经典蓝",   "原生 WiFi 蓝 · 圆头粗弧",
          WF_C(120,190,255), WF_C(10,132,255), WF_C(40,140,255), 1,
          WF_ARC_ROUND, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(28,40,66), WF_C(16,24,44), WF_C(90,150,255), 1, 13.0f },
 [1]  = { "霓虹能量", "青→粉霓虹 · 外发光",
          WF_C(64,240,220), WF_C(255,90,200), WF_C(120,80,255), 1,
          WF_ARC_BOLD, WF_DECO_BOLT, WF_PLATE_RR,
          WF_C(34,20,58), WF_C(16,12,34), WF_C(120,80,220), 1, 13.0f },
 [2]  = { "糖果萌系", "粉橙糖果 · 高光描边",
          WF_C(255,150,190), WF_C(255,196,90), WF_C(255,140,180), 1,
          WF_ARC_BOLD, WF_DECO_HEART, WF_PLATE_RR,
          WF_C(255,224,236), WF_C(255,196,214), WF_C(255,255,255), 1, 14.0f },
 [3]  = { "爱心信号", "玫红渐变 · 双爱心",
          WF_C(255,150,180), WF_C(244,63,94), WF_C(244,63,94), 1,
          WF_ARC_ROUND, WF_DECO_HEART, WF_PLATE_RR,
          WF_C(74,16,40), WF_C(40,10,28), WF_C(255,90,140), 1, 13.0f },
 [4]  = { "像素复古", "8-bit 方块弧 · GameBoy 绿",
          WF_C(180,255,170), WF_C(90,210,110), WF_C(120,220,140), 1,
          WF_ARC_PIXEL, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(20,40,28), WF_C(10,22,16), WF_C(120,220,140), 1, 9.0f },

 [5]  = { "赛博脉冲", "青×品红故障 · 切角装甲",
          WF_C(0,240,220), WF_C(255,40,200), WF_C(0,240,220), 1,
          WF_ARC_DOUBLE, WF_DECO_CHIP, WF_PLATE_POLY,
          WF_C(24,16,44), WF_C(24,16,44), WF_C(0,240,220), 1, 0.0f },
 [6]  = { "赤焰流光", "橙红火焰渐变 · 流光",
          WF_C(255,210,90), WF_C(255,70,30), WF_C(255,110,30), 1,
          WF_ARC_BOLD, WF_DECO_BOLT, WF_PLATE_RR,
          WF_C(58,20,12), WF_C(30,10,8), WF_C(255,120,40), 1, 13.0f },
 [7]  = { "冰晶棱镜", "冰蓝渐变 · 棱线高光",
          WF_C(220,245,255), WF_C(90,180,255), WF_C(140,210,255), 1,
          WF_ARC_THIN, WF_DECO_STAR, WF_PLATE_RR,
          WF_C(20,44,74), WF_C(10,22,44), WF_C(150,220,255), 1, 13.0f },
 [8]  = { "曜银金属", "银灰金属 · 顶部高光",
          WF_C(255,255,255), WF_C(150,160,180), WF_C(200,210,230), 1,
          WF_ARC_ROUND, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(70,76,88), WF_C(34,38,48), WF_C(210,220,235), 1, 13.0f },
 [9]  = { "星空极光", "夜空极光 · 星点",
          WF_C(120,255,210), WF_C(150,120,255), WF_C(120,120,255), 1,
          WF_ARC_ROUND, WF_DECO_STAR, WF_PLATE_RR,
          WF_C(24,20,58), WF_C(10,10,30), WF_C(120,110,220), 1, 13.0f },

 [10] = { "朱砂祥云", "朱砂红底 · 鎏金弧",
          WF_C(255,232,160), WF_C(214,160,70), WF_C(230,180,90), 1,
          WF_ARC_BOLD, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(150,34,30), WF_C(104,20,22), WF_C(230,190,110), 1, 13.0f },
 [11] = { "青花缠枝", "白底钴蓝 · 缠枝小花",
          WF_C(70,120,210), WF_C(20,50,130), WF_C(20,50,130), 0,
          WF_ARC_ROUND, WF_DECO_FLOWER, WF_PLATE_RR,
          WF_C(248,250,255), WF_C(226,234,248), WF_C(40,80,160), 1, 13.0f },
 [12] = { "鎏金回纹", "深褐底 · 鎏金双弧",
          WF_C(255,236,180), WF_C(190,140,60), WF_C(214,170,90), 1,
          WF_ARC_DOUBLE, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(58,40,22), WF_C(32,22,12), WF_C(214,170,90), 1, 13.0f },
 [13] = { "水墨远山", "墨蓝底 · 灰白弧",
          WF_C(235,240,245), WF_C(150,165,180), WF_C(150,165,180), 0,
          WF_ARC_THIN, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(34,44,58), WF_C(16,22,32), WF_C(150,170,190), 1, 13.0f },
 [14] = { "敦煌飞天", "赭石底 · 石青米金",
          WF_C(120,200,200), WF_C(240,214,150), WF_C(220,180,120), 1,
          WF_ARC_ROUND, WF_DECO_STAR, WF_PLATE_RR,
          WF_C(150,96,54), WF_C(96,58,34), WF_C(230,200,140), 1, 13.0f },

 [15] = { "森林叶脉", "深绿底 · 嫩绿弧",
          WF_C(190,255,170), WF_C(70,180,110), WF_C(110,220,140), 1,
          WF_ARC_ROUND, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(24,58,38), WF_C(12,32,22), WF_C(120,210,140), 1, 13.0f },
 [16] = { "海浪波纹", "深蓝底 · 冰蓝双弧",
          WF_C(180,240,255), WF_C(60,150,220), WF_C(90,190,240), 1,
          WF_ARC_DOUBLE, WF_DECO_NONE, WF_PLATE_RR,
          WF_C(16,48,84), WF_C(8,24,48), WF_C(110,200,240), 1, 13.0f },
 [17] = { "落日余晖", "紫底橙紫渐变 · 落日",
          WF_C(255,210,120), WF_C(255,90,120), WF_C(255,130,90), 1,
          WF_ARC_BOLD, WF_DECO_SUN, WF_PLATE_RR,
          WF_C(70,34,70), WF_C(34,16,44), WF_C(255,150,90), 1, 13.0f },
 [18] = { "樱花纷飞", "深玫底 · 粉白弧",
          WF_C(255,235,245), WF_C(255,150,190), WF_C(255,160,200), 1,
          WF_ARC_ROUND, WF_DECO_FLOWER, WF_PLATE_RR,
          WF_C(84,34,60), WF_C(44,18,36), WF_C(255,170,200), 1, 13.0f },
 [19] = { "薄荷气泡", "深绿底 · 薄荷气泡",
          WF_C(210,255,245), WF_C(90,220,190), WF_C(120,235,205), 1,
          WF_ARC_ROUND, WF_DECO_BUBBLE, WF_PLATE_RR,
          WF_C(20,64,58), WF_C(10,36,34), WF_C(140,240,210), 1, 13.0f },

 [20] = { "机甲装甲", "灰蓝切角装甲 · 铆钉",
          WF_C(180,225,255), WF_C(70,150,220), WF_C(90,180,255), 1,
          WF_ARC_BOLD, WF_DECO_CHIP, WF_PLATE_POLY,
          WF_C(44,54,70), WF_C(44,54,70), WF_C(120,200,255), 1, 0.0f },
 [21] = { "火箭升空", "深空蓝 · 白弧小火箭",
          WF_C(255,255,255), WF_C(170,200,255), WF_C(150,180,255), 1,
          WF_ARC_ROUND, WF_DECO_ROCKET, WF_PLATE_RR,
          WF_C(20,30,66), WF_C(10,16,40), WF_C(150,180,255), 1, 13.0f },
 [22] = { "能量核心", "深紫蓝 · 双层能量环",
          WF_C(120,240,255), WF_C(90,120,255), WF_C(90,160,255), 1,
          WF_ARC_ROUND, WF_DECO_RING, WF_PLATE_RR,
          WF_C(24,28,64), WF_C(14,16,40), WF_C(120,140,255), 1, 13.0f },
 [23] = { "雷达扫描", "深绿雷达屏 · 扫描环",
          WF_C(190,255,210), WF_C(60,210,130), WF_C(80,230,150), 1,
          WF_ARC_ROUND, WF_DECO_RADAR, WF_PLATE_RR,
          WF_C(12,40,32), WF_C(8,26,22), WF_C(90,230,160), 1, 13.0f },
 [24] = { "宇航舷窗", "深空蓝 · 银白舷窗",
          WF_C(255,255,255), WF_C(180,200,230), WF_C(180,200,255), 1,
          WF_ARC_THIN, WF_DECO_STAR, WF_PLATE_RR,
          WF_C(18,26,54), WF_C(10,14,34), WF_C(200,215,240), 1, 13.0f },
};

/* ---------------- 基础工具 ---------------- */
static float wfClampf(float v, float lo, float hi) {
    if (!isfinite(v)) v = lo;
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    return v;
}
static int wfClampi(int v, int lo, int hi) {
    if (v < lo) v = lo;
    if (v > hi) v = hi;
    return v;
}
static void wfStrokeColor(CGContextRef c, WFColor col, float a) {
    CGContextSetRGBStrokeColor(c, col.r, col.g, col.b, a);
}
static void wfFillColor(CGContextRef c, WFColor col, float a) {
    CGContextSetRGBFillColor(c, col.r, col.g, col.b, a);
}
static WFColor wfMix(WFColor a, WFColor b, float t) {
    return (WFColor){ a.r + (b.r-a.r)*t, a.g + (b.g-a.g)*t, a.b + (b.b-a.b)*t };
}

/* 弧采样点（y 向下数学，与 Pillow 完全一致；CTM 已翻转 y）。 */
static void wfArcPts(float r, int n, CGPoint *pts) {
    for (int i = 0; i <= n; i++) {
        float t = (float)i / (float)n;
        float a = (WF_A0 + (WF_A1-WF_A0)*t) * (float)M_PI / 180.0f;
        pts[i].x = WF_CX + r * cosf(a);
        pts[i].y = WF_CY + r * sinf(a);
    }
}
static void wfArcPath(CGContextRef c, float r, int n) {
    CGPoint pts[65];
    wfArcPts(r, n, pts);
    CGContextMoveToPoint(c, pts[0].x, pts[0].y);
    for (int i = 1; i <= n; i++) CGContextAddLineToPoint(c, pts[i].x, pts[i].y);
}

/* 单色弧（暗槽 / 发光底层 / 双弧细线）。 */
static void wfStrokeArcSolid(CGContextRef c, float r, float w, WFColor col,
                             float alpha, CGLineCap cap) {
    CGContextSaveGState(c);
    wfStrokeColor(c, col, alpha);
    CGContextSetLineWidth(c, w);
    CGContextSetLineCap(c, cap);
    wfArcPath(c, r, 48);
    CGContextStrokePath(c);
    CGContextRestoreGState(c);
}

/* 沿弧渐变粗弧：分段线段 + 圆头，颜色从 c0（左端）插值到 c1（右端）。 */
static void wfStrokeArcGradient(CGContextRef c, float r, float w,
                                WFColor c0, WFColor c1) {
    CGPoint pts[65];
    wfArcPts(r, 56, pts);
    CGContextSaveGState(c);
    CGContextSetLineWidth(c, w);
    CGContextSetLineCap(c, kCGLineCapRound);
    for (int i = 0; i < 56; i++) {
        float t = (float)i / 56.0f;
        WFColor col = wfMix(c0, c1, t);
        wfStrokeColor(c, col, 1.0f);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, pts[i].x, pts[i].y);
        CGContextAddLineToPoint(c, pts[i+1].x, pts[i+1].y);
        CGContextStrokePath(c);
    }
    CGContextRestoreGState(c);
}

/* 发光底层：同色粗弧 + 高斯阴影。 */
static void wfGlowArc(CGContextRef c, float r, float w, WFColor glow) {
    CGColorRef gc = CGColorCreateGenericRGB(glow.r, glow.g, glow.b, 0.85f);
    CGContextSaveGState(c);
    CGContextSetShadowWithColor(c, CGSizeMake(0, 0), 3.0f, gc);
    wfStrokeColor(c, glow, 0.9f);
    CGContextSetLineWidth(c, w * 1.7f);
    CGContextSetLineCap(c, kCGLineCapRound);
    wfArcPath(c, r, 48);
    CGContextStrokePath(c);
    CGContextRestoreGState(c);
    CGColorRelease(gc);
}

/* 像素弧：沿弧每 ~6.5° 一个方块。 */
static void wfPixelArc(CGContextRef c, float r, float w, WFColor c0, WFColor c1) {
    int n = (int)((WF_A1-WF_A0)/6.5f);
    CGContextSaveGState(c);
    for (int i = 0; i <= n; i++) {
        float t = (float)i / (float)n;
        float a = (WF_A0 + (WF_A1-WF_A0)*t) * (float)M_PI / 180.0f;
        float x = WF_CX + r*cosf(a), y = WF_CY + r*sinf(a);
        WFColor col = wfMix(c0, c1, t);
        float q = w * 1.15f;
        wfFillColor(c, col, 1.0f);
        CGContextFillRect(c, CGRectMake(x-q/2, y-q/2, q, q));
    }
    CGContextRestoreGState(c);
}

/* 虚线弧：沿弧间隔短划。 */
static void wfDashArc(CGContextRef c, float r, float w, WFColor c0, WFColor c1) {
    CGContextSaveGState(c);
    CGContextSetLineWidth(c, w);
    CGContextSetLineCap(c, kCGLineCapRound);
    float a = WF_A0;
    while (a < WF_A1) {
        float a2 = fminf(WF_A1, a + 8.0f);
        float t0 = (a-WF_A0)/(WF_A1-WF_A0), t1 = (a2-WF_A0)/(WF_A1-WF_A0);
        WFColor col = wfMix(c0, c1, (t0+t1)*0.5f);
        wfStrokeColor(c, col, 1.0f);
        CGContextBeginPath(c);
        for (int k = 0; k <= 6; k++) {
            float aa = (a + (a2-a)*(float)k/6.0f) * (float)M_PI/180.0f;
            float x = WF_CX + r*cosf(aa), y = WF_CY + r*sinf(aa);
            if (k == 0) CGContextMoveToPoint(c, x, y);
            else CGContextAddLineToPoint(c, x, y);
        }
        CGContextStrokePath(c);
        a += 14.0f;
    }
    CGContextRestoreGState(c);
}

/* 按主题样式画一道激活弧。 */
static void wfDrawActiveArc(CGContextRef c, const WFTheme *t, int k, int isOuter) {
    float r = WF_R[k];
    float w = WF_ARC_W;
    if (t->arc == WF_ARC_BOLD) w *= 1.35f;
    else if (t->arc == WF_ARC_THIN) w *= 0.72f;

    if (t->hasGlow && isOuter) wfGlowArc(c, r, w, t->glow);

    switch (t->arc) {
        case WF_ARC_PIXEL:
            wfPixelArc(c, r, w, t->c0, t->c1);
            break;
        case WF_ARC_DASH:
            wfDashArc(c, r, w, t->c0, t->c1);
            break;
        case WF_ARC_DOUBLE:
            wfStrokeArcGradient(c, r-2.0f, w*0.52f, t->c0, t->c1);
            wfStrokeArcGradient(c, r+2.0f, w*0.52f, t->c0, t->c1);
            break;
        case WF_ARC_FILL:
            wfStrokeArcSolid(c, r, w*2.4f, t->c1, 0.23f, kCGLineCapRound);
            wfStrokeArcGradient(c, r, w, t->c0, t->c1);
            break;
        default: /* ROUND / BOLD / THIN */
            wfStrokeArcGradient(c, r, w, t->c0, t->c1);
            break;
    }
}

/* 圆点（WiFi 开启即常亮）。 */
static void wfDrawDot(CGContextRef c, const WFTheme *t) {
    if (t->hasGlow) {
        CGColorRef gc = CGColorCreateGenericRGB(t->glow.r, t->glow.g, t->glow.b, 0.8f);
        CGContextSaveGState(c);
        CGContextSetShadowWithColor(c, CGSizeMake(0,0), 2.4f, gc);
        wfFillColor(c, t->c1, 1.0f);
        CGContextFillEllipseInRect(c, CGRectMake(WF_CX-WF_DOT_R, WF_CY-WF_DOT_R,
                                                 2*WF_DOT_R, 2*WF_DOT_R));
        CGContextRestoreGState(c);
        CGColorRelease(gc);
    }
    wfFillColor(c, t->c1, 1.0f);
    CGContextFillEllipseInRect(c, CGRectMake(WF_CX-WF_DOT_R, WF_CY-WF_DOT_R,
                                             2*WF_DOT_R, 2*WF_DOT_R));
}

/* ---------------- 底板 ---------------- */
static void wfPlateRR(CGContextRef c, const WFTheme *t) {
    CGRect box = CGRectMake(3, 3, WF_W-6, WF_H-6);
    float rad = wfClampf(t->rad, 0.0f, fminf(box.size.width, box.size.height)*0.5f);
    CGPathRef p = CGPathCreateWithRoundedRect(box, rad, rad, NULL);
    CGContextSaveGState(c);
    CGContextAddPath(c, p);
    CGContextClip(c);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = { t->pt.r,t->pt.g,t->pt.b,1.0f,
                        t->pb.r,t->pb.g,t->pb.b,1.0f };
    CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGContextDrawLinearGradient(c, g,
        CGPointMake(0, box.origin.y),
        CGPointMake(0, box.origin.y + box.size.height),
        kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(g);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(c);
    if (t->hasEdge) {
        CGContextSaveGState(c);
        CGContextAddPath(c, p);
        wfStrokeColor(c, t->pe, 1.0f);
        CGContextSetLineWidth(c, 1.6f);
        CGContextStrokePath(c);
        CGContextRestoreGState(c);
    }
    CGPathRelease(p);
}

static const CGPoint WF_POLY[8] = {
    {10,3},{62,3},{69,10},{69,44},{62,51},{10,51},{3,44},{3,10}
};
static void wfPlatePoly(CGContextRef c, const WFTheme *t) {
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, WF_POLY[0].x, WF_POLY[0].y);
    for (int i = 1; i < 8; i++) CGContextAddLineToPoint(c, WF_POLY[i].x, WF_POLY[i].y);
    CGContextClosePath(c);
    wfFillColor(c, t->pt, 1.0f);
    CGContextFillPath(c);
    if (t->hasEdge) {
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, WF_POLY[0].x, WF_POLY[0].y);
        for (int i = 1; i < 8; i++) CGContextAddLineToPoint(c, WF_POLY[i].x, WF_POLY[i].y);
        CGContextClosePath(c);
        wfStrokeColor(c, t->pe, 1.0f);
        CGContextSetLineWidth(c, 1.6f);
        CGContextStrokePath(c);
    }
}

/* ---------------- 装饰 ---------------- */
static void wfPolyFill(CGContextRef c, const CGPoint *p, int n, WFColor col) {
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, p[0].x, p[0].y);
    for (int i = 1; i < n; i++) CGContextAddLineToPoint(c, p[i].x, p[i].y);
    CGContextClosePath(c);
    wfFillColor(c, col, 1.0f);
    CGContextFillPath(c);
}
static void wfDecoBolt(CGContextRef c, float cx, float cy, float w, float h, WFColor col) {
    static const float q[7][2] = {
        {0.55f,0.0f},{0.12f,0.56f},{0.42f,0.56f},{0.30f,1.0f},
        {0.92f,0.38f},{0.60f,0.38f},{0.74f,0.0f} };
    CGPoint p[7];
    for (int i=0;i<7;i++)
        p[i]=(CGPoint){ cx+(q[i][0]-0.5f)*w, cy+(q[i][1]-0.5f)*h };
    wfPolyFill(c,p,7,col);
}
static void wfDecoStar(CGContextRef c, float cx, float cy, float r, WFColor col) {
    CGPoint p[10];
    for (int i=0;i<10;i++) {
        float rr = (i%2==0)?r:r*0.45f;
        float a = (-90.0f + i*36.0f)*(float)M_PI/180.0f;
        p[i]=(CGPoint){ cx+rr*cosf(a), cy+rr*sinf(a) };
    }
    wfPolyFill(c,p,10,col);
}
static void wfDecoHeart(CGContextRef c, float cx, float cy, float w, float h, WFColor col) {
    CGPoint p[40];
    for (int i=0;i<40;i++) {
        float t = 2.0f*(float)M_PI*i/40.0f;
        float x = 16.0f*powf(sinf(t),3.0f);
        float y = 13.0f*cosf(t)-5.0f*cosf(2*t)-2.0f*cosf(3*t)-cosf(4*t);
        p[i]=(CGPoint){ cx + x/16.0f*w*0.5f, cy - y/14.0f*h*0.5f };
    }
    wfPolyFill(c,p,40,col);
}
static void wfDecoRocket(CGContextRef c, float cx, float cy, float w, float h, WFColor col) {
    CGPoint body[5] = {
        {cx, cy-h/2},{cx+w*0.32f, cy-h*0.1f},{cx+w*0.32f, cy+h*0.28f},
        {cx-w*0.32f, cy+h*0.28f},{cx-w*0.32f, cy-h*0.1f} };
    wfPolyFill(c,body,5,col);
    wfFillColor(c,(WFColor){0.08f,0.09f,0.16f},1.0f);
    CGContextFillEllipseInRect(c, CGRectMake(cx-w*0.13f, cy-h*0.18f, w*0.26f, h*0.26f));
    CGPoint flame[3] = { {cx-w*0.18f,cy+h*0.28f},{cx,cy+h*0.62f},{cx+w*0.18f,cy+h*0.28f} };
    wfPolyFill(c,flame,3,WF_C(255,180,60));
}
static void wfDecoChip(CGContextRef c, float cx, float cy, float w, float h, WFColor col) {
    CGRect box = CGRectMake(cx-w/2, cy-h/2, w, h);
    CGPathRef p = CGPathCreateWithRoundedRect(box, 2.0f, 2.0f, NULL);
    CGContextAddPath(c,p); wfFillColor(c,col,1.0f); CGContextFillPath(c);
    CGPathRelease(p);
    CGContextSaveGState(c);
    wfStrokeColor(c,col,1.0f); CGContextSetLineWidth(c,1.3f);
    for (int i=0;i<3;i++) {
        float yy = cy - h*0.28f + i*h*0.28f;
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, cx-w/2-2.0f, yy); CGContextAddLineToPoint(c, cx-w/2, yy);
        CGContextMoveToPoint(c, cx+w/2, yy); CGContextAddLineToPoint(c, cx+w/2+2.0f, yy);
        CGContextStrokePath(c);
    }
    CGContextRestoreGState(c);
}
static void wfDecoRing(CGContextRef c, float cx, float cy, float r, WFColor col,
                       float width, int dash) {
    CGContextSaveGState(c);
    wfStrokeColor(c,col,0.85f);
    CGContextSetLineWidth(c,width);
    if (dash) {
        static const CGFloat dashes[2] = { 3.0, 3.0 };
        CGContextSetLineDash(c, 0, dashes, 2);
    }
    CGContextStrokeEllipseInRect(c, CGRectMake(cx-r,cy-r,2*r,2*r));
    CGContextRestoreGState(c);
}
static void wfDecoRadar(CGContextRef c, WFColor col) {
    wfDecoRing(c, WF_CX, 30.0f, 22.5f, col, 1.4f, 0);
    wfDecoRing(c, WF_CX, 30.0f, 16.5f, col, 1.0f, 1);
    CGContextSaveGState(c);
    wfStrokeColor(c,col,0.7f); CGContextSetLineWidth(c,1.5f);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c, WF_CX, 30.0f);
    CGContextAddLineToPoint(c, WF_CX+19.0f, 30.0f-19.0f);
    CGContextStrokePath(c);
    CGContextRestoreGState(c);
}
static void wfDecoFlower(CGContextRef c, float cx, float cy, WFColor col) {
    for (int i=0;i<5;i++) {
        float a = i*72.0f*(float)M_PI/180.0f;
        float x = cx+3.0f*cosf(a), y = cy+3.0f*sinf(a);
        wfFillColor(c,col,0.9f);
        CGContextFillEllipseInRect(c, CGRectMake(x-2.0f,y-2.0f,4.0f,4.0f));
    }
    wfFillColor(c,WF_C(255,220,120),1.0f);
    CGContextFillEllipseInRect(c, CGRectMake(cx-1.8f,cy-1.8f,3.6f,3.6f));
}
static void wfDecoSun(CGContextRef c, WFColor col) {
    (void)col; /* 太阳固定暖黄，贴合落日主题，不随弧色变化 */
    wfFillColor(c,WF_C(255,210,120),1.0f);
    CGContextFillEllipseInRect(c, CGRectMake(53,6,12,12));
    CGContextSaveGState(c);
    wfStrokeColor(c,WF_C(255,190,90),1.0f); CGContextSetLineWidth(c,1.3f);
    for (int i=0;i<8;i++) {
        float a = i*45.0f*(float)M_PI/180.0f;
        CGContextBeginPath(c);
        CGContextMoveToPoint(c, 59+6.5f*cosf(a), 12+6.5f*sinf(a));
        CGContextAddLineToPoint(c, 59+9.5f*cosf(a), 12+9.5f*sinf(a));
        CGContextStrokePath(c);
    }
    CGContextRestoreGState(c);
}
static void wfDecoBubble(CGContextRef c, WFColor col) {
    static const float b[3][3] = { {59,11,3.0f},{63,18,1.8f},{54,18,1.6f} };
    CGContextSaveGState(c);
    wfStrokeColor(c,col,0.85f); CGContextSetLineWidth(c,1.1f);
    for (int i=0;i<3;i++)
        CGContextStrokeEllipseInRect(c, CGRectMake(b[i][0]-b[i][2],b[i][1]-b[i][2],
                                                    2*b[i][2],2*b[i][2]));
    CGContextRestoreGState(c);
}
static void wfDrawDeco(CGContextRef c, const WFTheme *t) {
    WFColor col = t->c1;
    switch (t->deco) {
        case WF_DECO_BOLT:   wfDecoBolt(c,59,12,10,13,col); break;
        case WF_DECO_STAR:
            wfDecoStar(c,59,11,4.6f,col); wfDecoStar(c,13,11,3.2f,col); break;
        case WF_DECO_HEART:
            wfDecoHeart(c,13,12,8.5f,7.5f,col); wfDecoHeart(c,59,12,6.5f,5.8f,col); break;
        case WF_DECO_ROCKET: wfDecoRocket(c,59,12,8.5f,12.5f,col); break;
        case WF_DECO_CHIP:    wfDecoChip(c,36,9,11,7,col); break;
        case WF_DECO_RING:    wfDecoRing(c,WF_CX,30,22.5f,col,1.5f,1); break;
        case WF_DECO_RADAR:   wfDecoRadar(c,col); break;
        case WF_DECO_FLOWER:  wfDecoFlower(c,59,12,col); break;
        case WF_DECO_SUN:     wfDecoSun(c,col); break;
        case WF_DECO_BUBBLE:  wfDecoBubble(c,col); break;
        default: break;
    }
}

/* ---------------- 主题整体绘制（CTM 已进入 72x54、y 向下） ---------------- */
static void wfDrawTheme(CGContextRef c, const WFTheme *t, int activeBars) {
    /* 1. 底板 */
    if (t->plate == WF_PLATE_RR) wfPlateRR(c, t);
    else if (t->plate == WF_PLATE_POLY) wfPlatePoly(c, t);

    /* 2. 三道暗槽弧（未激活） */
    float dimW = WF_ARC_W * (t->arc==WF_ARC_BOLD ? 1.25f : 1.0f);
    for (int k=0;k<3;k++)
        wfStrokeArcSolid(c, WF_R[k], dimW, t->c1, 0.12f, kCGLineCapRound);

    /* 3. 激活弧：从内向外 */
    for (int k=0;k<activeBars;k++)
        wfDrawActiveArc(c, t, k, k==activeBars-1);

    /* 4. 圆点常亮 */
    wfDrawDot(c, t);

    /* 5. 装饰 */
    wfDrawDeco(c, t);
}

/* ---------------- 对外入口 ---------------- */
const char *JBWifiStyleName(int style) {
    if (style < 0 || style >= JB_WIFI_STYLE_COUNT) style = 0;
    return WF_THEMES[style].name;
}
const char *JBWifiStyleDesc(int style) {
    if (style < 0 || style >= JB_WIFI_STYLE_COUNT) style = 0;
    return WF_THEMES[style].desc;
}

void JBWifiDraw(CGContextRef ctx, CGRect rect, int style, int activeBars, int dark) {
    (void)dark;
    if (!ctx || rect.size.width <= 0.0f || rect.size.height <= 0.0f) return;
    style = wfClampi(style, 0, JB_WIFI_STYLE_COUNT-1);
    activeBars = wfClampi(activeBars, 0, 3);

    float s = fminf(rect.size.width / WF_W, rect.size.height / WF_H);
    if (!isfinite(s) || s <= 0.0f) s = 1.0f;
    float dw = WF_W * s, dh = WF_H * s;
    float tx = rect.origin.x + (rect.size.width - dw) * 0.5f;
    float ty = rect.origin.y + (rect.size.height - dh) * 0.5f;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, tx, ty);
    CGContextScaleCTM(ctx, s, s);
    CGContextTranslateCTM(ctx, 0.0f, WF_H);
    CGContextScaleCTM(ctx, 1.0f, -1.0f);
    wfDrawTheme(ctx, &WF_THEMES[style], activeBars);
    CGContextRestoreGState(ctx);
}

CGImageRef JBWifiCreateImage(int style, int activeBars,
                             double wPt, double hPt, double scale) {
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
    JBWifiDraw(ctx, CGRectMake(0,0,wPt,hPt), style, activeBars, 0);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

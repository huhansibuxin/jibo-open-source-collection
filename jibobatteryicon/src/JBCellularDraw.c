/*
 * JBCellularDraw.c —— 季伯蜂窝图标 · 25 款网络制式徽章的纯 CoreGraphics 矢量绘制
 *
 * 设计权威来源：tools/render_cellular_preview.py（v4 定稿，已发用户确认）。
 * 本文件只依赖 CoreGraphics + CoreText（纯 C），同时被 SpringBoard 主 dylib 与
 * Preferences 设置 dylib 编译，保证「设置页卡片预览」和「状态栏真机渲染」同一套
 * 几何/配色，所见即所得。后期加款：在 JBCellularStyleName/Desc 表、cellDrawStyle
 * 的 switch 里各加一项即可，设置页网格与 SB hook 都按 JB_CELLULAR_STYLE_COUNT 自动扩展。
 *
 * 坐标系：统一在 120 x 64 设计盒里绘制，JBCellularDraw 做等比 fit 并翻转 y 轴，
 * 使本文件内所有坐标都与 Pillow 脚本一致（原点左上、y 向下）。
 *
 * 渐变方向（重要，勿“修正”）：Pillow 脚本 vgrad/grad_text 的循环是
 *   t = yy/(h-1); color = c_bot + (c_top-c_bot)*t，yy=0 为图像顶部，
 * 因此【视觉顶部 = 调用时的 bot 实参，视觉底部 = top 实参】。C 复刻严格保持同一方向，
 * 以和用户已确认的设计稿成图一致；若日后要统一改成“上浅下深”，只改 cellVGrad 与
 * cellText 里 comps/渐变轴两处即可。
 *
 * 文字：蜂窝是“文字徽章”，必须画 5G/4G/LTE/5GA。用 CoreText C API 渲染，
 * 文本与字体名一律 CFStringCreateWithCString 从 C 字符串运行时创建（不用 CFSTR 字面量，
 * 符合 SB 侧约束）；在已翻转 y 的坐标系里，cellText 内部再做一次局部翻转让文字正向。
 */

#include "JBCellularDraw.h"
#include <CoreText/CoreText.h>
#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ---------------- 设计盒几何（与 render_cellular_preview.py 一致） ---------------- */
#define CELL_W      120.0
#define CELL_H      64.0
/* 统一胶囊底板 PB=(10,13,110,51)（Pillow 为 x0,y0,x1,y1），换算成 x,y,w,h */
#define PB_X        10.0
#define PB_Y        13.0
#define PB_W        100.0
#define PB_H        38.0
#define PB_R        18.0

/* ---------------- 基础安全 helper（真机 CGPathAddRoundedRect 断言教训） ---------------- */

static void cellFillRGB(CGContextRef c, double r, double g, double b, double a) {
    CGContextSetRGBFillColor(c, r, g, b, a);
}
static void cellStrokeRGB(CGContextRef c, double r, double g, double b, double a) {
    CGContextSetRGBStrokeColor(c, r, g, b, a);
}

/* 圆角矩形路径：finite 校验 + 正尺寸 + 半径 clamp 到短边一半，杜绝 _CGHandleAssert→SIGABRT */
static void cellAddRoundRect(CGContextRef c, double x, double y, double w, double h, double r) {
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

static void cellFillRR(CGContextRef c, double x, double y, double w, double h, double r,
                       double r_, double g, double b, double a) {
    cellAddRoundRect(c, x, y, w, h, r);
    cellFillRGB(c, r_, g, b, a);
    CGContextFillPath(c);
}

static void cellStrokeRR(CGContextRef c, double x, double y, double w, double h, double r,
                         double r_, double g, double b, double a, double lw) {
    cellAddRoundRect(c, x, y, w, h, r);
    cellStrokeRGB(c, r_, g, b, a);
    CGContextSetLineWidth(c, lw);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextStrokePath(c);
}

/* 圆角矩形内竖向渐变。参数顺序与 Pillow vgrad 完全一致（top 在前、bot 在后），
 * 但按脚本实际渲染方向：视觉顶部(y) = bot，视觉底部(y+h) = top。 */
static void cellGradRR(CGContextRef c, double x, double y, double w, double h, double r,
                       const double top[3], const double bot[3], double alpha) {
    if (!top || !bot) return;
    if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) || w <= 0 || h <= 0) return;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    /* location0=startPoint(视觉顶) 放 bot；location1=endPoint(视觉底) 放 top */
    CGFloat comps[8] = {
        bot[0], bot[1], bot[2], alpha,
        top[0], top[1], top[2], alpha
    };
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGColorSpaceRelease(cs);
    if (!grad) return;
    CGContextSaveGState(c);
    cellAddRoundRect(c, x, y, w, h, r);
    CGContextClip(c);
    CGContextDrawLinearGradient(c, grad, CGPointMake(x, y), CGPointMake(x, y + h), 0);
    CGContextRestoreGState(c);
    CGGradientRelease(grad);
}

/* 椭圆填充（逻辑坐标 y 向下，cx/cy 为中心，rx/ry 为半径） */
static void cellEllipse(CGContextRef c, double cx, double cy, double rx, double ry,
                        double r_, double g, double b, double a) {
    if (rx <= 0 || ry <= 0) return;
    cellFillRGB(c, r_, g, b, a);
    CGContextFillEllipseInRect(c, CGRectMake(cx - rx, cy - ry, rx * 2.0, ry * 2.0));
}

/* 椭圆描边 */
static void cellStrokeEllipse(CGContextRef c, double cx, double cy, double rx, double ry,
                               double r_, double g, double b, double a, double lw) {
    if (rx <= 0 || ry <= 0) return;
    CGContextSaveGState(c);
    cellStrokeRGB(c, r_, g, b, a);
    CGContextSetLineWidth(c, lw);
    CGContextStrokeEllipseInRect(c, CGRectMake(cx - rx, cy - ry, rx * 2.0, ry * 2.0));
    CGContextRestoreGState(c);
}

/* 多边形（扁平点数组 [x0,y0,x1,y1,...]，n=点数），可同时填充+描边 */
static void cellPoly(CGContextRef c, const double *pts, int n,
                     const double fill[3], double fa,
                     const double stroke[3], double sa, double lw) {
    if (!pts || n < 3) return;
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, NULL, pts[0], pts[1]);
    for (int i = 1; i < n; i++) CGPathAddLineToPoint(p, NULL, pts[2 * i], pts[2 * i + 1]);
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    if (fill) cellFillRGB(c, fill[0], fill[1], fill[2], fa);
    if (stroke) {
        cellStrokeRGB(c, stroke[0], stroke[1], stroke[2], sa);
        CGContextSetLineWidth(c, lw);
        CGContextSetLineJoin(c, kCGLineJoinRound);
    }
    if (fill && stroke) CGContextDrawPath(c, kCGPathFillStroke);
    else if (fill) CGContextDrawPath(c, kCGPathFill);
    else if (stroke) CGContextDrawPath(c, kCGPathStroke);
    CGPathRelease(p);
}

/* 折线（不闭合），pts 扁平数组 */
static void cellLine(CGContextRef c, const double *pts, int n,
                     double r_, double g, double b, double a, double lw) {
    if (!pts || n < 2) return;
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathMoveToPoint(p, NULL, pts[0], pts[1]);
    for (int i = 1; i < n; i++) CGPathAddLineToPoint(p, NULL, pts[2 * i], pts[2 * i + 1]);
    CGContextAddPath(c, p);
    cellStrokeRGB(c, r_, g, b, a);
    CGContextSetLineWidth(c, lw);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextStrokePath(c);
    CGPathRelease(p);
}

/* 五角星（外半径 r，内半径 0.45r，尖朝上），与 Pillow star() 一致 */
static void cellStar(CGContextRef c, double cx, double cy, double r,
                     double r_, double g, double b, double a) {
    if (r <= 0) return;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int i = 0; i < 10; i++) {
        double rr = (i % 2 == 0) ? r : r * 0.45;
        double ang = (-90.0 + i * 36.0) * M_PI / 180.0;
        double px = cx + rr * cos(ang);
        double py = cy + rr * sin(ang);
        if (i == 0) CGPathMoveToPoint(p, NULL, px, py);
        else CGPathAddLineToPoint(p, NULL, px, py);
    }
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    cellFillRGB(c, r_, g, b, a);
    CGContextFillPath(c);
    CGPathRelease(p);
}

/* 心形（参数方程 40 点），与 Pillow draw_heart() 一致；stroke 非 NULL 时描边 */
static void cellHeart(CGContextRef c, double cx, double cy, double w, double h,
                      const double fill[3], const double stroke[3], double sw) {
    if (w <= 0 || h <= 0 || !fill) return;
    CGMutablePathRef p = CGPathCreateMutable();
    for (int i = 0; i < 40; i++) {
        double t = 2.0 * M_PI * i / 40.0;
        double s = sin(t), ct = cos(t);
        double x = 16.0 * s * s * s;
        double y = 13.0 * ct - 5.0 * cos(2 * t) - 2.0 * cos(3 * t) - cos(4 * t);
        double px = cx + x / 16.0 * w * 0.5;
        double py = cy - y / 14.0 * h * 0.5; /* y 向下坐标系，沿用脚本负号 */
        if (i == 0) CGPathMoveToPoint(p, NULL, px, py);
        else CGPathAddLineToPoint(p, NULL, px, py);
    }
    CGPathCloseSubpath(p);
    CGContextAddPath(c, p);
    cellFillRGB(c, fill[0], fill[1], fill[2], 1.0);
    if (stroke && sw > 0) {
        cellStrokeRGB(c, stroke[0], stroke[1], stroke[2], 1.0);
        CGContextSetLineWidth(c, sw);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextDrawPath(c, kCGPathFillStroke);
    } else {
        CGContextFillPath(c);
    }
    CGPathRelease(p);
}

/* 闪电（7 点归一化多边形），与 Pillow bolt() 一致 */
static void cellBolt(CGContextRef c, double cx, double cy, double w, double h,
                     const double fill[3], const double stroke[3]) {
    static const double N[7][2] = {
        {0.55, 0.00}, {0.12, 0.56}, {0.42, 0.56}, {0.30, 1.00},
        {0.92, 0.38}, {0.60, 0.38}, {0.74, 0.00}
    };
    double pts[14];
    for (int i = 0; i < 7; i++) {
        pts[2 * i]     = cx + (N[i][0] - 0.5) * w;
        pts[2 * i + 1] = cy + (N[i][1] - 0.5) * h;
    }
    cellPoly(c, pts, 7, fill, 1.0, stroke, 1.0, 1.5);
}

/* 统一胶囊底板 PB=(10,13,100,38)，r 默认 18。
 * 优先渐变（gradTop/gradBot 非空），否则纯色 fill；edge 非空时描边。 */
static void cellPlate(CGContextRef c, double r,
                      const double fill[3],
                      const double gradTop[3], const double gradBot[3],
                      const double edge[3], double ew) {
    if (gradTop && gradBot) {
        cellGradRR(c, PB_X, PB_Y, PB_W, PB_H, r, gradTop, gradBot, 1.0);
    } else if (fill) {
        cellFillRR(c, PB_X, PB_Y, PB_W, PB_H, r, fill[0], fill[1], fill[2], 1.0);
    }
    if (edge && ew > 0) {
        cellStrokeRR(c, PB_X, PB_Y, PB_W, PB_H, r, edge[0], edge[1], edge[2], 1.0, ew);
    }
}

/* ---------------- CoreText 文字（渐变填充 + 描边 + 可选发光） ---------------- */

/* 在“已翻转 y（原点左上、y 向下）”的设计坐标系里，以 (cx,cy) 为文字中心绘制。
 * top/bot 沿用 Pillow grad_text 的参数语义（视觉顶=bot、视觉底=top，见文件头说明）。
 * stroke 非空且 sw>0 时先画深色描边；glow 非空且 gb>0 时先画外发光底层。 */
static void cellText(CGContextRef c, const char *utf8, double cx, double cy, double size,
                     const double top[3], const double bot[3],
                     const double stroke[3], double sw,
                     const double glow[3], double gb) {
    if (!utf8 || !*utf8 || size <= 0) return;

    CFStringRef str = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    if (!str) return;
    CFStringRef fontName = CFStringCreateWithCString(NULL, "Helvetica-Bold",
                                                     kCFStringEncodingUTF8);
    CTFontRef font = fontName ? CTFontCreateWithName(fontName, size, NULL) : NULL;
    if (fontName) CFRelease(fontName);
    if (!font) { CFRelease(str); return; }

    CFTypeRef keys[1] = { kCTFontAttributeName };
    CFTypeRef vals[1] = { font };
    CFDictionaryRef attr = CFDictionaryCreate(NULL, keys, vals, 1,
                            &kCFTypeDictionaryKeyCallBacks,
                            &kCFTypeDictionaryValueCallBacks);
    CFAttributedStringRef as = CFAttributedStringCreate(NULL, str, attr);
    CTLineRef line = as ? CTLineCreateWithAttributedString(as) : NULL;

    if (line) {
        CGFloat ascent = 0, descent = 0, leading = 0;
        double width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading);

        CGContextSaveGState(c);
        /* 局部翻转：原点移到文字中心，y 改为向上，CoreText 才能正向绘制 */
        CGContextTranslateCTM(c, cx, cy);
        CGContextScaleCTM(c, 1.0, -1.0);
        CGFloat bx = (CGFloat)(-width * 0.5);
        CGFloat by = (CGFloat)((descent - ascent) * 0.5); /* 让字形视觉中心对齐原点 */
        CGContextSetTextPosition(c, bx, by);

        /* 关键：CTLineDraw 会把 context 的 text position 推进到行尾，而多层绘制时
         * Save/Restore 对该位置的恢复并不可靠；发光/描边/渐变填充每一层都必须在
         * CTLineDraw 前显式重新定位到同一原点 (bx,by)，否则后一层会整体右移一个
         * 字宽，表现为徽章里出现两个错开的“5G”重影（1.0.34 真机反馈）。 */

        /* 1) 外发光底层：同色填充文字 + 柔和 shadow（shadow 由 context retain，用完即 release） */
        if (glow && gb > 0) {
            CGContextSaveGState(c);
            CGContextSetTextPosition(c, bx, by);
            CGContextSetTextDrawingMode(c, kCGTextFill);
            cellFillRGB(c, glow[0], glow[1], glow[2], 1.0);
            CGColorRef gc = CGColorCreateGenericRGB(glow[0], glow[1], glow[2], 1.0);
            CGContextSetShadowWithColor(c, CGSizeMake(0, 0), (CGFloat)gb, gc);
            CGColorRelease(gc);
            CTLineDraw(line, c);
            CGContextRestoreGState(c);
        }

        /* 2) 描边底层（深色，保证小尺寸/任意壁纸上的笔画清晰） */
        if (stroke && sw > 0) {
            CGContextSaveGState(c);
            CGContextSetTextPosition(c, bx, by);
            CGContextSetTextDrawingMode(c, kCGTextStroke);
            cellStrokeRGB(c, stroke[0], stroke[1], stroke[2], 1.0);
            CGContextSetLineWidth(c, (CGFloat)sw);
            CGContextSetLineJoin(c, kCGLineJoinRound);
            CTLineDraw(line, c);
            CGContextRestoreGState(c);
        }

        /* 3) 渐变填充：先用文字路径建 clip，再在字形包围盒内画竖向渐变 */
        if (top && bot) {
            CGContextSaveGState(c);
            CGContextSetTextPosition(c, bx, by);
            CGContextSetTextDrawingMode(c, kCGTextClip);
            CTLineDraw(line, c);
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGFloat comps[8] = {
                bot[0], bot[1], bot[2], 1.0,
                top[0], top[1], top[2], 1.0
            };
            CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
            CGColorSpaceRelease(cs);
            if (grad) {
                CGContextDrawLinearGradient(c, grad,
                    CGPointMake(0, ascent), CGPointMake(0, -descent), 0);
                CGGradientRelease(grad);
            }
            CGContextRestoreGState(c);
        } else {
            /* 无渐变时用 top 纯色填充 */
            CGContextSaveGState(c);
            CGContextSetTextPosition(c, bx, by);
            CGContextSetTextDrawingMode(c, kCGTextFill);
            const double *fc = top ? top : bot;
            if (fc) cellFillRGB(c, fc[0], fc[1], fc[2], 1.0);
            CTLineDraw(line, c);
            CGContextRestoreGState(c);
        }

        CGContextRestoreGState(c); /* 局部翻转 */
    }

    if (line) CFRelease(line);
    if (as) CFRelease(as);
    if (attr) CFRelease(attr);
    CFRelease(font);
    CFRelease(str);
}

/* 与 Pillow word() 完全一致的字号/描边缩放：
 * 三字符（LTE/5GA）先 *0.80，再整体 *1.08；描边宽度 *0.72（防小尺寸糊笔画）。 */
static void cellWord(CGContextRef c, double cx, double cy, double size, const char *txt,
                     const double top[3], const double bot[3],
                     const double stroke[3], double sw,
                     const double glow[3], double gb) {
    if (!txt) return;
    double fs = size;
    if (strlen(txt) >= 3) fs *= 0.80;
    fs *= 1.08;
    double sw2 = sw * 0.72;
    cellText(c, txt, cx, cy, fs, top, bot, stroke, sw2, glow, gb);
}

/* 纯色文字（cyber 故障风三层错位用），无渐变无描边。
 * 必须显式给 attributed string 设 kCTForegroundColorAttributeName：
 * 仅靠 context fill color 经 CTLineDraw 着色在实测中不可靠（赛博三层回落默认黑）。 */
static void cellTextPlain(CGContextRef c, const char *utf8, double cx, double cy,
                          double size, const double col[3], double alpha) {
    if (!utf8 || !*utf8 || size <= 0 || !col) return;
    CFStringRef str = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    if (!str) return;
    CFStringRef fontName = CFStringCreateWithCString(NULL, "Helvetica-Bold",
                                                     kCFStringEncodingUTF8);
    CTFontRef font = fontName ? CTFontCreateWithName(fontName, size, NULL) : NULL;
    if (fontName) CFRelease(fontName);
    if (!font) { CFRelease(str); return; }
    CGColorRef fg = CGColorCreateGenericRGB(col[0], col[1], col[2], alpha);
    CFTypeRef keys[2] = { kCTFontAttributeName, kCTForegroundColorAttributeName };
    CFTypeRef vals[2] = { font, fg };
    CFDictionaryRef attr = CFDictionaryCreate(NULL, keys, vals, 2,
                            &kCFTypeDictionaryKeyCallBacks,
                            &kCFTypeDictionaryValueCallBacks);
    if (fg) CFRelease(fg);
    CFAttributedStringRef as = CFAttributedStringCreate(NULL, str, attr);
    CTLineRef line = as ? CTLineCreateWithAttributedString(as) : NULL;
    if (line) {
        CGFloat ascent = 0, descent = 0;
        double width = CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, cx, cy);
        CGContextScaleCTM(c, 1.0, -1.0);
        CGFloat px = (CGFloat)(-width * 0.5);
        CGFloat py = (CGFloat)((descent - ascent) * 0.5);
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

/* ---------------- 名字 / 描述表（与设计稿 25 款一一对应） ---------------- */

static const char *const CELL_NAMES[JB_CELLULAR_STYLE_COUNT] = {
    "霓虹能量", "糖果萌系", "爱心信号", "电摩速度", "像素复古",
    "赛博脉冲", "赤焰流光", "冰晶棱镜", "曜银金属", "星空极光",
    "朱砂祥云", "青花缠枝", "鎏金回纹", "水墨远山", "敦煌飞天",
    "森林叶脉", "海浪波纹", "落日余晖", "樱花纷飞", "薄荷气泡",
    "机甲装甲", "火箭升空", "能量核心", "雷达扫描", "宇航舷窗"
};
static const char *const CELL_DESCS[JB_CELLULAR_STYLE_COUNT] = {
    "深青底 · 青粉霓虹渐变字 · 发光",
    "粉橙糖果胶囊 · 白色高光 · 深粉描边",
    "深玫红底 · 双侧爱心 · 玫红渐变字",
    "黑底荧光绿切角 · 黄色闪电速度线",
    "深绿底 · 像素方块角 · GameBoy 绿字",
    "深紫切角 · 青×品红故障错位三层字",
    "深棕红底 · 三色火焰尖 · 金红渐变字",
    "深蓝底 · 冰蓝棱线 · 冰蓝渐变字",
    "银灰金属渐变 · 顶部高光 · 冷灰字",
    "深紫夜空 · 极光带与星点 · 白紫字",
    "朱砂红底 · 描金祥云 · 鎏金字",
    "白底青花 · 钴蓝缠枝小花 · 蓝字",
    "深褐底 · 鎏金回纹边 · 金字",
    "墨蓝底 · 远山剪影 · 灰白渐变字",
    "赭石底 · 石青飘带 · 米金渐变字",
    "深绿底 · 叶脉线条 · 嫩绿渐变字",
    "深蓝底 · 双层海浪波纹 · 冰蓝字",
    "深紫底 · 橙色落日圆 · 橙紫渐变字",
    "深玫底 · 五瓣樱花 · 粉白渐变字",
    "深绿底 · 薄荷气泡圈 · 薄荷绿字",
    "灰蓝装甲切角 · 四角铆钉 · 青字",
    "深蓝底 · 左侧火箭尾焰 · 白字",
    "深紫蓝底 · 双层能量环 · 青字",
    "深绿雷达屏 · 左侧扫描环 · 绿字",
    "深空蓝底 · 星点 · 银白渐变字"
};

const char *JBCellularStyleName(int style) {
    if (style < 0 || style >= JB_CELLULAR_STYLE_COUNT) return "";
    return CELL_NAMES[style];
}
const char *JBCellularStyleDesc(int style) {
    if (style < 0 || style >= JB_CELLULAR_STYLE_COUNT) return "";
    return CELL_DESCS[style];
}

/* ================= 第一套 · 经典五款（01-05） ================= */

/* 01 霓虹能量：深青底 + 青粉霓虹渐变字 + 发光 */
static void cellDraw01Neon(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){9/255.0,28/255.0,44/255.0}, NULL, NULL,
              (double[3]){45/255.0,212/255.0,191/255.0}, 2.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){120/255.0,240/255.0,225/255.0},
             (double[3]){244/255.0,114/255.0,182/255.0},
             (double[3]){6/255.0,18/255.0,30/255.0}, 1.4,
             (double[3]){80/255.0,200/255.0,255/255.0}, 4.0);
}

/* 02 糖果萌系：粉橙渐变胶囊 + 顶部白色高光 + 深粉粗描边 */
static void cellDraw02Candy(CGContextRef c, const char *t) {
    cellPlate(c, PB_R, NULL,
              (double[3]){255/255.0,170/255.0,200/255.0},
              (double[3]){244/255.0,114/255.0,160/255.0},
              (double[3]){159/255.0,18/255.0,57/255.0}, 2.6);
    cellEllipse(c, 60, 20.5, 30, 4.5, 1.0, 1.0, 1.0, 70.0/255.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){255/255.0,255/255.0,255/255.0},
             (double[3]){255/255.0,236/255.0,244/255.0},
             (double[3]){159/255.0,18/255.0,57/255.0}, 2.0, NULL, 0);
}

/* 03 爱心信号：深玫红底 + 双侧爱心 + 玫红渐变字 */
static void cellDraw03Heart(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){58/255.0,12/255.0,32/255.0}, NULL, NULL,
              (double[3]){244/255.0,63/255.0,94/255.0}, 2.0);
    cellHeart(c, 24, 32, 13, 13,
              (double[3]){251/255.0,113/255.0,133/255.0},
              (double[3]){159/255.0,18/255.0,57/255.0}, 1.4);
    cellHeart(c, 96, 32, 13, 13,
              (double[3]){251/255.0,113/255.0,133/255.0},
              (double[3]){159/255.0,18/255.0,57/255.0}, 1.4);
    cellWord(c, 60, 33, 38, t,
             (double[3]){255/255.0,183/255.0,200/255.0},
             (double[3]){225/255.0,29/255.0,72/255.0},
             (double[3]){60/255.0,8/255.0,24/255.0}, 1.4,
             (double[3]){244/255.0,63/255.0,94/255.0}, 3.5);
}

/* 04 电摩速度：黑底荧光绿切角 + 黄色闪电 + 速度线 */
static void cellDraw04Moto(CGContextRef c, const char *t) {
    static const double plate[12] = {
        14,15, 100,15, 107,22, 107,49, 21,49, 14,42
    };
    cellPoly(c, plate, 6,
             (double[3]){15/255.0,23/255.0,42/255.0}, 1.0,
             (double[3]){163/255.0,230/255.0,53/255.0}, 1.0, 2.4);
    cellBolt(c, 99, 24, 11, 14,
             (double[3]){250/255.0,204/255.0,21/255.0},
             (double[3]){15/255.0,23/255.0,42/255.0});
    cellWord(c, 57, 33, 36, t,
             (double[3]){217/255.0,249/255.0,157/255.0},
             (double[3]){101/255.0,163/255.0,13/255.0},
             (double[3]){15/255.0,23/255.0,42/255.0}, 1.4, NULL, 0);
    static const double speed[4] = {22,45, 38,40};
    cellLine(c, speed, 2, 1.0, 1.0, 1.0, 120.0/255.0, 1.5);
}

/* 05 像素复古：深绿底 + 四角像素块 + GameBoy 绿字 */
static void cellDraw05Pixel(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){14/255.0,38/255.0,14/255.0}, NULL, NULL,
              (double[3]){139/255.0,172/255.0,15/255.0}, 2.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){196/255.0,230/255.0,20/255.0},
             (double[3]){101/255.0,140/255.0,12/255.0},
             (double[3]){8/255.0,28/255.0,8/255.0}, 1.4, NULL, 0);
    static const double corners[4][2] = {{18,19},{102,19},{18,45},{102,45}};
    for (int i = 0; i < 4; i++) {
        cellFillRR(c, corners[i][0], corners[i][1], 3.4, 3.4, 0.5,
                   188/255.0, 224/255.0, 15/255.0, 1.0);
    }
}

/* ================= 第二套 · 潮酷材质（06-10） ================= */

/* 06 赛博脉冲：深紫切角 + 青×品红故障错位三层字 */
static void cellDraw06Cyber(CGContextRef c, const char *t) {
    static const double plate[14] = {
        14,15, 102,15, 108,21, 108,47, 16,47, 12,43, 12,21
    };
    cellPoly(c, plate, 7,
             (double[3]){30/255.0,27/255.0,75/255.0}, 1.0,
             (double[3]){232/255.0,121/255.0,249/255.0}, 1.0, 2.2);
    double fs = 38.0;
    if (strlen(t) >= 3) fs *= 0.80; /* cyber 原版未缩字，这里补 LTE 防溢出，5G 视觉不变 */
    cellTextPlain(c, t, 58.6, 33, fs, (double[3]){34/255.0,211/255.0,238/255.0}, 200.0/255.0);
    cellTextPlain(c, t, 61.4, 31, fs, (double[3]){232/255.0,121/255.0,249/255.0}, 200.0/255.0);
    cellTextPlain(c, t, 60.0, 32, fs, (double[3]){1.0,1.0,1.0}, 1.0);
}

/* 07 赤焰流光：深棕红底 + 三色火焰尖 + 金红渐变字 */
static void cellDraw07Flame(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){58/255.0,18/255.0,8/255.0}, NULL, NULL,
              (double[3]){249/255.0,115/255.0,22/255.0}, 2.0);
    static const double flames[3][3] = {
        {46, 9, 0}, {60, 12, 1}, {74, 8, 2}
    };
    static const double fcol[3][3] = {
        {253/255.0,224/255.0,71/255.0},
        {249/255.0,115/255.0,22/255.0},
        {220/255.0,38/255.0,38/255.0}
    };
    for (int i = 0; i < 3; i++) {
        double cx = flames[i][0], h = flames[i][1];
        double tri[6] = {cx-5,22, cx,22-h, cx+5,22};
        cellPoly(c, tri, 3, fcol[i], 1.0, NULL, 0, 0);
    }
    cellWord(c, 60, 36, 36, t,
             (double[3]){253/255.0,224/255.0,71/255.0},
             (double[3]){220/255.0,38/255.0,38/255.0},
             (double[3]){90/255.0,25/255.0,8/255.0}, 1.4,
             (double[3]){249/255.0,115/255.0,22/255.0}, 4.0);
}

/* 08 冰晶棱镜：深蓝底 + 冰蓝棱线 + 冰蓝渐变字 */
static void cellDraw08Ice(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){10/255.0,38/255.0,66/255.0}, NULL, NULL,
              (double[3]){56/255.0,189/255.0,248/255.0}, 2.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){224/255.0,242/255.0,254/255.0},
             (double[3]){56/255.0,189/255.0,248/255.0},
             (double[3]){8/255.0,32/255.0,58/255.0}, 1.4,
             (double[3]){125/255.0,211/255.0,252/255.0}, 3.5);
    static const double l1[6] = {30,22, 40,30, 36,42};
    static const double l2[6] = {90,22, 80,30, 84,42};
    cellLine(c, l1, 3, 1.0, 1.0, 1.0, 170.0/255.0, 1.3);
    cellLine(c, l2, 3, 1.0, 1.0, 1.0, 140.0/255.0, 1.3);
}

/* 09 曜银金属：银灰渐变 + 顶部高光 + 冷灰字 */
static void cellDraw09Metal(CGContextRef c, const char *t) {
    cellPlate(c, PB_R, NULL,
              (double[3]){71/255.0,85/255.0,105/255.0},
              (double[3]){30/255.0,41/255.0,59/255.0},
              (double[3]){203/255.0,213/255.0,225/255.0}, 2.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){248/255.0,250/255.0,252/255.0},
             (double[3]){148/255.0,163/255.0,184/255.0},
             (double[3]){15/255.0,23/255.0,42/255.0}, 1.6, NULL, 0);
    static const double hi[4] = {28,21, 92,21};
    cellLine(c, hi, 2, 1.0, 1.0, 1.0, 180.0/255.0, 1.4);
}

/* 10 星空极光：深紫夜空 + 两条极光带 + 星点 */
static void cellDraw10Starry(CGContextRef c, const char *t) {
    cellPlate(c, PB_R, NULL,
              (double[3]){49/255.0,46/255.0,129/255.0},
              (double[3]){30/255.0,27/255.0,75/255.0},
              (double[3]){129/255.0,140/255.0,248/255.0}, 2.0);
    static const double aur1[8] = {20,24, 44,20, 70,26, 100,21};
    static const double aur2[8] = {20,31, 44,27, 70,33, 100,28};
    cellLine(c, aur1, 4, 34/255.0,211/255.0,238/255.0, 110.0/255.0, 3.4);
    cellLine(c, aur2, 4, 167/255.0,139/255.0,250/255.0, 110.0/255.0, 3.4);
    static const double stars[4][3] = {{24,19,1.7},{96,45,1.5},{88,18,1.2},{30,46,1.2}};
    for (int i = 0; i < 4; i++)
        cellStar(c, stars[i][0], stars[i][1], stars[i][2], 1, 1, 1, 1.0);
    cellWord(c, 60, 34, 36, t,
             (double[3]){1.0,1.0,1.0},
             (double[3]){224/255.0,231/255.0,255/255.0},
             (double[3]){30/255.0,27/255.0,75/255.0}, 1.2, NULL, 0);
}

/* ================= 第三套 · 国潮东方（11-15） ================= */

/* 11 朱砂祥云：朱砂红底 + 描金祥云纹 + 鎏金字 */
static void cellDraw11Cinnabar(CGContextRef c, const char *t) {
    cellPlate(c, 15,
              (double[3]){190/255.0,45/255.0,38/255.0}, NULL, NULL,
              (double[3]){232/255.0,195/255.0,106/255.0}, 2.6);
    cellWord(c, 60, 33, 38, t,
             (double[3]){245/255.0,215/255.0,126/255.0},
             (double[3]){212/255.0,175/255.0,55/255.0},
             (double[3]){110/255.0,28/255.0,18/255.0}, 1.2, NULL, 0);
    for (int k = 0; k < 2; k++) {
        double cx = k == 0 ? 23 : 97;
        cellStrokeEllipse(c, cx, 46.5, 4.5, 3.5,
                          232/255.0, 195/255.0, 106/255.0, 220.0/255.0, 1.5);
        double ln[4] = {cx-5.5, 47, cx+5.5, 47};
        cellLine(c, ln, 2, 232/255.0, 195/255.0, 106/255.0, 220.0/255.0, 1.5);
    }
}

/* 12 青花缠枝：白底钴蓝 + 缠枝小花 + 蓝字 */
static void cellDraw12Bluewhite(CGContextRef c, const char *t) {
    cellPlate(c, 15,
              (double[3]){1.0,1.0,1.0}, NULL, NULL,
              (double[3]){29/255.0,78/255.0,216/255.0}, 2.6);
    cellWord(c, 60, 33, 38, t,
             (double[3]){30/255.0,64/255.0,175/255.0},
             (double[3]){29/255.0,78/255.0,216/255.0},
             (double[3]){1.0,1.0,1.0}, 0.6, NULL, 0);
    static const double flowers[2][2] = {{24,21},{96,45}};
    for (int f = 0; f < 2; f++) {
        double cx = flowers[f][0], cy = flowers[f][1];
        for (int k = 0; k < 5; k++) {
            double a = k * 72.0 * M_PI / 180.0;
            double px = cx + 2.6 * cos(a), py = cy + 2.6 * sin(a);
            cellEllipse(c, px, py, 1.5, 1.5,
                        29/255.0, 78/255.0, 216/255.0, 220.0/255.0);
        }
        cellEllipse(c, cx, cy, 1.3, 1.3, 29/255.0, 78/255.0, 216/255.0, 1.0);
    }
}

/* 13 鎏金回纹：深褐底 + 上下回纹方块 + 金字 */
static void cellDraw13Gold(CGContextRef c, const char *t) {
    cellPlate(c, 14,
              (double[3]){42/255.0,26/255.0,14/255.0}, NULL, NULL,
              (double[3]){212/255.0,175/255.0,55/255.0}, 2.4);
    for (int x = 20; x <= 100; x += 8) {
        cellFillRR(c, x, 16, 3, 3, 0.5, 212/255.0, 175/255.0, 55/255.0, 230.0/255.0);
        cellFillRR(c, x, 45, 3, 3, 0.5, 212/255.0, 175/255.0, 55/255.0, 230.0/255.0);
    }
    cellWord(c, 60, 33, 38, t,
             (double[3]){245/255.0,215/255.0,126/255.0},
             (double[3]){180/255.0,130/255.0,30/255.0},
             (double[3]){50/255.0,30/255.0,8/255.0}, 1.0, NULL, 0);
}

/* 14 水墨远山：墨蓝底 + 远山剪影 + 灰白渐变字 */
static void cellDraw14Ink(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){34/255.0,40/255.0,52/255.0}, NULL, NULL,
              (double[3]){120/255.0,128/255.0,140/255.0}, 2.0);
    static const double mountain[16] = {
        14,48, 30,38, 44,46, 58,36, 78,48, 106,40, 106,50, 14,50
    };
    cellPoly(c, mountain, 8,
             (double[3]){150/255.0,158/255.0,172/255.0}, 95.0/255.0, NULL, 0, 0);
    cellWord(c, 60, 30, 38, t,
             (double[3]){226/255.0,232/255.0,240/255.0},
             (double[3]){148/255.0,163/255.0,184/255.0},
             (double[3]){20/255.0,24/255.0,34/255.0}, 1.2, NULL, 0);
}

/* 15 敦煌飞天：赭石底 + 石青飘带 + 米金渐变字 */
static void cellDraw15Dunhuang(CGContextRef c, const char *t) {
    cellPlate(c, 15,
              (double[3]){170/255.0,78/255.0,12/255.0}, NULL, NULL,
              (double[3]){245/255.0,230/255.0,200/255.0}, 2.4);
    static const double ribbon[10] = {18,45, 40,40, 60,45, 82,40, 102,45};
    cellLine(c, ribbon, 5, 14/255.0,116/255.0,144/255.0, 235.0/255.0, 3.0);
    cellWord(c, 60, 31, 38, t,
             (double[3]){245/255.0,230/255.0,200/255.0},
             (double[3]){255/255.0,244/255.0,220/255.0},
             (double[3]){110/255.0,45/255.0,12/255.0}, 1.0, NULL, 0);
}

/* ================= 第四套 · 自然森系（16-20） ================= */

/* 16 森林叶脉：深绿底 + 叶脉线条 + 嫩绿渐变字 */
static void cellDraw16Forest(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){9/255.0,38/255.0,24/255.0}, NULL, NULL,
              (double[3]){34/255.0,197/255.0,94/255.0}, 2.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){134/255.0,239/255.0,172/255.0},
             (double[3]){22/255.0,163/255.0,74/255.0},
             (double[3]){6/255.0,30/255.0,16/255.0}, 1.4,
             (double[3]){34/255.0,197/255.0,94/255.0}, 3.0);
    static const double vein1[4] = {20,46, 32,37};
    static const double vein2[4] = {25,43, 23,39};
    cellLine(c, vein1, 2, 187/255.0,247/255.0,208/255.0, 220.0/255.0, 1.5);
    cellLine(c, vein2, 2, 187/255.0,247/255.0,208/255.0, 200.0/255.0, 1.1);
}

/* 17 海浪波纹：深蓝底 + 双层正弦浪线 + 冰蓝字 */
static void cellDraw17Wave(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){8/255.0,36/255.0,64/255.0}, NULL, NULL,
              (double[3]){56/255.0,189/255.0,248/255.0}, 2.0);
    cellWord(c, 60, 31, 38, t,
             (double[3]){125/255.0,211/255.0,252/255.0},
             (double[3]){3/255.0,105/255.0,161/255.0},
             (double[3]){6/255.0,28/255.0,52/255.0}, 1.4, NULL, 0);
    for (int k = 0; k < 2; k++) {
        double yy = k == 0 ? 45.0 : 49.0;
        double pts[64];
        int n = 0;
        for (int x = 14; x <= 106; x += 3) {
            pts[2 * n]     = (double)x;
            pts[2 * n + 1] = yy + 1.8 * sin(((double)x - 14.0) / 9.0);
            n++;
        }
        cellLine(c, pts, n, 186/255.0, 230/255.0, 253/255.0,
                 (k == 0 ? 230.0 : 170.0) / 255.0, 1.8);
    }
}

/* 18 落日余晖：深紫底 + 橙色落日圆 + 橙紫渐变字 */
static void cellDraw18Sunset(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){48/255.0,24/255.0,54/255.0}, NULL, NULL,
              (double[3]){251/255.0,146/255.0,60/255.0}, 2.0);
    cellEllipse(c, 60, 25, 10, 10, 251/255.0, 146/255.0, 60/255.0, 235.0/255.0);
    cellWord(c, 60, 36, 38, t,
             (double[3]){253/255.0,200/255.0,140/255.0},
             (double[3]){217/255.0,70/255.0,239/255.0},
             (double[3]){70/255.0,20/255.0,60/255.0}, 1.4,
             (double[3]){251/255.0,146/255.0,60/255.0}, 3.5);
}

/* 19 樱花纷飞：深玫底 + 三朵五瓣樱花 + 粉白渐变字 */
static void cellDraw19Sakura(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){58/255.0,18/255.0,44/255.0}, NULL, NULL,
              (double[3]){236/255.0,72/255.0,153/255.0}, 2.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){251/255.0,207/255.0,232/255.0},
             (double[3]){219/255.0,39/255.0,119/255.0},
             (double[3]){90/255.0,16/255.0,50/255.0}, 1.4, NULL, 0);
    static const double flowers[3][3] = {{22,21,3.6},{98,45,3.0},{98,20,2.4}};
    for (int f = 0; f < 3; f++) {
        double cx = flowers[f][0], cy = flowers[f][1], r = flowers[f][2];
        for (int k = 0; k < 5; k++) {
            double a = (k * 72.0 - 90.0) * M_PI / 180.0;
            double px = cx + r * 0.7 * cos(a);
            double py = cy + r * 0.7 * sin(a);
            cellEllipse(c, px, py, r * 0.55, r * 0.55,
                        244/255.0, 114/255.0, 182/255.0, 235.0/255.0);
        }
        cellEllipse(c, cx, cy, 0.9, 0.9, 253/255.0, 224/255.0, 71/255.0, 1.0);
    }
}

/* 20 薄荷气泡：深绿底 + 四个描边气泡圈 + 薄荷绿字 */
static void cellDraw20Mint(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){7/255.0,48/255.0,38/255.0}, NULL, NULL,
              (double[3]){16/255.0,185/255.0,129/255.0}, 2.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){167/255.0,243/255.0,208/255.0},
             (double[3]){5/255.0,150/255.0,105/255.0},
             (double[3]){4/255.0,40/255.0,30/255.0}, 1.4, NULL, 0);
    static const double bubbles[4][3] = {{21,21,3.2},{99,22,2.4},{95,46,2.8},{26,46,2.0}};
    for (int i = 0; i < 4; i++)
        cellStrokeEllipse(c, bubbles[i][0], bubbles[i][1],
                          bubbles[i][2], bubbles[i][2],
                          167/255.0, 243/255.0, 208/255.0, 230.0/255.0, 1.5);
}

/* ================= 第五套 · 机甲航天（21-25） ================= */

/* 21 机甲装甲：灰蓝切角装甲 + 四角铆钉 + 青字 */
static void cellDraw21Mecha(CGContextRef c, const char *t) {
    static const double plate[16] = {
        18,14, 102,14, 109,21, 109,43, 102,50, 18,50, 11,43, 11,21
    };
    cellPoly(c, plate, 8,
             (double[3]){71/255.0,85/255.0,105/255.0}, 1.0,
             (double[3]){15/255.0,23/255.0,42/255.0}, 1.0, 2.4);
    static const double rivets[4][2] = {{20,21},{100,21},{20,43},{100,43}};
    for (int i = 0; i < 4; i++)
        cellEllipse(c, rivets[i][0], rivets[i][1], 2, 2,
                    203/255.0, 213/255.0, 225/255.0, 1.0);
    cellWord(c, 60, 33, 36, t,
             (double[3]){165/255.0,243/255.0,252/255.0},
             (double[3]){34/255.0,211/255.0,238/255.0},
             (double[3]){8/255.0,47/255.0,73/255.0}, 1.2, NULL, 0);
}

/* 22 火箭升空：深蓝底 + 左侧火箭（箭体/舷窗/尾焰）+ 白字 */
static void cellDraw22Rocket(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){15/255.0,23/255.0,42/255.0}, NULL, NULL,
              (double[3]){148/255.0,163/255.0,184/255.0}, 2.0);
    static const double body[12] = {24,20, 32,26, 32,40, 24,46, 16,40, 16,26};
    cellPoly(c, body, 6,
             (double[3]){226/255.0,232/255.0,240/255.0}, 1.0,
             (double[3]){15/255.0,23/255.0,42/255.0}, 1.0, 1.3);
    cellEllipse(c, 24, 31, 3, 3, 56/255.0, 189/255.0, 248/255.0, 1.0);
    static const double flame[6] = {20,46, 24,53, 28,46};
    cellPoly(c, flame, 3,
             (double[3]){251/255.0,146/255.0,60/255.0}, 1.0, NULL, 0, 0);
    cellWord(c, 68, 33, 36, t,
             (double[3]){1.0,1.0,1.0},
             (double[3]){226/255.0,232/255.0,240/255.0},
             (double[3]){15/255.0,23/255.0,42/255.0}, 1.0, NULL, 0);
}

/* 23 能量核心：深紫蓝底 + 双层能量环 + 青字 */
static void cellDraw23Core(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){24/255.0,22/255.0,66/255.0}, NULL, NULL,
              (double[3]){103/255.0,232/255.0,249/255.0}, 2.0);
    static const double rings[2][2] = {{28,70},{20,110}};
    for (int i = 0; i < 2; i++)
        cellStrokeEllipse(c, 60, 34, rings[i][0], rings[i][0] * 0.6,
                          103/255.0, 232/255.0, 249/255.0,
                          rings[i][1] / 255.0, 1.5);
    cellWord(c, 60, 34, 36, t,
             (double[3]){207/255.0,250/255.0,254/255.0},
             (double[3]){34/255.0,211/255.0,238/255.0},
             (double[3]){8/255.0,47/255.0,73/255.0}, 1.0,
             (double[3]){34/255.0,211/255.0,238/255.0}, 3.5);
}

/* 24 雷达扫描：深绿雷达屏 + 左侧三圈扫描环 + 扫描线 + 绿字 */
static void cellDraw24Radar(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){5/255.0,46/255.0,22/255.0}, NULL, NULL,
              (double[3]){74/255.0,222/255.0,128/255.0}, 2.0);
    static const int radii[3] = {9, 15, 21};
    for (int i = 0; i < 3; i++)
        cellStrokeEllipse(c, 27, 32, radii[i] * 0.5, radii[i] * 0.5,
                          74/255.0, 222/255.0, 128/255.0, 120.0/255.0, 1.1);
    static const double sweep[4] = {27,32, 38,23};
    cellLine(c, sweep, 2, 74/255.0, 222/255.0, 128/255.0, 220.0/255.0, 1.5);
    cellWord(c, 68, 33, 36, t,
             (double[3]){187/255.0,247/255.0,208/255.0},
             (double[3]){34/255.0,197/255.0,94/255.0},
             (double[3]){5/255.0,46/255.0,22/255.0}, 1.0, NULL, 0);
}

/* 25 宇航舷窗：深空蓝底 + 星点 + 银白渐变字 */
static void cellDraw25Space(CGContextRef c, const char *t) {
    cellPlate(c, PB_R,
              (double[3]){11/255.0,30/255.0,63/255.0}, NULL, NULL,
              (double[3]){148/255.0,163/255.0,184/255.0}, 2.4);
    static const double stars[4][3] = {{22,20,1.5},{98,45,1.3},{94,19,1.1},{26,45,1.1}};
    for (int i = 0; i < 4; i++)
        cellStar(c, stars[i][0], stars[i][1], stars[i][2], 1, 1, 1, 1.0);
    cellWord(c, 60, 33, 38, t,
             (double[3]){1.0,1.0,1.0},
             (double[3]){191/255.0,219/255.0,254/255.0},
             (double[3]){15/255.0,23/255.0,42/255.0}, 1.0, NULL, 0);
}

/* ---------------- 主题分发 ---------------- */

/* 调用前 CTM 必须已进入「120x64 设计盒、原点左上、y 向下」坐标系。 */
static void cellDrawStyle(CGContextRef ctx, int style, const char *text) {
    switch (style) {
        case 0:  cellDraw01Neon(ctx, text); break;
        case 1:  cellDraw02Candy(ctx, text); break;
        case 2:  cellDraw03Heart(ctx, text); break;
        case 3:  cellDraw04Moto(ctx, text); break;
        case 4:  cellDraw05Pixel(ctx, text); break;
        case 5:  cellDraw06Cyber(ctx, text); break;
        case 6:  cellDraw07Flame(ctx, text); break;
        case 7:  cellDraw08Ice(ctx, text); break;
        case 8:  cellDraw09Metal(ctx, text); break;
        case 9:  cellDraw10Starry(ctx, text); break;
        case 10: cellDraw11Cinnabar(ctx, text); break;
        case 11: cellDraw12Bluewhite(ctx, text); break;
        case 12: cellDraw13Gold(ctx, text); break;
        case 13: cellDraw14Ink(ctx, text); break;
        case 14: cellDraw15Dunhuang(ctx, text); break;
        case 15: cellDraw16Forest(ctx, text); break;
        case 16: cellDraw17Wave(ctx, text); break;
        case 17: cellDraw18Sunset(ctx, text); break;
        case 18: cellDraw19Sakura(ctx, text); break;
        case 19: cellDraw20Mint(ctx, text); break;
        case 20: cellDraw21Mecha(ctx, text); break;
        case 21: cellDraw22Rocket(ctx, text); break;
        case 22: cellDraw23Core(ctx, text); break;
        case 23: cellDraw24Radar(ctx, text); break;
        case 24: cellDraw25Space(ctx, text); break;
        default: cellDraw01Neon(ctx, text); break;
    }
}

/* ---------------- 主绘制入口 ---------------- */

void JBCellularDraw(CGContextRef ctx, CGRect rect, int style,
                    const char *networkText, int dark) {
    (void)dark;
    if (!ctx || rect.size.width <= 0.0 || rect.size.height <= 0.0) return;
    if (style < 0 || style >= JB_CELLULAR_STYLE_COUNT) style = 0;
    const char *txt = (networkText && *networkText) ? networkText : "5G";

    /* 120x64 设计盒等比 fit 到 rect 并居中 */
    double s = fmin(rect.size.width / CELL_W, rect.size.height / CELL_H);
    if (!isfinite(s) || s <= 0.0) s = 1.0;
    double dw = CELL_W * s, dh = CELL_H * s;
    double tx = rect.origin.x + (rect.size.width - dw) * 0.5;
    double ty = rect.origin.y + (rect.size.height - dh) * 0.5;

    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, tx, ty);
    CGContextScaleCTM(ctx, s, s);
    /* 翻转 y：之后所有坐标都按 Pillow 设计稿（原点左上、y 向下）书写 */
    CGContextTranslateCTM(ctx, 0.0, CELL_H);
    CGContextScaleCTM(ctx, 1.0, -1.0);

    cellDrawStyle(ctx, style, txt);

    CGContextRestoreGState(ctx);
}

/* ---------------- 位图导出（SB layer.contents / 设置页 UIImageView 共用） ---------------- */

CGImageRef JBCellularCreateImage(int style, const char *networkText,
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

    CGContextScaleCTM(ctx, scale, scale); /* 之后用 pt 坐标 */
    JBCellularDraw(ctx, CGRectMake(0.0, 0.0, wPt, hPt), style, networkText, 0);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

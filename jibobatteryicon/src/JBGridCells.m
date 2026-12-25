/* 1.0.30 图形化设置页（只在 Preferences 进程里跑）
 *
 * 三条铁律，全是被真机崩溃教出来的：
 * ① 不定义任何 @interface/@implementation：设置页 dylib 的 arm64e 切片是
 *    Linux clang 的旧 ABI，镜像里带 ObjC 类数据会在 dlopen→map_images→readClass
 *    阶段 SIGBUS(0x105)。类一律 objc_allocateClassPair 运行时建。
 * ② 不用任何 ObjC 字面量：@"..." 与 @[...] 在本工具链产物里 isa 修不好，
 *    一旦对它发消息就 SIGBUS（三次崩溃故障地址都是同一个 0xdac11950）。
 *    字符串一律 CFStringCreateWithCString，消息一律 sel_registerName + objc_msgSend。
 * ③ 不用 block。
 *
 * 绘制方式：不靠自定义 cell 类（PSListController 在 iOS 16.5 上不实例化它），
 * 而是钩 cellForRow 拿到真 cell，把子视图铺到它的 contentView 上。
 */

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <math.h>
#include <string.h>
#include <stdio.h>
#include <notify.h>

#include "JBIconCore.h"
#include "JBSignalDraw.h"
#include "JBCellularDraw.h"
#include "JBWifiDraw.h"
#include "JBDuoDraw.h"
#include "JBBridge.h"

static const CGFloat JBThemePalette[9][3] = {
    {0.180, 0.810, 0.340}, {0.302, 0.878, 0.561}, {0.353, 0.784, 0.980},
    {1.000, 0.690, 0.227}, {0.690, 0.549, 1.000}, {0.960, 0.310, 0.150},
    {0.062, 0.062, 0.072}, {0.640, 0.670, 0.720}, {0.980, 0.630, 0.720}
};

static const char *JBShapeNameUTF8[35] = {"骨形", "胶囊", "圆角方", "心形", "糖果",
                                          "火麒麟", "雷神 M4A1", "幻神 M200", "沙鹰", "军铲",
                                          "东风-5B", "东风-41", "东风-17", "东风-26", "东风-100",
                                          "歼-20", "歼-16", "歼-10C", "歼-35", "歼-15",
                                          "055 大驱", "福建舰", "075 两攻", "094 潜艇", "022 艇",
                                          "笑脸", "眨眼", "爱心眼", "墨镜", "困困",
                                          "黑骑士", "九号", "小牛", "极核", "雅迪"};
/* 形状卡七个分组，每组分五个 */
static const char *JBGroupNameUTF8[7] = {"几何", "可爱", "穿越火线", "东风", "战机", "海军", "外卖车"};
static const char *JBSpinWhenName[5] = {"常亮", "仅充电时", "仅低电量", "充满脉冲", "关闭"};
static const char *JBSpinAxisName[2] = {"3D 翻面", "平面自转"};
static const char *JBThemeNameUTF8[9] = {"经典绿", "薄荷绿", "冰川蓝", "琥珀橙", "葡萄紫",
                                        "熔岩", "曜石黑", "钛银灰", "樱花粉"};
static const int JBShapeIDs[35] = {
    0, 1, 2, 3, 4,          /* 几何 */
    25, 26, 27, 28, 29,     /* 可爱 */
    5, 6, 7, 8, 9,          /* 穿越火线 */
    10, 11, 12, 13, 14,     /* 东风 */
    15, 16, 17, 18, 19,     /* 战机 */
    20, 21, 22, 23, 24,     /* 海军 */
    30, 31, 32, 33, 34      /* 外卖车 */
};

static int JBLogBudget = 40;

/* ---------------- 无字面量的消息层 ---------------- */

static Class JBC(const char *name) { return objc_getClass(name); }

static id JBSend0(id obj, const char *sel) {
    if (!obj) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel_registerName(sel));
}

static id JBSend1(id obj, const char *sel, id arg) {
    if (!obj) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)(obj, sel_registerName(sel), arg);
}

static void JBSendV1(id obj, const char *sel, id arg) {
    if (!obj) return;
    ((void (*)(id, SEL, id))objc_msgSend)(obj, sel_registerName(sel), arg);
}

static void JBSendD(id obj, const char *sel, double v) {
    if (!obj) return;
    ((void (*)(id, SEL, double))objc_msgSend)(obj, sel_registerName(sel), v);
}

static void JBSendI(id obj, const char *sel, long v) {
    if (!obj) return;
    ((void (*)(id, SEL, long))objc_msgSend)(obj, sel_registerName(sel), v);
}

static BOOL JBResponds(id obj, const char *sel) {
    if (!obj) return NO;
    return ((BOOL (*)(id, SEL, SEL))objc_msgSend)(obj, sel_registerName("respondsToSelector:"),
                                                  sel_registerName(sel));
}

/* CFString → NSString（NSCFString 是系统类，发消息安全） */
static NSString *JBS(const char *utf8) {
    if (!utf8) return nil;
    CFStringRef cf = CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
    if (!cf) return nil;
    NSString *str = (__bridge NSString *)cf;
    JBSend0(str, "autorelease");
    return str;
}

static BOOL JBEq(const char *a, const char *b) {
    return a && b && strcmp(a, b) == 0;
}

/* ---------------- 颜色 / 视图 ---------------- */

static UIColor *JBColorRGBA(double r, double g, double b, double a) {
    return ((id (*)(id, SEL, double, double, double, double))objc_msgSend)(
        (id)JBC("UIColor"), sel_registerName("colorWithRed:green:blue:alpha:"), r, g, b, a);
}

static UIColor *JBColorWhite(double w, double a) {
    return ((id (*)(id, SEL, double, double))objc_msgSend)(
        (id)JBC("UIColor"), sel_registerName("colorWithWhite:alpha:"), w, a);
}

static UIColor *JBAccentBlue(void) { return JBColorRGBA(0.0, 0.478, 1.0, 1.0); }

static id JBViewNew(const char *cls, CGRect frame) {
    Class c = JBC(cls);
    if (!c) return nil;
    id obj = JBSend0((id)c, "alloc");
    if (!obj) return nil;
    return ((id (*)(id, SEL, CGRect))objc_msgSend)(obj, sel_registerName("initWithFrame:"), frame);
}

static id JBLabel(const char *text, CGFloat size, UIColor *color, BOOL bold, long align) {
    id label = JBViewNew("UILabel", CGRectZero);
    if (!label) return nil;
    JBSendV1(label, "setText:", JBS(text));
    id font = ((id (*)(id, SEL, double))objc_msgSend)(
        (id)JBC("UIFont"),
        sel_registerName(bold ? "boldSystemFontOfSize:" : "systemFontOfSize:"), size);
    JBSendV1(label, "setFont:", font);
    JBSendV1(label, "setTextColor:", color);
    JBSendI(label, "setTextAlignment:", align);
    JBSendV1(label, "setBackgroundColor:", JBColorWhite(1.0, 0.0));
    JBSendI(label, "setLineBreakMode:", 4 /* TruncatingTail */);
    return label;
}

static void JBSetFrame(id view, CGRect frame) {
    if (!view) return;
    ((void (*)(id, SEL, CGRect))objc_msgSend)(view, sel_registerName("setFrame:"), frame);
}

static CGSize JBBoundsSize(id view) {
    return ((CGRect (*)(id, SEL))objc_msgSend)(view, sel_registerName("bounds")).size;
}

/* ---------------- specifier 读取 ---------------- */

static id JBGetSpec(id cell) {
    if (!cell) return nil;
    if (!JBResponds(cell, "specifier")) return nil;
    return JBSend0(cell, "specifier");
}

static id JBProp(id cell, const char *key) {
    id spec = JBGetSpec(cell);
    if (!spec || !JBResponds(spec, "propertyForKey:")) return nil;
    return JBSend1(spec, "propertyForKey:", JBS(key));
}

static const char *JBPropText(id cell, const char *key) {
    id value = JBProp(cell, key);
    if (!value || !JBResponds(value, "UTF8String")) return NULL;
    return ((const char *(*)(id, SEL))objc_msgSend)(value, sel_registerName("UTF8String"));
}

static const char *JBKind(id cell) { return JBPropText(cell, "jbKind"); }

static const char *JBTitleText(id cell) {
    const char *title = JBPropText(cell, "jbTitle");
    if (!title) title = JBPropText(cell, "label");
    return title;
}

static char JBBoxKey;

/* 画布尺寸：优先容器，其次 cell，最后给个兜底 */
static CGSize JBContentSize(id cell) {
    id box = objc_getAssociatedObject(cell, &JBBoxKey);
    CGSize s = box ? JBBoundsSize(box) : CGSizeZero;
    if (s.width < 40.0 || s.height < 10.0) {
        CGSize c = JBBoundsSize(cell);
        if (c.width >= 40.0) s = c;
    }
    if (s.width < 40.0) s.width = 320.0;
    if (s.height < 10.0) s.height = 178.0;
    return s;
}

/* ---------------- 形状路径 ---------------- */

static CGPathRef JBCreateUnitPath(int shape) {
    size_t count = 0;
    const JBPathStep *steps = JBIconShapeSteps(shape, &count);
    if (!steps || count == 0) return NULL;
    CGMutablePathRef path = CGPathCreateMutable();
    for (size_t i = 0; i < count; i++) {
        const JBPathStep *s = &steps[i];
        switch (s->op) {
            case 'M': CGPathMoveToPoint(path, NULL, s->p[0], s->p[1]); break;
            case 'L': CGPathAddLineToPoint(path, NULL, s->p[0], s->p[1]); break;
            case 'C': CGPathAddCurveToPoint(path, NULL, s->p[0], s->p[1], s->p[2],
                                            s->p[3], s->p[4], s->p[5]); break;
            case 'Z': CGPathCloseSubpath(path); break;
            default: break;
        }
    }
    return path;
}

static CGPathRef JBCreateFittedPath(int shape, CGRect box) {
    CGPathRef unit = JBCreateUnitPath(shape);
    if (!unit) return NULL;
    CGRect bb = CGPathGetPathBoundingBox(unit);
    if (bb.size.width <= 0.01 || bb.size.height <= 0.01) { CGPathRelease(unit); return NULL; }
    CGFloat s = fmin(box.size.width / bb.size.width, box.size.height / bb.size.height);
    if (!isfinite(s) || s <= 0) { CGPathRelease(unit); return NULL; }
    CGAffineTransform t = CGAffineTransformMakeScale(s, s);
    t.tx = box.origin.x + (box.size.width - bb.size.width * s) * 0.5 - bb.origin.x * s;
    t.ty = box.origin.y + (box.size.height - bb.size.height * s) * 0.5 - bb.origin.y * s;
    CGPathRef fit = CGPathCreateCopyByTransformingPath(unit, &t);
    CGPathRelease(unit);
    return fit;
}

/* ---------------- 布局（点击判定与绘制共用） ---------------- */

static CGFloat JBChipLayout(BOOL isColor, CGSize size, CGFloat *originX, CGFloat *originY) {
    const CGFloat gap = 7.0, padTop = 8.0, labelH = 15.0, rowGap = 4.0;
    int rows = isColor ? 2 : 4;
    int cols = 5;
    CGFloat byWidth = (size.width - 2 * 14.0 - (cols - 1) * gap) / (CGFloat)cols;
    CGFloat byHeight = (size.height - 2 * padTop - rows * labelH - (rows - 1) * rowGap - 6) / rows;
    CGFloat side = fmin(byWidth, byHeight);
    if (side < 12) side = 12;
    CGFloat totalW = cols * side + (cols - 1) * gap;
    CGFloat blockH = rows * side + rows * labelH + (rows - 1) * rowGap;
    if (originX) *originX = (size.width - totalW) * 0.5;
    if (originY) *originY = (size.height - blockH) * 0.5;
    return side;
}

static CGRect JBChipTile(BOOL isColor, CGSize size, int index, int total) {
    const CGFloat gap = 7.0, labelH = 15.0, rowGap = 4.0;
    CGFloat x0 = 0, y0 = 0;
    CGFloat side = JBChipLayout(isColor, size, &x0, &y0);
    const int cols = 5;
    int r = index / cols, c = index % cols;
    int rowCount = total - r * cols;
    if (rowCount > cols) rowCount = cols;
    if (rowCount < 1) rowCount = 1;
    CGFloat rowW = rowCount * side + (rowCount - 1) * gap;
    CGFloat rowX = x0 + (cols * side + (cols - 1) * gap - rowW) * 0.5;
    return CGRectMake(rowX + c * (side + gap), y0 + r * (side + labelH + rowGap), side, side);
}

static CGRect JBStepperBox(CGSize size) {
    const CGFloat w = 118, h = 30;
    return CGRectMake(size.width - w - 16, (size.height - h) * 0.5, w, h);
}

/* ---------------- 数值读写 ---------------- */

static const char *JBStepperKey(const char *kind) {
    if (JBEq(kind, "font")) return "FontCap";
    if (JBEq(kind, "offsetX")) return "OffsetX";
    if (JBEq(kind, "offsetY")) return "OffsetY";
    if (JBEq(kind, "spinSpeed")) return "SpinSeconds";
    if (JBEq(kind, "batterySize")) return "BatteryScale";
    if (JBEq(kind, "signalSize")) return "SignalScale";
    if (JBEq(kind, "cellularSize")) return "CellularScale";
    if (JBEq(kind, "wifiSize")) return "WifiScale";
    if (JBEq(kind, "batteryOffsetX")) return "BatteryOffsetX";
    if (JBEq(kind, "batteryOffsetY")) return "BatteryOffsetY";
    if (JBEq(kind, "signalOffsetX")) return "SignalOffsetX";
    if (JBEq(kind, "signalOffsetY")) return "SignalOffsetY";
    if (JBEq(kind, "cellularOffsetX")) return "CellularOffsetX";
    if (JBEq(kind, "cellularOffsetY")) return "CellularOffsetY";
    if (JBEq(kind, "wifiOffsetX")) return "WifiOffsetX";
    if (JBEq(kind, "wifiOffsetY")) return "WifiOffsetY";
    if (JBEq(kind, "duoSize")) return "DuoScale";
    if (JBEq(kind, "duoOffsetX")) return "DuoOffsetX";
    if (JBEq(kind, "duoOffsetY")) return "DuoOffsetY";
    if (JBEq(kind, "duoCenterX")) return "DuoCenterX";
    if (JBEq(kind, "duoCenterY")) return "DuoCenterY";
    if (JBEq(kind, "duoFontScale")) return "DuoFontScale";
    return "";
}

static double JBStepperValue(const char *kind) {
    if (JBEq(kind, "font")) return JBBridgeReadNumber("FontCap", 8.9);
    if (JBEq(kind, "offsetX")) return JBBridgeReadNumber("OffsetX", 0);
    if (JBEq(kind, "offsetY")) return JBBridgeReadNumber("OffsetY", 4.3);
    if (JBEq(kind, "spinSpeed")) return JBBridgeReadNumber("SpinSeconds", 3.0);
    if (JBEq(kind, "batterySize")) return JBBridgeReadNumber("BatteryScale", 1.0);
    if (JBEq(kind, "signalSize")) return JBBridgeReadNumber("SignalScale", 1.0);
    if (JBEq(kind, "cellularSize")) return JBBridgeReadNumber("CellularScale", 1.0);
    if (JBEq(kind, "wifiSize")) return JBBridgeReadNumber("WifiScale", 1.0);
    if (JBEq(kind, "batteryOffsetX")) return JBBridgeReadNumber("BatteryOffsetX", 0.0);
    if (JBEq(kind, "batteryOffsetY")) return JBBridgeReadNumber("BatteryOffsetY", 0.0);
    if (JBEq(kind, "signalOffsetX")) return JBBridgeReadNumber("SignalOffsetX", 0.0);
    if (JBEq(kind, "signalOffsetY")) return JBBridgeReadNumber("SignalOffsetY", 0.0);
    if (JBEq(kind, "cellularOffsetX")) return JBBridgeReadNumber("CellularOffsetX", 0.0);
    if (JBEq(kind, "cellularOffsetY")) return JBBridgeReadNumber("CellularOffsetY", 0.0);
    if (JBEq(kind, "wifiOffsetX")) return JBBridgeReadNumber("WifiOffsetX", 0.0);
    if (JBEq(kind, "wifiOffsetY")) return JBBridgeReadNumber("WifiOffsetY", 0.0);
    if (JBEq(kind, "duoSize")) return JBBridgeReadNumber("DuoScale", 1.0);
    if (JBEq(kind, "duoOffsetX")) return JBBridgeReadNumber("DuoOffsetX", 0.0);
    if (JBEq(kind, "duoOffsetY")) return JBBridgeReadNumber("DuoOffsetY", 0.0);
    if (JBEq(kind, "duoCenterX")) return JBBridgeReadNumber("DuoCenterX", 0.0);
    if (JBEq(kind, "duoCenterY")) return JBBridgeReadNumber("DuoCenterY", 0.0);
    if (JBEq(kind, "duoFontScale")) return JBBridgeReadNumber("DuoFontScale", 1.0);
    return 0;
}

static void JBStepperApply(const char *kind, double value) {
    double oldValue = JBStepperValue(kind);
    if (JBEq(kind, "font")) {
        if (value < 7.5) value = 7.5;
        if (value > 9.5) value = 9.5;
    } else if (JBEq(kind, "spinSpeed")) {
        if (value < 0.8) value = 0.8;
        if (value > 8.0) value = 8.0;
    } else if (JBEq(kind, "batterySize") || JBEq(kind, "signalSize") ||
               JBEq(kind, "cellularSize") || JBEq(kind, "wifiSize")) {
        if (value < 0.50) value = 0.50;
        if (value > 1.30) value = 1.30;
    } else if (JBEq(kind, "batteryOffsetX") || JBEq(kind, "batteryOffsetY") ||
               JBEq(kind, "signalOffsetX") || JBEq(kind, "signalOffsetY") ||
               JBEq(kind, "cellularOffsetX") || JBEq(kind, "cellularOffsetY") ||
               JBEq(kind, "wifiOffsetX") || JBEq(kind, "wifiOffsetY")) {
        if (value < -20.0) value = -20.0;
        if (value > 20.0) value = 20.0;
    } else if (JBEq(kind, "duoFontScale")) {
        if (value < 0.70) value = 0.70;
        if (value > 1.50) value = 1.50;
    } else if (JBEq(kind, "duoSize")) {
        if (value < 0.50) value = 0.50;
        if (value > 1.50) value = 1.50;
    } else if (JBEq(kind, "duoOffsetX") || JBEq(kind, "duoOffsetY")) {
        if (value < -30.0) value = -30.0;
        if (value > 30.0) value = 30.0;
    } else if (JBEq(kind, "duoCenterX") || JBEq(kind, "duoCenterY")) {
        if (value < -15.0) value = -15.0;
        if (value > 15.0) value = 15.0;
    } else {
        if (value < -40) value = -40;
        if (value > 40) value = 40;
    }
    JBBridgeLog("stepper apply kind=%s key=%s old=%.2f new=%.2f",
                kind, JBStepperKey(kind), oldValue, value);
    JBBridgeWriteNumber(JBStepperKey(kind), value);
    JBBridgeCommit();
}

/* ---------------- 子视图构建 ---------------- */

static CGPathRef JBCreateFittedFacePath(int shape, CGRect box) {
    size_t count = 0;
    const JBPathStep *steps = JBIconShapeFaceSteps(shape, &count);
    if (!steps || count == 0) return NULL;
    CGMutablePathRef unit = CGPathCreateMutable();
    for (size_t i = 0; i < count; i++) {
        const JBPathStep *st = &steps[i];
        switch (st->op) {
            case 'M': CGPathMoveToPoint(unit, NULL, st->p[0], st->p[1]); break;
            case 'L': CGPathAddLineToPoint(unit, NULL, st->p[0], st->p[1]); break;
            case 'C': CGPathAddCurveToPoint(unit, NULL, st->p[0], st->p[1], st->p[2],
                                            st->p[3], st->p[4], st->p[5]); break;
            case 'Z': CGPathCloseSubpath(unit); break;
            default: break;
        }
    }
    /* 五官必须和机身用同一套适配变换：按整机剪影（含电池头）的包围盒算缩放/居中，
       不能按五官自身包围盒单独 fit，否则眼睛和嘴会错位、放大。 */
    size_t bodyCount = 0;
    const JBPathStep *bodySteps = JBIconShapeSteps(shape, &bodyCount);
    CGMutablePathRef bodyUnit = CGPathCreateMutable();
    for (size_t i = 0; i < bodyCount; i++) {
        const JBPathStep *st = &bodySteps[i];
        switch (st->op) {
            case 'M': CGPathMoveToPoint(bodyUnit, NULL, st->p[0], st->p[1]); break;
            case 'L': CGPathAddLineToPoint(bodyUnit, NULL, st->p[0], st->p[1]); break;
            case 'C': CGPathAddCurveToPoint(bodyUnit, NULL, st->p[0], st->p[1], st->p[2],
                                            st->p[3], st->p[4], st->p[5]); break;
            case 'Z': CGPathCloseSubpath(bodyUnit); break;
            default: break;
        }
    }
    CGRect bb = CGPathGetPathBoundingBox(bodyUnit);
    CGPathRelease(bodyUnit);
    if (bb.size.width <= 0.01 || bb.size.height <= 0.01) { CGPathRelease(unit); return NULL; }
    CGFloat sc = fmin(box.size.width / bb.size.width, box.size.height / bb.size.height);
    if (!isfinite(sc) || sc <= 0) { CGPathRelease(unit); return NULL; }
    CGAffineTransform t = CGAffineTransformMakeScale(sc, sc);
    t.tx = box.origin.x + (box.size.width - bb.size.width * sc) * 0.5 - bb.origin.x * sc;
    t.ty = box.origin.y + (box.size.height - bb.size.height * sc) * 0.5 - bb.origin.y * sc;
    CGPathRef fit = CGPathCreateCopyByTransformingPath(unit, &t);
    CGPathRelease(unit);
    return fit;
}

static void JBAddFaceLayer(id tile, int shape, UIColor *ink, CGFloat inset) {
    CGRect box = CGRectInset(CGRectMake(0, 0, JBBoundsSize(tile).width, JBBoundsSize(tile).height),
                             inset, inset);
    CGPathRef path = JBCreateFittedFacePath(shape, box);
    if (!path) return;
    id layer = JBSend0((id)JBC("CAShapeLayer"), "layer");
    if (!layer) { CGPathRelease(path); return; }
    ((void (*)(id, SEL, CGPathRef))objc_msgSend)(layer, sel_registerName("setPath:"), path);
    CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(ink, sel_registerName("CGColor"));
    ((void (*)(id, SEL, CGColorRef))objc_msgSend)(layer, sel_registerName("setFillColor:"), cg);
    JBSendV1(layer, "setFillRule:", JBS("nonzero"));
    JBSendV1(JBSend0(tile, "layer"), "addSublayer:", layer);
    CGPathRelease(path);
}

static void JBAddShapeLayer(id tile, int shape, UIColor *ink, CGFloat inset) {
    CGRect box = CGRectInset(CGRectMake(0, 0, JBBoundsSize(tile).width, JBBoundsSize(tile).height),
                             inset, inset);
    CGPathRef path = JBCreateFittedPath(shape, box);
    if (!path) return;
    id layer = JBSend0((id)JBC("CAShapeLayer"), "layer");
    if (!layer) { CGPathRelease(path); return; }
    ((void (*)(id, SEL, CGPathRef))objc_msgSend)(layer, sel_registerName("setPath:"), path);
    CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(ink, sel_registerName("CGColor"));
    ((void (*)(id, SEL, CGColorRef))objc_msgSend)(layer, sel_registerName("setFillColor:"), cg);
    JBSendV1(layer, "setFillRule:", JBS("nonzero"));
    JBSendV1(JBSend0(tile, "layer"), "addSublayer:", layer);
    CGPathRelease(path);
}

static void JBBuildChips(id cell) {
    const char *kind = JBKind(cell);
    BOOL isColor = JBEq(kind, "color");
    int count = isColor ? 9 : 20;
    const CGFloat labelH = 15.0;
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;

    int currentShape = JBBridgeReadInt("IconShape", 0);
    int currentTheme = JBBridgeReadInt("Theme", 0);
    if (currentShape < 0) currentShape = 0;
    if (currentShape > JB_SHAPE_MAX) currentShape = JB_SHAPE_MAX;
    if (currentTheme < 0) currentTheme = 0;
    if (currentTheme > 8) currentTheme = 8;

    UIColor *geoFill = JBColorRGBA(JBThemePalette[currentTheme][0], JBThemePalette[currentTheme][1],
                                   JBThemePalette[currentTheme][2], 1.0);
    UIColor *blue = JBAccentBlue();

    for (int i = 0; i < count; i++) {
        CGRect tileFrame = JBChipTile(isColor, size, i, count);
        CGFloat side = tileFrame.size.width;
        UIColor *fillColor;
        UIColor *inkColor;
        const char *name;
        BOOL selected;
        int shape;

        if (isColor) {
            const CGFloat *rgb = JBThemePalette[i];
            fillColor = JBColorRGBA(rgb[0], rgb[1], rgb[2], 0.12);
            inkColor = JBColorRGBA(rgb[0], rgb[1], rgb[2], 1.0);
            name = (i >= 0 && i < 9) ? JBThemeNameUTF8[i] : "";
            selected = (i == currentTheme);
            shape = 0;
        } else {
            shape = JBShapeIDs[i];
            double sr = 0, sg = 0, sb = 0;
            BOOL signature = JBIconShapeRGB(shape, &sr, &sg, &sb) ? YES : NO;
            fillColor = JBColorWhite(0.949, 1.0);
            inkColor = signature ? JBColorRGBA(sr, sg, sb, 1.0) : geoFill;
            name = JBShapeNameUTF8[shape];
            selected = (shape == currentShape);
        }

        id tile = JBViewNew("UIView", tileFrame);
        if (!tile) continue;
        JBSendV1(tile, "setBackgroundColor:", fillColor);
        id tileLayer = JBSend0(tile, "layer");
        JBSendD(tileLayer, "setCornerRadius:", 13.0);
        if (selected) {
            JBSendD(tileLayer, "setBorderWidth:", 2.0);
            CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(blue, sel_registerName("CGColor"));
            ((void (*)(id, SEL, CGColorRef))objc_msgSend)(tileLayer, sel_registerName("setBorderColor:"), cg);
        }
        JBSendV1(content, "addSubview:", tile);

        if (isColor) {
            id dot = JBViewNew("UIView", CGRectInset(CGRectMake(0, 0, side, side), 9, 9));
            if (dot) {
                JBSendV1(dot, "setBackgroundColor:", inkColor);
                JBSendD(JBSend0(dot, "layer"), "setCornerRadius:", (side - 18) * 0.5);
                JBSendV1(tile, "addSubview:", dot);
            }
        } else {
            JBAddShapeLayer(tile, shape, inkColor, 4.0);
            id num = JBLabel("73%", side < 60 ? 8.5 : 10.0, JBColorWhite(1.0, 1.0), YES, 1);
            if (num) {
                JBSetFrame(num, CGRectMake(0, side * 0.5 - 7, side, 14));
                JBSendV1(tile, "addSubview:", num);
            }
        }

        id label = JBLabel(name, side < 60 ? 10.0 : 10.5,
                           selected ? JBColorWhite(0.0, 1.0) : JBColorWhite(0.29, 1.0), NO, 1);
        if (label) {
            JBSetFrame(label, CGRectMake(tileFrame.origin.x - 6, CGRectGetMaxY(tileFrame) + 2,
                                         side + 12, labelH));
            JBSendV1(content, "addSubview:", label);
        }

        if (selected) {
            CGFloat d = side * 0.26;
            id badge = JBViewNew("UIView", CGRectMake(CGRectGetMaxX(tileFrame) - d - 4,
                                                      tileFrame.origin.y + 4, d, d));
            if (badge) {
                JBSendV1(badge, "setBackgroundColor:", blue);
                JBSendD(JBSend0(badge, "layer"), "setCornerRadius:", d * 0.5);
                JBSendV1(content, "addSubview:", badge);
                id check = JBLabel("✓", d * 0.72, JBColorWhite(1.0, 1.0), YES, 1);
                if (check) {
                    JBSetFrame(check, CGRectMake(0, 0, d, d));
                    JBSendV1(badge, "addSubview:", check);
                }
            }
        }
    }
}

/* ---------------- 描边三选一（一排三块，画真实电池轮廓示意） ---------------- */

static void JBStrokeLayout(CGSize size, CGFloat *originX, CGFloat *side) {
    const CGFloat gap = 12.0, labelH = 15.0, pad = 16.0;
    CGFloat s = (size.width - pad * 2 - gap * 2) / 3.0;
    CGFloat maxSide = size.height - labelH - 12.0;
    if (s > maxSide) s = maxSide;
    if (s < 30.0) s = 30.0;
    *side = s;
    *originX = (size.width - (s * 3.0 + gap * 2.0)) * 0.5;
}

static CGRect JBStrokeTile(CGSize size, int index) {
    CGFloat x0 = 0, side = 0;
    JBStrokeLayout(size, &x0, &side);
    CGFloat y0 = (size.height - side - 15.0) * 0.5;
    return CGRectMake(x0 + index * (side + 12.0), y0, side, side);
}

/* 用给定线宽画电池轮廓：圆角主体 + 右侧小凸起 */
static void JBAddStrokeSample(id tile, CGFloat lineWidth, UIColor *ink) {
    CGSize s = JBBoundsSize(tile);
    if (s.width < 20.0 || s.height < 20.0) return;
    CGFloat bw = s.width - 24.0 - 5.0;
    CGFloat bh = (s.height - 26.0) * 0.56;
    if (bw < 10.0 || bh < 8.0) return;
    CGRect body = CGRectMake(12.0, (s.height - bh) * 0.5, bw, bh);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddRoundedRect(path, NULL, body, 5.0, 5.0);
    CGFloat nubH = body.size.height * 0.30;
    CGRect nub = CGRectMake(CGRectGetMaxX(body) + lineWidth * 0.55,
                            CGRectGetMidY(body) - nubH * 0.5, 4.0, nubH);
    CGPathAddRoundedRect(path, NULL, nub, 1.5, 1.5);

    id layer = JBSend0((id)JBC("CAShapeLayer"), "layer");
    if (!layer) { CGPathRelease(path); return; }
    ((void (*)(id, SEL, CGPathRef))objc_msgSend)(layer, sel_registerName("setPath:"), path);
    JBSendD(layer, "setLineWidth:", lineWidth);
    id clear = JBSend0((id)JBC("UIColor"), "clearColor");
    if (clear) {
        CGColorRef cgc = ((CGColorRef (*)(id, SEL))objc_msgSend)(clear, sel_registerName("CGColor"));
        ((void (*)(id, SEL, CGColorRef))objc_msgSend)(layer, sel_registerName("setFillColor:"), cgc);
    }
    CGColorRef inkc = ((CGColorRef (*)(id, SEL))objc_msgSend)(ink, sel_registerName("CGColor"));
    ((void (*)(id, SEL, CGColorRef))objc_msgSend)(layer, sel_registerName("setStrokeColor:"), inkc);
    JBSendV1(JBSend0(tile, "layer"), "addSublayer:", layer);
    CGPathRelease(path);
}

static void JBBuildStroke(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;

    int current = JBBridgeReadInt("StrokeWeight", 1);
    if (current < 0) current = 0;
    if (current > 2) current = 2;
    int theme = JBBridgeReadInt("Theme", 0);
    if (theme < 0) theme = 0;
    if (theme > 4) theme = 4;

    static const char *names[3] = {"细", "标准", "粗"};
    static const CGFloat widths[3] = {1.0, 2.2, 3.8};
    UIColor *ink = JBColorRGBA(JBThemePalette[theme][0], JBThemePalette[theme][1],
                               JBThemePalette[theme][2], 1.0);
    UIColor *blue = JBAccentBlue();

    for (int i = 0; i < 3; i++) {
        CGRect frame = JBStrokeTile(size, i);
        CGFloat side = frame.size.width;
        BOOL selected = (i == current);

        id tile = JBViewNew("UIView", frame);
        if (!tile) continue;
        JBSendV1(tile, "setBackgroundColor:", JBColorWhite(0.949, 1.0));
        id tl = JBSend0(tile, "layer");
        JBSendD(tl, "setCornerRadius:", 13.0);
        if (selected) {
            JBSendD(tl, "setBorderWidth:", 2.0);
            CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(blue, sel_registerName("CGColor"));
            ((void (*)(id, SEL, CGColorRef))objc_msgSend)(tl, sel_registerName("setBorderColor:"), cg);
        }
        JBSendV1(content, "addSubview:", tile);
        JBAddStrokeSample(tile, widths[i], ink);

        id label = JBLabel(names[i], side < 60 ? 10.0 : 11.0,
                           selected ? JBColorWhite(0.0, 1.0) : JBColorWhite(0.29, 1.0), NO, 1);
        if (label) {
            JBSetFrame(label, CGRectMake(frame.origin.x - 6, CGRectGetMaxY(frame) + 2, side + 12, 15));
            JBSendV1(content, "addSubview:", label);
        }

        if (selected) {
            CGFloat d = side * 0.26;
            id badge = JBViewNew("UIView", CGRectMake(CGRectGetMaxX(frame) - d - 4,
                                                      frame.origin.y + 4, d, d));
            if (badge) {
                JBSendV1(badge, "setBackgroundColor:", blue);
                JBSendD(JBSend0(badge, "layer"), "setCornerRadius:", d * 0.5);
                JBSendV1(content, "addSubview:", badge);
                id check = JBLabel("✓", d * 0.72, JBColorWhite(1.0, 1.0), YES, 1);
                if (check) {
                    JBSetFrame(check, CGRectMake(0, 0, d, d));
                    JBSendV1(badge, "addSubview:", check);
                }
            }
        }
    }
}

/* ---------------- 形状卡：五个分组标签 + 一组五块 ---------------- */

static const CGFloat JBTabH = 26.0, JBTabGap = 6.0, JBTabPad = 12.0, JBTabTop = 8.0;

static CGRect JBTabRect(CGSize size, int index) {
    int groups = JB_SHAPE_GROUPS;
    CGFloat pad = groups > 5 ? 8.0 : JBTabPad;
    CGFloat gap = groups > 5 ? 4.0 : JBTabGap;
    CGFloat w = (size.width - pad * 2.0 - gap * (groups - 1)) / groups;
    return CGRectMake(pad + index * (w + gap), JBTabTop, w, JBTabH);
}

static CGFloat JBShapeSide(CGSize size) {
    CGFloat byWidth = (size.width - 28.0 - 4.0 * 7.0) / 5.0;
    CGFloat top = JBTabTop + JBTabH + 10.0;
    CGFloat byHeight = size.height - top - 15.0 - 8.0;
    CGFloat side = byWidth < byHeight ? byWidth : byHeight;
    if (side < 12.0) side = 12.0;
    return side;
}

static CGRect JBShapeTile(CGSize size, int index) {
    CGFloat side = JBShapeSide(size);
    CGFloat total = side * 5.0 + 4.0 * 7.0;
    CGFloat x0 = (size.width - total) * 0.5;
    CGFloat y0 = JBTabTop + JBTabH + 10.0;
    return CGRectMake(x0 + index * (side + 7.0), y0, side, side);
}

static void JBBuildShapeCard(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;

    int currentShape = JBBridgeReadInt("IconShape", 0);
    if (currentShape < 0) currentShape = 0;
    if (currentShape > JB_SHAPE_MAX) currentShape = JB_SHAPE_MAX;
    int group = JBBridgeReadInt("ShapeGroup", currentShape / 5);
    if (group < 0) group = 0;
    if (group > JB_SHAPE_GROUPS - 1) group = JB_SHAPE_GROUPS - 1;

    int theme = JBBridgeReadInt("Theme", 0);
    if (theme < 0) theme = 0;
    if (theme > 4) theme = 4;
    UIColor *geoFill = JBColorRGBA(JBThemePalette[theme][0], JBThemePalette[theme][1],
                                   JBThemePalette[theme][2], 1.0);
    UIColor *blue = JBAccentBlue();

    /* 分组标签 */
    for (int i = 0; i < JB_SHAPE_GROUPS; i++) {
        CGRect frame = JBTabRect(size, i);
        id tab = JBViewNew("UIView", frame);
        if (!tab) continue;
        BOOL on = (i == group);
        JBSendV1(tab, "setBackgroundColor:", on ? blue : JBColorWhite(0.937, 1.0));
        JBSendD(JBSend0(tab, "layer"), "setCornerRadius:", 9.0);
        JBSendV1(content, "addSubview:", tab);
        id label = JBLabel(JBGroupNameUTF8[i], JB_SHAPE_GROUPS > 5 ? 10.5 : 12.5,
                           on ? JBColorWhite(1.0, 1.0) : JBColorWhite(0.28, 1.0), NO, 1);
        if (label) {
            JBSetFrame(label, CGRectMake(0, 0, frame.size.width, frame.size.height));
            JBSendV1(tab, "addSubview:", label);
        }
    }

    /* 当前分组的五块 */
    for (int i = 0; i < 5; i++) {
        int idIndex = group * 5 + i;
        if (idIndex > JB_SHAPE_MAX) break;
        int shape = JBShapeIDs[idIndex];
        CGRect frame = JBShapeTile(size, i);
        CGFloat side = frame.size.width;
        BOOL selected = (shape == currentShape);

        double sr = 0, sg = 0, sb = 0;
        BOOL signature = JBIconShapeRGB(shape, &sr, &sg, &sb) ? YES : NO;
        UIColor *ink = signature ? JBColorRGBA(sr, sg, sb, 1.0) : geoFill;

        id tile = JBViewNew("UIView", frame);
        if (!tile) continue;
        JBSendV1(tile, "setBackgroundColor:", JBColorWhite(0.949, 1.0));
        id tileLayer = JBSend0(tile, "layer");
        JBSendD(tileLayer, "setCornerRadius:", 13.0);
        if (selected) {
            JBSendD(tileLayer, "setBorderWidth:", 2.0);
            CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(blue, sel_registerName("CGColor"));
            ((void (*)(id, SEL, CGColorRef))objc_msgSend)(tileLayer, sel_registerName("setBorderColor:"), cg);
        }
        JBSendV1(content, "addSubview:", tile);

        JBAddShapeLayer(tile, shape, ink, 4.0);
        if (JBIconShapeIsCute(shape)) {
            UIColor *faceInk = JBIconShapeFaceFixedDark(shape)
                ? JBColorWhite(0.08, 1.0) : JBColorWhite(1.0, 1.0);
            JBAddFaceLayer(tile, shape, faceInk, 4.0);
        } else {
            id num = JBLabel("73%", side < 60 ? 8.5 : 10.0, JBColorWhite(1.0, 1.0), YES, 1);
            if (num) {
                JBSetFrame(num, CGRectMake(0, side * 0.5 - 7, side, 14));
                JBSendV1(tile, "addSubview:", num);
            }
        }

        id label = JBLabel(JBShapeNameUTF8[shape], side < 60 ? 9.5 : 10.5,
                           selected ? JBColorWhite(0.0, 1.0) : JBColorWhite(0.29, 1.0), NO, 1);
        if (label) {
            JBSetFrame(label, CGRectMake(frame.origin.x - 8, CGRectGetMaxY(frame) + 2,
                                         side + 16, 15));
            JBSendV1(content, "addSubview:", label);
        }

        if (selected) {
            CGFloat d = side * 0.26;
            id badge = JBViewNew("UIView", CGRectMake(CGRectGetMaxX(frame) - d - 4,
                                                      frame.origin.y + 4, d, d));
            if (badge) {
                JBSendV1(badge, "setBackgroundColor:", blue);
                JBSendD(JBSend0(badge, "layer"), "setCornerRadius:", d * 0.5);
                JBSendV1(content, "addSubview:", badge);
                id check = JBLabel("✓", d * 0.72, JBColorWhite(1.0, 1.0), YES, 1);
                if (check) {
                    JBSetFrame(check, CGRectMake(0, 0, d, d));
                    JBSendV1(badge, "addSubview:", check);
                }
            }
        }
    }
}

/* ---------------- 信号图标卡：7 套 × 5 款 = 35 款，固定双卡组合预览 ----------------
 * 只有一个主题 cell（kind=signal），按 7 个套系分组（每组小标题 + 一排 5 张）：
 * 前 5 套（index 0..24）为纯 C 矢量主题；第 6/7 套（index 25..34）为奇葩双卡位图
 * （5 款 × 彩色/黑 2 配色，一张整图内含上排 SIM1 / 下排 SIM2，资源在 bundle/weird；
 * 白色组 1.0.33 因纯白在浅色设置页预览不可见而下线，黑色由 35..39 前移到 30..34）。
 * 1.0.36 起下线「单卡｜双卡」手动切换器：设置页固定展示「上主卡条 / 下副卡点」双卡组合
 * 预览（矢量 JBSignalCreateDualImage / 位图 JBWeirdSignalCreateImage），主题共用同一个
 * SignalShape（值域 0..34）、全局一个蓝勾。
 * 状态栏由 SpringBoard 按真机实际卡数自动套形态（单卡画递增条，双卡主卡画条、副卡画同款
 * 主题色点；位图系列直接贴整图），无需手动切换；SB 侧 SignalMode 恒为 -1 自动，忽略历史残留值。
 * 几何/命中全部走 JBSignalTileFrame，构建与点击共用同一套坐标，避免错位。 */

#define JB_SIG_MARGIN      14.0
#define JB_SIG_GAP         7.0
#define JB_SIG_COLS        5
#define JB_SIG_SETS        7
#define JB_SIG_TOP_H       24.0   /* 顶部总标题区高度 */
#define JB_SIG_GTITLE_H    18.0   /* 套系小标题区高度（含上间距） */
#define JB_SIG_NAME_GAP    2.0
#define JB_SIG_NAME_H      15.0
#define JB_SIG_GROUP_PAD   6.0

static const char *JB_SIG_GROUP_NAMES[JB_SIG_SETS] = {
    "第一套 · 经典五款",
    "第二套 · 潮酷材质",
    "第三套 · 国潮东方",
    "第四套 · 自然森系",
    "第五套 · 机甲航天",
    "第六套 · 奇葩双卡·彩色",
    "第七套 · 奇葩双卡·黑色"
};

/* 1.0.36：「单卡｜双卡」手动切换器与 JBSignalMode() 已下线，网格固定双卡组合预览；
 * 真机单卡/双卡形态由 SB 侧按实际宿主数自动判定（见 JBTweak.m 的 JBSigApply）。 */

static CGFloat JBSignalSide(CGSize size) {
    CGFloat byWidth = (size.width - 2.0 * JB_SIG_MARGIN - (JB_SIG_COLS - 1) * JB_SIG_GAP)
                      / (CGFloat)JB_SIG_COLS;
    if (byWidth > 72.0) byWidth = 72.0;
    if (byWidth < 40.0) byWidth = 40.0;
    return byWidth;
}

static CGFloat JBSignalGroupH(CGSize size) {
    return JB_SIG_GTITLE_H + JBSignalSide(size) + JB_SIG_NAME_GAP
           + JB_SIG_NAME_H + JB_SIG_GROUP_PAD;
}

static CGFloat JBSignalGridWidth(CGSize size) {
    return JBSignalSide(size) * JB_SIG_COLS + (JB_SIG_COLS - 1) * JB_SIG_GAP;
}

static CGFloat JBSignalX0(CGSize size) {
    return (size.width - JBSignalGridWidth(size)) * 0.5;
}

/* 全局 index（0..24）→ 卡片 frame；构建与点击命中共用 */
static CGRect JBSignalTileFrame(CGSize size, int index) {
    int set = index / JB_SIG_COLS;
    int col = index % JB_SIG_COLS;
    CGFloat side = JBSignalSide(size);
    CGFloat y = JB_SIG_TOP_H + (CGFloat)set * JBSignalGroupH(size) + JB_SIG_GTITLE_H;
    CGFloat x = JBSignalX0(size) + (CGFloat)col * (side + JB_SIG_GAP);
    return CGRectMake(x, y, side, side);
}

static CGRect JBSignalGroupTitleFrame(CGSize size, int set) {
    CGFloat y = JB_SIG_TOP_H + (CGFloat)set * JBSignalGroupH(size) + 2.0;
    return CGRectMake(JB_SIG_MARGIN, y, size.width - 2.0 * JB_SIG_MARGIN, 15.0);
}

/* 注册主题 signal cell（weak，不 retain），选主题/切形态后重建刷新 */
static NSHashTable *JBSigCellTable(void) {
    static NSHashTable *table = nil;
    if (!table) {
        id t = JBSend0((id)JBC("NSHashTable"), "weakObjectsHashTable");
        if (t) {
            JBSend0(t, "retain");   /* MRC 下静态单例持有一次，进程生命周期不释放 */
            table = (NSHashTable *)t;
        }
    }
    return table;
}

static void JBSigCellRegister(id cell) {
    if (!cell) return;
    JBSendV1(JBSigCellTable(), "addObject:", cell);
}

/* Duo 预览卡 cell 弱表：颜色段切换后重建预览，实现设置页即时联动 */
static NSHashTable *JBDuoPreviewCellTable(void) {
    static NSHashTable *table = nil;
    if (!table) {
        id t = JBSend0((id)JBC("NSHashTable"), "weakObjectsHashTable");
        if (t) {
            JBSend0(t, "retain");   /* MRC 下静态单例持有一次，进程生命周期不释放 */
            table = (NSHashTable *)t;
        }
    }
    return table;
}

static void JBDuoPreviewCellRegister(id cell) {
    if (!cell) return;
    JBSendV1(JBDuoPreviewCellTable(), "addObject:", cell);
}

static void JBBuildSignalRow(id cell, BOOL dual) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;

    /* 单卡/双卡统一联动：共用 SignalShape，值域 0..JB_SIGNAL_STYLE_COUNT-1；
     * 读入即归一化（1.0.33 下线白色组、黑色前移），旧偏好不越界 */
    int current = JBSignalNormalizeStyle(JBBridgeReadInt("SignalShape", 0));

    /* 顶部总标题（1.0.36 起固定双卡组合预览，不再区分单/双卡模式名） */
    id title = JBLabel("35 款主题（25 矢量 + 10 奇葩双卡位图，上下排自动适配）",
                       12.5, JBColorWhite(0.42, 1.0), NO, 0);
    if (title) {
        JBSetFrame(title, CGRectMake(14, 5, size.width - 28, 18));
        JBSendV1(content, "addSubview:", title);
    }

    UIColor *blue = JBAccentBlue();
    id screen = JBSend0(JBC("UIScreen"), "mainScreen");
    double scale = screen ? ((double (*)(id, SEL))objc_msgSend)(screen, sel_registerName("scale")) : 2.0;
    if (scale < 1.0) scale = 2.0;

    for (int s = 0; s < JB_SIG_SETS; s++) {
        /* 套系小标题 */
        CGRect gt = JBSignalGroupTitleFrame(size, s);
        id gl = JBLabel(JB_SIG_GROUP_NAMES[s], 11.5, JBColorWhite(0.50, 1.0), NO, 0);
        if (gl) {
            JBSetFrame(gl, gt);
            JBSendV1(content, "addSubview:", gl);
        }

        for (int col = 0; col < JB_SIG_COLS; col++) {
            int i = s * JB_SIG_COLS + col;
            CGRect frame = JBSignalTileFrame(size, i);
            CGFloat side = frame.size.width;
            BOOL selected = (i == current);

            id tile = JBViewNew("UIView", frame);
            if (!tile) continue;
            JBSendV1(tile, "setBackgroundColor:", JBColorWhite(1.0, selected ? 0.10 : 0.05));
            id tileLayer = JBSend0(tile, "layer");
            JBSendD(tileLayer, "setCornerRadius:", 13.0);
            if (selected) {
                JBSendD(tileLayer, "setBorderWidth:", 2.0);
                CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(blue, sel_registerName("CGColor"));
                ((void (*)(id, SEL, CGColorRef))objc_msgSend)(tileLayer, sel_registerName("setBorderColor:"), cg);
            }
            JBSendV1(content, "addSubview:", tile);

            /* 缩略图：矢量满格 4/4（单卡盒 120x96 / 双卡组合盒 120x112）；
             * 奇葩位图 36:22 横向，固定预览上 4 / 下 2，展示双卡独立格数；均等比 fit 不变形 */
            BOOL weirdTile = JBWeirdIsStyle(i);
            CGFloat imgW, imgH;
            CGImageRef sig = NULL;
            if (weirdTile) {
                imgW = side * 0.98;
                imgH = imgW * (JB_WEIRD_H_PT / JB_WEIRD_W_PT);
                sig = JBWeirdSignalCreateImage(i, 4, 2, imgW, imgH, scale);
            } else {
                imgW = side * 0.96;
                CGFloat ratio = dual ? (120.0 / 112.0) : (120.0 / 96.0);
                imgH = imgW / ratio;
                sig = dual
                    ? JBSignalCreateDualImage(i, 4, 4, imgW, imgH, scale)
                    : JBSignalCreateImage(i, 4, 4, imgW, imgH, scale);
            }
            CGRect imgFrame = CGRectMake((side - imgW) * 0.5, (side - imgH) * 0.5, imgW, imgH);
            id iv = JBViewNew("UIImageView", imgFrame);
            if (iv) {
                if (sig) {
                    id uiImage = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
                        (id)JBC("UIImage"), sel_registerName("imageWithCGImage:"), sig);
                    if (uiImage) JBSendV1(iv, "setImage:", uiImage);
                    CGImageRelease(sig);
                }
                JBSendV1(tile, "addSubview:", iv);
            }

            id label = JBLabel(JBSignalStyleName(i), side < 60 ? 9.0 : 10.0,
                               selected ? JBColorWhite(0.0, 1.0) : JBColorWhite(0.29, 1.0), NO, 1);
            if (label) {
                JBSetFrame(label, CGRectMake(frame.origin.x - 8, CGRectGetMaxY(frame) + 2,
                                             side + 16, 15));
                JBSendV1(content, "addSubview:", label);
            }

            if (selected) {
                CGFloat d = side * 0.26;
                id badge = JBViewNew("UIView", CGRectMake(CGRectGetMaxX(frame) - d - 4,
                                                          frame.origin.y + 4, d, d));
                if (badge) {
                    JBSendV1(badge, "setBackgroundColor:", blue);
                    JBSendD(JBSend0(badge, "layer"), "setCornerRadius:", d * 0.5);
                    JBSendV1(content, "addSubview:", badge);
                    id check = JBLabel("✓", d * 0.72, JBColorWhite(1.0, 1.0), YES, 1);
                    if (check) {
                        JBSetFrame(check, CGRectMake(0, 0, d, d));
                        JBSendV1(badge, "addSubview:", check);
                    }
                }
            }
        }
    }
}

/* 唯一主题 cell：1.0.36 起固定双卡组合预览（上主卡条 / 下副卡点），主题共用同一个
 * SignalShape（全局一个蓝勾）；真机单/双卡形态由 SB 侧按实际卡数自动适配。 */
static void JBBuildSignalCard(id cell) { JBBuildSignalRow(cell, YES); }

/* ================= 蜂窝图标（网络制式徽章）25 款网格 =================
 * 与信号网格同构：5 套 × 5 款；徽章是横向胶囊（设计盒 120x64），故 tile 用横向矩形。
 * 主题共用 CellularShape（0..24）；状态栏文字由 SB 侧 hook 读当前网络在 5G/4G/LTE
 * 间自动切换（5GA 预留），设置页缩略图固定演示 5G。几何/命中走 JBCellTileFrame，
 * 构建与点击共用同一套坐标，避免错位。 */

#define JB_CELL_MARGIN      14.0
#define JB_CELL_GAP         7.0
#define JB_CELL_COLS        5
#define JB_CELL_SETS        5
#define JB_CELL_TOP_H       24.0
#define JB_CELL_GTITLE_H    18.0
#define JB_CELL_NAME_GAP    2.0
#define JB_CELL_NAME_H      15.0
#define JB_CELL_GROUP_PAD   6.0
#define JB_CELL_TILE_PADY   5.0   /* 徽章在 tile 内的上下留白 */

static const char *JB_CELL_GROUP_NAMES[JB_CELL_SETS] = {
    "第一套 · 经典五款",
    "第二套 · 潮酷材质",
    "第三套 · 国潮东方",
    "第四套 · 自然森系",
    "第五套 · 机甲航天"
};

/* 横向 tile 宽：5 列均分，clamp 46..72 */
static CGFloat JBCellTileW(CGSize size) {
    CGFloat byWidth = (size.width - 2.0 * JB_CELL_MARGIN - (JB_CELL_COLS - 1) * JB_CELL_GAP)
                      / (CGFloat)JB_CELL_COLS;
    if (byWidth > 72.0) byWidth = 72.0;
    if (byWidth < 46.0) byWidth = 46.0;
    return byWidth;
}
/* 徽章图宽/高（120x64 等比），tile 背景高 = 徽章高 + 上下留白 */
static CGFloat JBCellImgW(CGSize size) { return JBCellTileW(size) * 0.94; }
static CGFloat JBCellImgH(CGSize size) { return JBCellImgW(size) * 64.0 / 120.0; }
static CGFloat JBCellTileH(CGSize size) { return JBCellImgH(size) + 2.0 * JB_CELL_TILE_PADY; }

static CGFloat JBCellGroupH(CGSize size) {
    return JB_CELL_GTITLE_H + JBCellTileH(size) + JB_CELL_NAME_GAP
           + JB_CELL_NAME_H + JB_CELL_GROUP_PAD;
}
static CGFloat JBCellGridWidth(CGSize size) {
    return JBCellTileW(size) * JB_CELL_COLS + (JB_CELL_COLS - 1) * JB_CELL_GAP;
}
static CGFloat JBCellX0(CGSize size) {
    return (size.width - JBCellGridWidth(size)) * 0.5;
}

/* 全局 index（0..24）→ 横向 tile frame；构建与点击命中共用 */
static CGRect JBCellTileFrame(CGSize size, int index) {
    int set = index / JB_CELL_COLS;
    int col = index % JB_CELL_COLS;
    CGFloat w = JBCellTileW(size);
    CGFloat h = JBCellTileH(size);
    CGFloat y = JB_CELL_TOP_H + (CGFloat)set * JBCellGroupH(size) + JB_CELL_GTITLE_H;
    CGFloat x = JBCellX0(size) + (CGFloat)col * (w + JB_CELL_GAP);
    return CGRectMake(x, y, w, h);
}

static CGRect JBCellGroupTitleFrame(CGSize size, int set) {
    CGFloat y = JB_CELL_TOP_H + (CGFloat)set * JBCellGroupH(size) + 2.0;
    return CGRectMake(JB_CELL_MARGIN, y, size.width - 2.0 * JB_CELL_MARGIN, 15.0);
}

/* 注册主题 cellular cell（weak，不 retain），选主题后重建刷新 */
static NSHashTable *JBCellCellTable(void) {
    static NSHashTable *table = nil;
    if (!table) {
        id t = JBSend0((id)JBC("NSHashTable"), "weakObjectsHashTable");
        if (t) {
            JBSend0(t, "retain");   /* MRC 下静态单例持有一次，进程生命周期不释放 */
            table = (NSHashTable *)t;
        }
    }
    return table;
}
static void JBCellCellRegister(id cell) {
    if (!cell) return;
    JBSendV1(JBCellCellTable(), "addObject:", cell);
}

static void JBBuildCellularRow(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;

    int current = JBBridgeReadInt("CellularShape", 0);
    if (current < 0) current = 0;
    if (current >= JB_CELLULAR_STYLE_COUNT) current = JB_CELLULAR_STYLE_COUNT - 1;

    /* 顶部总标题 */
    id title = JBLabel("蜂窝 · 25 款（点卡片即选，状态栏 5G/4G/LTE 自动切换）",
                       12.5, JBColorWhite(0.42, 1.0), NO, 0);
    if (title) {
        JBSetFrame(title, CGRectMake(14, 5, size.width - 28, 18));
        JBSendV1(content, "addSubview:", title);
    }

    UIColor *blue = JBAccentBlue();
    id screen = JBSend0(JBC("UIScreen"), "mainScreen");
    double scale = screen ? ((double (*)(id, SEL))objc_msgSend)(screen, sel_registerName("scale")) : 2.0;
    if (scale < 1.0) scale = 2.0;

    for (int s = 0; s < JB_CELL_SETS; s++) {
        /* 套系小标题 */
        CGRect gt = JBCellGroupTitleFrame(size, s);
        id gl = JBLabel(JB_CELL_GROUP_NAMES[s], 11.5, JBColorWhite(0.50, 1.0), NO, 0);
        if (gl) {
            JBSetFrame(gl, gt);
            JBSendV1(content, "addSubview:", gl);
        }

        for (int col = 0; col < JB_CELL_COLS; col++) {
            int i = s * JB_CELL_COLS + col;
            CGRect frame = JBCellTileFrame(size, i);
            CGFloat tw = frame.size.width, th = frame.size.height;
            BOOL selected = (i == current);

            id tile = JBViewNew("UIView", frame);
            if (!tile) continue;
            JBSendV1(tile, "setBackgroundColor:", JBColorWhite(1.0, selected ? 0.10 : 0.05));
            id tileLayer = JBSend0(tile, "layer");
            JBSendD(tileLayer, "setCornerRadius:", 13.0);
            if (selected) {
                JBSendD(tileLayer, "setBorderWidth:", 2.0);
                CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(blue, sel_registerName("CGColor"));
                ((void (*)(id, SEL, CGColorRef))objc_msgSend)(tileLayer, sel_registerName("setBorderColor:"), cg);
            }
            JBSendV1(content, "addSubview:", tile);

            /* 横向徽章缩略图：设计盒 120x64，内部等比 fit 不变形 */
            CGFloat imgW = JBCellImgW(size);
            CGFloat imgH = JBCellImgH(size);
            CGRect imgFrame = CGRectMake((tw - imgW) * 0.5, (th - imgH) * 0.5, imgW, imgH);
            id iv = JBViewNew("UIImageView", imgFrame);
            if (iv) {
                CGImageRef cg = JBCellularCreateImage(i, "5G", imgW, imgH, scale);
                if (cg) {
                    id uiImage = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
                        (id)JBC("UIImage"), sel_registerName("imageWithCGImage:"), cg);
                    if (uiImage) JBSendV1(iv, "setImage:", uiImage);
                    CGImageRelease(cg);
                }
                JBSendV1(tile, "addSubview:", iv);
            }

            id label = JBLabel(JBCellularStyleName(i), tw < 56 ? 9.0 : 10.0,
                               selected ? JBColorWhite(0.0, 1.0) : JBColorWhite(0.29, 1.0), NO, 1);
            if (label) {
                JBSetFrame(label, CGRectMake(frame.origin.x - 8, CGRectGetMaxY(frame) + 2,
                                             tw + 16, 15));
                JBSendV1(content, "addSubview:", label);
            }

            if (selected) {
                CGFloat d = tw * 0.26;
                id badge = JBViewNew("UIView", CGRectMake(CGRectGetMaxX(frame) - d - 4,
                                                          frame.origin.y + 4, d, d));
                if (badge) {
                    JBSendV1(badge, "setBackgroundColor:", blue);
                    JBSendD(JBSend0(badge, "layer"), "setCornerRadius:", d * 0.5);
                    JBSendV1(content, "addSubview:", badge);
                    id check = JBLabel("✓", d * 0.72, JBColorWhite(1.0, 1.0), YES, 1);
                    if (check) {
                        JBSetFrame(check, CGRectMake(0, 0, d, d));
                        JBSendV1(badge, "addSubview:", check);
                    }
                }
            }
        }
    }
}

/* 唯一主题 cell：蜂窝没有单双卡切换器，直接按 CellularShape 渲染 25 款 */
static void JBBuildCellularCard(id cell) { JBBuildCellularRow(cell); }

/* ================= WiFi 图标 25 款网格 =================
 * 与蜂窝网格同构：5 套 × 5 款；WiFi 设计盒 72x54（4:3，比蜂窝胶囊更方），
 * tile 用近方形。主题共用 WifiShape（0..24）；状态栏由 SB 侧 hook 读真实
 * numberOfActiveBars 从内向外点亮，设置页缩略图固定演示满格 3 道弧。 */

#define JB_WIFI_MARGIN      14.0
#define JB_WIFI_GAP         7.0
#define JB_WIFI_COLS        5
#define JB_WIFI_SETS        5
#define JB_WIFI_TOP_H       24.0
#define JB_WIFI_GTITLE_H    18.0
#define JB_WIFI_NAME_GAP    2.0
#define JB_WIFI_NAME_H      15.0
#define JB_WIFI_GROUP_PAD   6.0
#define JB_WIFI_TILE_PADY   5.0

static const char *JB_WIFI_GROUP_NAMES[JB_WIFI_SETS] = {
    "第一套 · 经典五款",
    "第二套 · 潮酷材质",
    "第三套 · 国潮东方",
    "第四套 · 自然森系",
    "第五套 · 机甲航天"
};

static CGFloat JBWifiTileW(CGSize size) {
    CGFloat byWidth = (size.width - 2.0 * JB_WIFI_MARGIN - (JB_WIFI_COLS - 1) * JB_WIFI_GAP)
                      / (CGFloat)JB_WIFI_COLS;
    if (byWidth > 72.0) byWidth = 72.0;
    if (byWidth < 46.0) byWidth = 46.0;
    return byWidth;
}
static CGFloat JBWifiImgW(CGSize size) { return JBWifiTileW(size) * 0.94; }
static CGFloat JBWifiImgH(CGSize size) { return JBWifiImgW(size) * 54.0 / 72.0; }
static CGFloat JBWifiTileH(CGSize size) { return JBWifiImgH(size) + 2.0 * JB_WIFI_TILE_PADY; }
static CGFloat JBWifiGroupH(CGSize size) {
    return JB_WIFI_GTITLE_H + JBWifiTileH(size) + JB_WIFI_NAME_GAP
           + JB_WIFI_NAME_H + JB_WIFI_GROUP_PAD;
}
static CGFloat JBWifiGridWidth(CGSize size) {
    return JBWifiTileW(size) * JB_WIFI_COLS + (JB_WIFI_COLS - 1) * JB_WIFI_GAP;
}
static CGFloat JBWifiX0(CGSize size) {
    return (size.width - JBWifiGridWidth(size)) * 0.5;
}

/* 全局 index（0..24）→ 近方形 tile frame；构建与点击命中共用 */
static CGRect JBWifiTileFrame(CGSize size, int index) {
    int set = index / JB_WIFI_COLS;
    int col = index % JB_WIFI_COLS;
    CGFloat w = JBWifiTileW(size);
    CGFloat h = JBWifiTileH(size);
    CGFloat y = JB_WIFI_TOP_H + (CGFloat)set * JBWifiGroupH(size) + JB_WIFI_GTITLE_H;
    CGFloat x = JBWifiX0(size) + (CGFloat)col * (w + JB_WIFI_GAP);
    return CGRectMake(x, y, w, h);
}
static CGRect JBWifiGroupTitleFrame(CGSize size, int set) {
    CGFloat y = JB_WIFI_TOP_H + (CGFloat)set * JBWifiGroupH(size) + 2.0;
    return CGRectMake(JB_WIFI_MARGIN, y, size.width - 2.0 * JB_WIFI_MARGIN, 15.0);
}

/* 注册主题 wifi cell（weak，不 retain），选主题后重建刷新 */
static NSHashTable *JBWifiCellTable(void) {
    static NSHashTable *table = nil;
    if (!table) {
        id t = JBSend0((id)JBC("NSHashTable"), "weakObjectsHashTable");
        if (t) {
            JBSend0(t, "retain");   /* MRC 下静态单例持有一次，进程生命周期不释放 */
            table = (NSHashTable *)t;
        }
    }
    return table;
}
static void JBWifiCellRegister(id cell) {
    if (!cell) return;
    JBSendV1(JBWifiCellTable(), "addObject:", cell);
}

static void JBBuildWifiRow(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;

    int current = JBBridgeReadInt("WifiShape", 0);
    if (current < 0) current = 0;
    if (current >= JB_WIFI_STYLE_COUNT) current = JB_WIFI_STYLE_COUNT - 1;

    /* 顶部总标题 */
    id title = JBLabel("WiFi · 25 款（点卡片即选，随真实信号强度点亮）",
                       12.5, JBColorWhite(0.42, 1.0), NO, 0);
    if (title) {
        JBSetFrame(title, CGRectMake(14, 5, size.width - 28, 18));
        JBSendV1(content, "addSubview:", title);
    }

    UIColor *blue = JBAccentBlue();
    id screen = JBSend0(JBC("UIScreen"), "mainScreen");
    double scale = screen ? ((double (*)(id, SEL))objc_msgSend)(screen, sel_registerName("scale")) : 2.0;
    if (scale < 1.0) scale = 2.0;

    for (int s = 0; s < JB_WIFI_SETS; s++) {
        /* 套系小标题 */
        CGRect gt = JBWifiGroupTitleFrame(size, s);
        id gl = JBLabel(JB_WIFI_GROUP_NAMES[s], 11.5, JBColorWhite(0.50, 1.0), NO, 0);
        if (gl) {
            JBSetFrame(gl, gt);
            JBSendV1(content, "addSubview:", gl);
        }

        for (int col = 0; col < JB_WIFI_COLS; col++) {
            int i = s * JB_WIFI_COLS + col;
            CGRect frame = JBWifiTileFrame(size, i);
            CGFloat tw = frame.size.width, th = frame.size.height;
            BOOL selected = (i == current);

            id tile = JBViewNew("UIView", frame);
            if (!tile) continue;
            JBSendV1(tile, "setBackgroundColor:", JBColorWhite(1.0, selected ? 0.10 : 0.05));
            id tileLayer = JBSend0(tile, "layer");
            JBSendD(tileLayer, "setCornerRadius:", 13.0);
            if (selected) {
                JBSendD(tileLayer, "setBorderWidth:", 2.0);
                CGColorRef cg = ((CGColorRef (*)(id, SEL))objc_msgSend)(blue, sel_registerName("CGColor"));
                ((void (*)(id, SEL, CGColorRef))objc_msgSend)(tileLayer, sel_registerName("setBorderColor:"), cg);
            }
            JBSendV1(content, "addSubview:", tile);

            /* 近方形缩略图：设计盒 72x54，内部等比 fit 不变形；固定满格 3 道弧演示 */
            CGFloat imgW = JBWifiImgW(size);
            CGFloat imgH = JBWifiImgH(size);
            CGRect imgFrame = CGRectMake((tw - imgW) * 0.5, (th - imgH) * 0.5, imgW, imgH);
            id iv = JBViewNew("UIImageView", imgFrame);
            if (iv) {
                CGImageRef cg = JBWifiCreateImage(i, 3, imgW, imgH, scale);
                if (cg) {
                    id uiImage = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
                        (id)JBC("UIImage"), sel_registerName("imageWithCGImage:"), cg);
                    if (uiImage) JBSendV1(iv, "setImage:", uiImage);
                    CGImageRelease(cg);
                }
                JBSendV1(tile, "addSubview:", iv);
            }

            id label = JBLabel(JBWifiStyleName(i), tw < 56 ? 9.0 : 10.0,
                               selected ? JBColorWhite(0.0, 1.0) : JBColorWhite(0.29, 1.0), NO, 1);
            if (label) {
                JBSetFrame(label, CGRectMake(frame.origin.x - 8, CGRectGetMaxY(frame) + 2,
                                             tw + 16, 15));
                JBSendV1(content, "addSubview:", label);
            }

            if (selected) {
                CGFloat d = tw * 0.26;
                id badge = JBViewNew("UIView", CGRectMake(CGRectGetMaxX(frame) - d - 4,
                                                          frame.origin.y + 4, d, d));
                if (badge) {
                    JBSendV1(badge, "setBackgroundColor:", blue);
                    JBSendD(JBSend0(badge, "layer"), "setCornerRadius:", d * 0.5);
                    JBSendV1(content, "addSubview:", badge);
                    id check = JBLabel("✓", d * 0.72, JBColorWhite(1.0, 1.0), YES, 1);
                    if (check) {
                        JBSetFrame(check, CGRectMake(0, 0, d, d));
                        JBSendV1(badge, "addSubview:", check);
                    }
                }
            }
        }
    }
}

/* 唯一主题 cell：WiFi 直接按 WifiShape 渲染 25 款 */
static void JBBuildWifiCard(id cell) { JBBuildWifiRow(cell); }

/* ---------------- hub 分组主页：2×2 入口卡片 + 子页返回行 ---------------- */

#define JB_HUB_GAP 12.0
#define JB_HUB_PAD 14.0

static CGRect JBHubCardFrame(CGSize size, int index) {
    const int rows = 3; /* 5 张卡：前 4 张 2×2，第 5 张 Duo 跨两列横幅 */
    int col = index % 2;
    int row = index / 2;
    CGFloat w = (size.width - JB_HUB_PAD * 2.0 - JB_HUB_GAP) / 2.0;
    CGFloat h = (size.height - JB_HUB_PAD * 2.0 - JB_HUB_GAP * (rows - 1)) / rows;
    CGFloat x = JB_HUB_PAD + (CGFloat)col * (w + JB_HUB_GAP);
    CGFloat y = JB_HUB_PAD + (CGFloat)row * (h + JB_HUB_GAP);
    if (index == 4) { /* Duo 三合一：第三行跨两列横幅 */
        x = JB_HUB_PAD;
        w = size.width - JB_HUB_PAD * 2.0;
    }
    return CGRectMake(x, y, w, h);
}

static const char *JB_HUB_NAME[5] = {"电池图标", "信号图标", "WiFi 图标", "蜂窝图标", "Duo 三合一"};
static const char *JB_HUB_SUB[5]  = {"形状 · 颜色 · 描边", "35 款主题 · 自动适配", "25 款主题 · 信号强度", "25 款主题 · 5G/4G/LTE", "原装圆环 · 增强可选"};
static const int JB_HUB_AVAIL[5]  = {1, 1, 1, 1, 1};
/* 图标底色（饱和）RGB；不可用项统一灰。蜂窝用青蓝 teal，区别于信号紫/WiFi 蓝/电池绿；
 * Duo 用深灰黑，贴合 iPhone Duo 原装黑白圆环。 */
static const double JB_HUB_ICON_RGB[5][3] = {
    {0.180, 0.810, 0.340},
    {0.420, 0.360, 0.980},
    {0.000, 0.478, 1.000},
    {0.050, 0.720, 0.780},
    {0.120, 0.120, 0.140}
};

/* 在 side×side 位图上画白色 glyph（电池/信号条/WiFi/SIM），返回 UIImage。
 * 所有圆角半径都 clamp 到短边一半以内，避免 CGPathAddRoundedRect 断言。 */
static UIImage *JBHubGlyphImage(int index, CGFloat side, double scale) {
    if (side <= 1.0) return nil;
    if (scale <= 0.0) scale = 2.0;
    size_t px = (size_t)ceil(side * scale);
    if (px < 4) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, px, px, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextScaleCTM(ctx, scale, scale);
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextSetLineWidth(ctx, side * 0.075);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    const CGFloat PI = 3.14159265358979323846;
    CGFloat s = side;

    if (index == 0) {
        /* 电池：描边外壳 + 右侧凸耳 + 内部电量 */
        CGRect body = CGRectMake(s*0.10, s*0.30, s*0.66, s*0.40);
        CGFloat br = MIN(s*0.09, MIN(body.size.width, body.size.height)*0.5);
        CGPathRef p = CGPathCreateWithRoundedRect(body, br, br, NULL);
        CGContextAddPath(ctx, p); CGContextStrokePath(ctx); CGPathRelease(p);
        CGRect tip = CGRectMake(s*0.79, s*0.42, s*0.07, s*0.16);
        CGFloat tr = MIN(s*0.025, MIN(tip.size.width, tip.size.height)*0.5);
        CGPathRef t = CGPathCreateWithRoundedRect(tip, tr, tr, NULL);
        CGContextAddPath(ctx, t); CGContextFillPath(ctx); CGPathRelease(t);
        CGRect fill = CGRectMake(s*0.165, s*0.365, s*0.44, s*0.27);
        CGFloat fr = MIN(s*0.045, MIN(fill.size.width, fill.size.height)*0.5);
        CGPathRef f = CGPathCreateWithRoundedRect(fill, fr, fr, NULL);
        CGContextAddPath(ctx, f); CGContextFillPath(ctx); CGPathRelease(f);
    } else if (index == 1) {
        /* 信号：4 根递增圆角竖条，底部对齐 */
        int n = 4;
        CGFloat bw = s*0.105, gap = s*0.055;
        CGFloat totalW = n*bw + (n-1)*gap;
        CGFloat x0 = (s-totalW)*0.5;
        CGFloat baseY = s*0.74;
        CGFloat hs[4] = {s*0.20, s*0.32, s*0.44, s*0.56};
        for (int i = 0; i < n; i++) {
            CGRect b = CGRectMake(x0 + i*(bw+gap), baseY-hs[i], bw, hs[i]);
            CGFloat rr = MIN(bw*0.5, MIN(b.size.width, b.size.height)*0.5);
            CGPathRef q = CGPathCreateWithRoundedRect(b, rr, rr, NULL);
            CGContextAddPath(ctx, q); CGContextFillPath(ctx); CGPathRelease(q);
        }
    } else if (index == 2) {
        /* WiFi：3 道上凸圆弧 + 底部圆点（CG 坐标原点在左下） */
        CGFloat cx = s*0.5, cy = s*0.20;
        CGFloat rs[3] = {s*0.16, s*0.30, s*0.44};
        for (int i = 0; i < 3; i++) {
            CGContextAddArc(ctx, cx, cy, rs[i], PI*0.25, PI*0.75, 0);
            CGContextStrokePath(ctx);
        }
        CGFloat dr = s*0.055;
        CGContextFillEllipseInRect(ctx, CGRectMake(cx-dr, cy-dr, dr*2, dr*2));
    } else {
        /* 蜂窝/SIM：描边卡 + 芯片 + 横线 */
        CGRect card = CGRectMake(s*0.20, s*0.16, s*0.60, s*0.68);
        CGFloat cr = MIN(s*0.10, MIN(card.size.width, card.size.height)*0.5);
        CGPathRef p = CGPathCreateWithRoundedRect(card, cr, cr, NULL);
        CGContextAddPath(ctx, p); CGContextStrokePath(ctx); CGPathRelease(p);
        CGRect chip = CGRectMake(s*0.36, s*0.40, s*0.28, s*0.22);
        CGFloat chr = MIN(s*0.035, MIN(chip.size.width, chip.size.height)*0.5);
        CGPathRef c = CGPathCreateWithRoundedRect(chip, chr, chr, NULL);
        CGContextAddPath(ctx, c); CGContextFillPath(ctx); CGPathRelease(c);
        CGContextMoveToPoint(ctx, s*0.42, s*0.51);
        CGContextAddLineToPoint(ctx, s*0.58, s*0.51);
        CGContextStrokePath(ctx);
    }

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    UIImage *ui = nil;
    if (img) {
        ui = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
            (id)JBC("UIImage"), sel_registerName("imageWithCGImage:"), img);
        CGImageRelease(img);
    }
    return ui;
}

static void JBBuildHub(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;
    double scale = 2.0;
    id screen = JBSend0(JBC("UIScreen"), "mainScreen");
    if (screen) {
        double sc = ((double (*)(id, SEL))objc_msgSend)(screen, sel_registerName("scale"));
        if (sc > 0.0) scale = sc;
    }
    for (int i = 0; i < 5; i++) {
        CGRect f = JBHubCardFrame(size, i);
        BOOL avail = JB_HUB_AVAIL[i] != 0;
        BOOL duo = (i == 4);
        id card = JBViewNew("UIView", f);
        if (!card) continue;
        if (avail) {
            JBSendV1(card, "setBackgroundColor:",
                     JBColorRGBA(JB_HUB_ICON_RGB[i][0], JB_HUB_ICON_RGB[i][1], JB_HUB_ICON_RGB[i][2], 0.10));
        } else {
            JBSendV1(card, "setBackgroundColor:", JBColorWhite(0.955, 1.0));
        }
        JBSendD(JBSend0(card, "layer"), "setCornerRadius:", 16.0);
        JBSendV1(content, "addSubview:", card);

        /* 彩色图标底 + 白色 glyph；Duo 横幅卡图标垂直居中，其余左上 */
        CGFloat iconSide = 50.0;
        CGRect iconFrame = duo
            ? CGRectMake(16, (f.size.height - iconSide) * 0.5, iconSide, iconSide)
            : CGRectMake(14, 14, iconSide, iconSide);
        id iconBg = JBViewNew("UIView", iconFrame);
        if (iconBg) {
            if (avail)
                JBSendV1(iconBg, "setBackgroundColor:",
                         JBColorRGBA(JB_HUB_ICON_RGB[i][0], JB_HUB_ICON_RGB[i][1], JB_HUB_ICON_RGB[i][2], 1.0));
            else
                JBSendV1(iconBg, "setBackgroundColor:", JBColorWhite(0.78, 1.0));
            JBSendD(JBSend0(iconBg, "layer"), "setCornerRadius:", 13.0);
            JBSendV1(card, "addSubview:", iconBg);

            if (duo) {
                /* Duo 入口直接复用权威绘制层：深底上的白色原装圆环（64% / WiFi 满格） */
                JBDuoState st = {0};
                st.valid = 1;
                st.batteryPct = 64;
                st.wifiOn = 1;
                st.wifiBars = 3;
                st.cellBars = 4;
                st.cellTotal = 4;
                st.dark = 1;
                JBDuoPrefs pf = JBDuoDefaultPrefs();
                CGFloat gs = iconSide * 0.82;
                CGImageRef duoImg = JBDuoCreateImage(gs, gs, scale, &st, &pf);
                if (duoImg) {
                    UIImage *duoUI = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
                        (id)JBC("UIImage"), sel_registerName("imageWithCGImage:"), duoImg);
                    CGImageRelease(duoImg);
                    if (duoUI) {
                        id iv = JBViewNew("UIImageView",
                                          CGRectMake((iconSide - gs) * 0.5, (iconSide - gs) * 0.5, gs, gs));
                        if (iv) {
                            JBSendV1(iv, "setImage:", duoUI);
                            JBSendV1(iconBg, "addSubview:", iv);
                        }
                    }
                }
            } else {
                UIImage *glyph = JBHubGlyphImage(i, iconSide, scale);
                if (glyph) {
                    id iv = JBViewNew("UIImageView",
                                      CGRectMake(iconSide*0.18, iconSide*0.18, iconSide*0.64, iconSide*0.64));
                    if (iv) {
                        JBSendV1(iv, "setImage:", glyph);
                        JBSendV1(iconBg, "addSubview:", iv);
                    }
                }
            }
        }

        /* Duo 横幅：文字在图标右侧垂直居中；其余小卡：名称/副标题在图标下方 */
        CGFloat textX = duo ? 80.0 : 14.0;
        CGFloat textW = f.size.width - textX - (duo ? 46.0 : 28.0);
        CGRect nameFrame = duo
            ? CGRectMake(textX, f.size.height * 0.5 - 21, textW, 22)
            : CGRectMake(14, 74, f.size.width - 28, 22);
        CGRect subFrame = duo
            ? CGRectMake(textX, f.size.height * 0.5 + 3, textW, 16)
            : CGRectMake(14, 98, f.size.width - 28, 16);
        id name = JBLabel(JB_HUB_NAME[i], 16.5,
                          avail ? JBColorWhite(0.0, 1.0) : JBColorWhite(0.45, 1.0), YES, 0);
        if (name) {
            JBSetFrame(name, nameFrame);
            JBSendV1(card, "addSubview:", name);
        }
        id sub = JBLabel(JB_HUB_SUB[i], 11.5,
                         avail ? JBColorWhite(0.42, 1.0) : JBColorWhite(0.55, 1.0), NO, 0);
        if (sub) {
            JBSetFrame(sub, subFrame);
            JBSendV1(card, "addSubview:", sub);
        }
        if (avail) {
            id chev = JBLabel("\xE2\x80\xBA", 22.0, JBColorWhite(0.60, 1.0), NO, 1); /* › */
            if (chev) {
                CGRect cf = duo
                    ? CGRectMake(f.size.width - 38, (f.size.height - 26) * 0.5, 26, 26)
                    : CGRectMake(f.size.width - 36, 8, 26, 26);
                JBSetFrame(chev, cf);
                JBSendV1(card, "addSubview:", chev);
            }
        } else {
            id tag = JBLabel("即将推出", 10.0, JBColorWhite(0.55, 1.0), NO, 1);
            if (tag) {
                JBSetFrame(tag, CGRectMake(f.size.width - 80, 18, 66, 18));
                JBSendV1(card, "addSubview:", tag);
            }
        }
    }
}

static void JBBuildBack(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;
    id label = JBLabel("\xE2\x80\xB9  返回分组", 17.0, JBAccentBlue(), NO, 0); /* ‹ 返回分组 */
    if (label) {
        JBSetFrame(label, CGRectMake(16, 0, size.width - 32, size.height));
        JBSendV1(content, "addSubview:", label);
    }
}

/* ---------------- 胶囊单选题（转圈时机 / 转动方式） ---------------- */

static CGRect JBPillRect(CGSize size, int index, int count) {
    const CGFloat margin = 16.0, gap = 8.0, h = 34.0;
    CGFloat w = (size.width - margin * 2.0 - (count - 1) * gap) / count;
    return CGRectMake(margin + index * (w + gap), (size.height - h) * 0.5, w, h);
}

static void JBBuildPills(id cell, const char *kind) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;
    BOOL axis = JBEq(kind, "spinAxis");
    int count = axis ? 2 : 5;
    int current = axis ? JBBridgeReadInt("SpinAxis", 0) : JBBridgeReadInt("SpinWhen", 1);
    if (current < 0) current = 0;
    if (current >= count) current = count - 1;
    UIColor *blue = JBAccentBlue();

    for (int i = 0; i < count; i++) {
        CGRect frame = JBPillRect(size, i, count);
        BOOL on = (i == current);
        id pill = JBViewNew("UIView", frame);
        if (!pill) continue;
        JBSendV1(pill, "setBackgroundColor:", on ? blue : JBColorWhite(0.937, 1.0));
        JBSendD(JBSend0(pill, "layer"), "setCornerRadius:", 12.0);
        JBSendV1(content, "addSubview:", pill);
        const char *text = axis ? JBSpinAxisName[i] : JBSpinWhenName[i];
        id label = JBLabel(text, count > 2 ? 12.5 : 13.5,
                           on ? JBColorWhite(1.0, 1.0) : JBColorWhite(0.28, 1.0), NO, 1);
        if (label) {
            JBSetFrame(label, CGRectMake(0, 0, frame.size.width, frame.size.height));
            JBSendV1(pill, "addSubview:", label);
        }
    }
}

static void JBBuildStepper(id cell, const char *kind) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;
    const char *title = JBTitleText(cell);

    id label = JBLabel(title ? title : "", 17, JBColorWhite(0.0, 1.0), NO, 0);
    if (label) {
        JBSetFrame(label, CGRectMake(16, (size.height - 22) * 0.5, size.width * 0.5, 22));
        JBSendV1(content, "addSubview:", label);
    }

    CGRect box = JBStepperBox(size);
    id boxView = JBViewNew("UIView", box);
    if (!boxView) return;
    JBSendV1(boxView, "setBackgroundColor:", JBColorWhite(0.937, 1.0));
    JBSendD(JBSend0(boxView, "layer"), "setCornerRadius:", 9.0);
    JBSendV1(content, "addSubview:", boxView);

    UIColor *blue = JBAccentBlue();
    id minus = JBLabel("−", 22, blue, NO, 1);
    if (minus) {
        JBSetFrame(minus, CGRectMake(0, 0, 38, box.size.height));
        JBSendV1(boxView, "addSubview:", minus);
    }
    id plus = JBLabel("+", 20, blue, NO, 1);
    if (plus) {
        JBSetFrame(plus, CGRectMake(box.size.width - 38, 0, 38, box.size.height));
        JBSendV1(boxView, "addSubview:", plus);
    }
    char valueText[16];
    if (JBEq(kind, "batterySize") || JBEq(kind, "signalSize") ||
        JBEq(kind, "cellularSize") || JBEq(kind, "wifiSize") ||
        JBEq(kind, "duoSize") || JBEq(kind, "duoFontScale"))
        snprintf(valueText, sizeof valueText, "%.2f", JBStepperValue(kind));
    else
        snprintf(valueText, sizeof valueText, "%.1f", JBStepperValue(kind));
    id value = JBLabel(valueText, 17, JBColorWhite(0.0, 1.0), NO, 1);
    if (value) {
        JBSetFrame(value, CGRectMake(38, 0, box.size.width - 76, box.size.height));
        JBSendV1(boxView, "addSubview:", value);
    }

    for (int i = 0; i < 2; i++) {
        CGFloat x = (i == 0) ? 38 : box.size.width - 38;
        id sep = JBViewNew("UIView", CGRectMake(x, 6, 0.5, box.size.height - 12));
        if (sep) {
            JBSendV1(sep, "setBackgroundColor:", JBColorWhite(0.875, 1.0));
            JBSendV1(boxView, "addSubview:", sep);
        }
    }
}

/* ---------------- Duo 数字位置三选一（关闭 / 环顶缺口 / 环内居中） ---------------- */

static void JBBuildDuoNumPos(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;
    const int count = 3;
    int current = JBBridgeReadInt("DuoNumPos", 0);
    if (current < 0) current = 0;
    if (current > count - 1) current = count - 1;
    UIColor *blue = JBAccentBlue();
    const char *names[3] = {"关闭", "环顶缺口", "环内居中"};
    for (int i = 0; i < count; i++) {
        CGRect frame = JBPillRect(size, i, count);
        BOOL on = (i == current);
        id pill = JBViewNew("UIView", frame);
        if (!pill) continue;
        JBSendV1(pill, "setBackgroundColor:", on ? blue : JBColorWhite(0.937, 1.0));
        JBSendD(JBSend0(pill, "layer"), "setCornerRadius:", 12.0);
        JBSendV1(content, "addSubview:", pill);
        id label = JBLabel(names[i], 13.5,
                           on ? JBColorWhite(1.0, 1.0) : JBColorWhite(0.28, 1.0), NO, 1);
        if (label) {
            JBSetFrame(label, CGRectMake(0, 0, frame.size.width, frame.size.height));
            JBSendV1(pill, "addSubview:", label);
        }
    }
}

/* ---------------- Duo 颜色模式四选一（自适应 / 白 / 黑 / 自定义） ---------------- */

static void JBBuildDuoColorMode(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;
    const int count = 3;
    /* 与 SB 侧一致的迁移：DuoColorMode 缺省(-1)时从旧 DuoAdaptiveColor 推断；
     * 旧版「自定义」值 3 已下线，归并到 0 自适应。 */
    int current = JBBridgeReadInt("DuoColorMode", -1);
    if (current < 0) current = JBBridgeReadInt("DuoAdaptiveColor", 1) ? 0 : 2;
    if (current < 0) current = 0;
    if (current > count - 1) current = 0;
    UIColor *blue = JBAccentBlue();
    const char *names[3] = {"自适应", "白色", "黑色"};
    for (int i = 0; i < count; i++) {
        CGRect frame = JBPillRect(size, i, count);
        BOOL on = (i == current);
        id pill = JBViewNew("UIView", frame);
        if (!pill) continue;
        JBSendV1(pill, "setBackgroundColor:", on ? blue : JBColorWhite(0.937, 1.0));
        JBSendD(JBSend0(pill, "layer"), "setCornerRadius:", 12.0);
        JBSendV1(content, "addSubview:", pill);
        id label = JBLabel(names[i], 12.5,
                           on ? JBColorWhite(1.0, 1.0) : JBColorWhite(0.28, 1.0), NO, 1);
        if (label) {
            JBSetFrame(label, CGRectMake(0, 0, frame.size.width, frame.size.height));
            JBSendV1(pill, "addSubview:", label);
        }
    }
}

/* 自定义颜色（取色器 / hex 输入）已按需求移除：Duo 颜色仅保留 自适应 / 白 / 黑 三段。 */

/* ---------------- Duo 外观预览（Prefs 进程用示例状态渲染，形态随偏好实时变） ---------------- */

/* 预览卡内单个状态缩略图：圆角底 + Duo 渲染图 + 底部小标签。
 * 缩略图统一用自适应配色（colorMode=0），直观展示深底白 / 浅底黑。 */
static void JBDuoAddThumb(id card, double scale, CGFloat cx, CGFloat y, CGFloat side,
                          int dark, int dual, int airplane, int charging,
                          int wifiOn, const char *netType, const char *label) {
    id bg = JBViewNew("UIView", CGRectMake(cx - side * 0.5, y, side, side));
    if (!bg) return;
    JBSendV1(bg, "setBackgroundColor:",
             dark ? JBColorWhite(0.13, 1.0) : JBColorWhite(0.955, 1.0));
    JBSendD(JBSend0(bg, "layer"), "setCornerRadius:", 12.0);
    JBSendV1(card, "addSubview:", bg);

    JBDuoState st;
    memset(&st, 0, sizeof(st));
    st.valid = 1;
    st.batteryPct = 64;
    st.charging = charging ? 1 : 0;
    st.cellBars = 4;
    st.cellTotal = 4;
    st.cellBars2 = dual ? 4 : 0;   /* 双卡满格 8 点；单卡 4 点 */
    st.dualSim = dual ? 1 : 0;
    st.dark = dark ? 1 : 0;
    st.airplane = airplane ? 1 : 0;
    if (airplane) {
        st.wifiOn = 0; st.wifiBars = 0;
    } else if (wifiOn) {
        st.wifiOn = 1; st.wifiBars = 3;
    } else {
        st.wifiOn = 0; st.wifiBars = 0;
        if (netType) snprintf(st.netType, sizeof(st.netType), "%s", netType);
    }

    JBDuoPrefs pf = JBDuoDefaultPrefs();
    pf.colorMode = 0;
    pf.adaptive = 1;
    pf.airplane = 1;
    pf.bolt = charging ? 1 : 0;
    pf.netType = netType ? 1 : 0;

    CGFloat imgSide = side - 12.0;
    CGImageRef img = JBDuoCreateImage(imgSide, imgSide, scale, &st, &pf);
    if (img) {
        UIImage *ui = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
            (id)JBC("UIImage"), sel_registerName("imageWithCGImage:"), img);
        CGImageRelease(img);
        if (ui) {
            id iv = JBViewNew("UIImageView",
                CGRectMake((side - imgSide) * 0.5, (side - imgSide) * 0.5, imgSide, imgSide));
            if (iv) {
                JBSendV1(iv, "setImage:", ui);
                JBSendV1(bg, "addSubview:", iv);
            }
        }
    }

    id lab = JBLabel(label, 9.0, JBColorWhite(0.50, 1.0), NO, 1);
    if (lab) {
        JBSetFrame(lab, CGRectMake(cx - side * 0.5 - 6.0, y + side + 1.0, side + 12.0, 12.0));
        JBSendV1(card, "addSubview:", lab);
    }
}

static void JBBuildDuoPreview(id cell) {
    CGSize size = JBContentSize(cell);
    id content = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!content) return;

    CGFloat pad = 14.0;
    CGRect box = CGRectMake(pad, 10.0, size.width - pad * 2.0, size.height - 20.0);
    id card = JBViewNew("UIView", box);
    if (!card) return;
    JBSendV1(card, "setBackgroundColor:", JBColorWhite(0.955, 1.0));
    JBSendD(JBSend0(card, "layer"), "setCornerRadius:", 14.0);
    JBSendV1(content, "addSubview:", card);

    double scale = 2.0;
    id screen = JBSend0(JBC("UIScreen"), "mainScreen");
    if (screen) {
        double sc = ((double (*)(id, SEL))objc_msgSend)(screen, sel_registerName("scale"));
        if (sc > 0.0) scale = sc;
    }

    int netOn = JBBridgeReadInt("DuoNetType", 0);
    int boltOn = JBBridgeReadInt("DuoBolt", 0);
    int airOn = JBBridgeReadInt("DuoAirplane", 1);
    int mode = JBBridgeReadInt("DuoColorMode", -1);
    if (mode < 0) mode = JBBridgeReadInt("DuoAdaptiveColor", 1) ? 0 : 2;
    if (mode < 0) mode = 0;
    if (mode > 2) mode = 0;   /* 旧版自定义值 3 已下线，归并到自适应 */

    /* 主预览状态优先级：飞行模式 > 无 WiFi 显制式 > 常规 WiFi；开闪电则模拟充电 */
    JBDuoState st;
    memset(&st, 0, sizeof(st));
    st.valid = 1;
    st.batteryPct = 64;
    st.charging = boltOn ? 1 : 0;
    st.cellBars = 4;
    st.cellTotal = 4;
    st.cellBars2 = 4;   /* 主预览固定双卡满格，展示底部 8 点；真机单卡自动回退 4 点 */
    st.dualSim = 1;
    st.dark = 0;
    if (airOn) {
        st.airplane = 1;
    } else if (netOn) {
        st.wifiOn = 0;
        st.wifiBars = 0;
        snprintf(st.netType, sizeof(st.netType), "5G");
    } else {
        st.wifiOn = 1;
        st.wifiBars = 3;
    }

    JBDuoPrefs pf = JBDuoDefaultPrefs();
    pf.numPos = JBBridgeReadInt("DuoNumPos", 0);
    pf.fontScale = JBBridgeReadNumber("DuoFontScale", 1.0);
    pf.bolt = boltOn;
    pf.stateColor = JBBridgeReadInt("DuoStateColor", 0);
    pf.netType = netOn;
    pf.airplane = airOn;
    pf.colorMode = mode;
    pf.adaptive = (mode == 0) ? 1 : 0;
    /* 预览固定默认 scale/offset/center：整体大小与位置在真机状态栏微调 */

    /* 主图衬底：固定白图标用深底；固定黑 / 自适应（浅底示例）用浅底。 */
    CGFloat mainBox = 128.0;
    CGFloat mainY = 4.0;
    id mainBg = JBViewNew("UIView",
                           CGRectMake((box.size.width - mainBox) * 0.5, mainY, mainBox, mainBox));
    if (mainBg) {
        int darkBg = (mode == 1);
        JBSendV1(mainBg, "setBackgroundColor:",
                 darkBg ? JBColorWhite(0.13, 1.0) : JBColorWhite(0.955, 1.0));
        JBSendD(JBSend0(mainBg, "layer"), "setCornerRadius:", 16.0);
        JBSendV1(card, "addSubview:", mainBg);
    }

    CGFloat imgSide = 114.0;
    CGImageRef img = JBDuoCreateImage(imgSide, imgSide, scale, &st, &pf);
    if (img) {
        UIImage *ui = ((id (*)(id, SEL, CGImageRef))objc_msgSend)(
            (id)JBC("UIImage"), sel_registerName("imageWithCGImage:"), img);
        CGImageRelease(img);
        if (ui) {
            id iv = JBViewNew("UIImageView",
                              CGRectMake((mainBox - imgSide) * 0.5, (mainBox - imgSide) * 0.5,
                                         imgSide, imgSide));
            if (iv) {
                JBSendV1(iv, "setImage:", ui);
                JBSendV1(mainBg, "addSubview:", iv);
            }
        }
    }

    /* 4 个状态缩略图：深底双卡 / 浅底单卡 / 飞行模式 / 充电中 */
    CGFloat thumbSide = 50.0, gap = 12.0;
    CGFloat totalW = 4 * thumbSide + 3 * gap;
    CGFloat startX = (box.size.width - totalW) * 0.5;
    CGFloat thumbY = mainY + mainBox + 10.0;
    JBDuoAddThumb(card, scale, startX + thumbSide * 0.5, thumbY, thumbSide,
                  1, 1, 0, 0, 1, NULL, "深底双卡");
    JBDuoAddThumb(card, scale, startX + thumbSide * 1.5 + gap, thumbY, thumbSide,
                  0, 0, 0, 0, 1, NULL, "浅底单卡");
    JBDuoAddThumb(card, scale, startX + thumbSide * 2.5 + gap * 2, thumbY, thumbSide,
                  0, 1, 1, 0, 0, NULL, "飞行模式");
    JBDuoAddThumb(card, scale, startX + thumbSide * 3.5 + gap * 3, thumbY, thumbSide,
                  0, 1, 0, 1, 1, NULL, "充电中");

    id hint = JBLabel("示例64% · 双卡8点/单卡4点 · 颜色/飞行实时预览 · 大小位置真机微调", 10.0,
                      JBColorWhite(0.50, 1.0), NO, 1);
    if (hint) {
        JBSetFrame(hint, CGRectMake(0, box.size.height - 22.0, box.size.width, 14.0));
        JBSendV1(card, "addSubview:", hint);
    }
}

static void JBRebuild(id cell);
static void JBRebuildDuoPreview(void);
static void JBRebuildAllSignalCells(void);
static void JBRebuildAllCellularCells(void);
static void JBRebuildAllWifiCells(void);

/* 递归在视图树里找 UISwitch 并同步开关状态（蜂窝子页只有一个“启用蜂窝图标”开关）。 */
static void JBSetSwitchOnInView(UIView *view, BOOL on) {
    if (!view) return;
    if ([view isKindOfClass:[UISwitch class]]) {
        [(UISwitch *)view setOn:on animated:YES];
        return;
    }
    for (UIView *sub in view.subviews) JBSetSwitchOnInView(sub, on);
}

/* 点选蜂窝主题后，把当前设置页可见的启用开关视觉同步为 ON。
 * 偏好已由 JBBridgeCommit 写入并通知 SpringBoard，这里只补 PSSwitchCell 的 UI 刷新，
 * 否则直接写 NSUserDefaults 后系统开关仍停在 off（1.0.34 真机反馈）。 */
static void JBRefreshCellularSwitch(void) {
    void *raw = JBBridgeControllerRaw();
    id ctrl = raw ? (id)raw : nil;
    if (!ctrl) return;
    id table = nil;
    if (JBResponds(ctrl, "tableView")) table = JBSend0(ctrl, "tableView");
    if (!table && JBResponds(ctrl, "table")) table = JBSend0(ctrl, "table");
    if (!table) {
        id view = JBSend0(ctrl, "view");
        if (view && JBResponds(view, "visibleCells")) table = view;
    }
    if (!table || !JBResponds(table, "visibleCells")) return;
    id cells = JBSend0(table, "visibleCells");
    if (!cells) return;
    NSUInteger n = ((NSUInteger (*)(id, SEL))objc_msgSend)(cells, sel_registerName("count"));
    for (NSUInteger i = 0; i < n; i++) {
        id cell = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(cells, sel_registerName("objectAtIndex:"), i);
        JBSetSwitchOnInView(cell, YES);
    }
}

/* ---------------- 点击 ---------------- */

static void JBTapAtPoint(id cell, CGPoint p) {
    const char *kind = JBKind(cell);
    if (!kind) return;
    CGSize size = JBContentSize(cell);

    if (JBEq(kind, "hub")) {
        /* 命中框优先取 box 里实际卡片子视图的 frame（视觉即命中），避免 box 尺寸
         * 与构建时不一致导致点不中；取不到再用 JBHubCardFrame 几何兜底。 */
        id hbox = objc_getAssociatedObject(cell, &JBBoxKey);
        id hsubs = hbox ? JBSend0(hbox, "subviews") : nil;
        NSUInteger hn = hsubs ? ((NSUInteger (*)(id, SEL))objc_msgSend)(hsubs, sel_registerName("count")) : 0;
        for (int i = 0; i < 5; i++) {
            CGRect f = JBHubCardFrame(size, i);
            if (i < (int)hn) {
                id card = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(hsubs, sel_registerName("objectAtIndex:"), (NSUInteger)i);
                if (card) {
                    CGRect cf = ((CGRect (*)(id, SEL))objc_msgSend)(card, sel_registerName("frame"));
                    if (cf.size.width >= 20.0 && cf.size.height >= 20.0) f = cf;
                }
            }
            if (!CGRectContainsPoint(CGRectInset(f, -10, -10), p)) continue;
            if (i == 0) { JBBridgeLog("hub tap battery -> page1"); JBSSwitchPage(1); return; }
            if (i == 1) { JBBridgeLog("hub tap signal -> page2"); JBSSwitchPage(2); return; }
            if (i == 2) { JBBridgeLog("hub tap wifi -> page3"); JBSSwitchPage(3); return; }
            if (i == 3) { JBBridgeLog("hub tap cellular -> page4"); JBSSwitchPage(4); return; }
            if (i == 4) { JBBridgeLog("hub tap duo -> page5"); JBSSwitchPage(5); return; }
            JBBridgeLog("hub tap entry %d coming soon", i);
            return;
        }
        JBBridgeLog("hub tap MISS p=(%.1f,%.1f) size=%.0fx%.0f subs=%lu",
                    p.x, p.y, size.width, size.height, (unsigned long)hn);
        return;
    }
    if (JBEq(kind, "back")) {
        JBBridgeLog("back to hub");
        JBSSwitchPage(0);
        return;
    }

    if (JBEq(kind, "shape")) {
        for (int i = 0; i < JB_SHAPE_GROUPS; i++) {
            if (!CGRectContainsPoint(CGRectInset(JBTabRect(size, i), -3, -3), p)) continue;
            JBBridgeWriteInt("ShapeGroup", i);
            JBBridgeCommit();
            JBRebuild(cell);
            return;
        }
        int group = JBBridgeReadInt("ShapeGroup", 0);
        if (group < 0) group = 0;
        if (group > JB_SHAPE_GROUPS - 1) group = JB_SHAPE_GROUPS - 1;
        for (int i = 0; i < 5; i++) {
            CGRect tile = JBShapeTile(size, i);
            if (!CGRectContainsPoint(CGRectInset(tile, -5, -5), p)) continue;
            int idIndex = group * 5 + i;
            if (idIndex > JB_SHAPE_MAX) return;
            JBBridgeWriteInt("IconShape", JBShapeIDs[idIndex]);
            JBBridgeLog("grid tap shape -> %d", JBShapeIDs[idIndex]);
            JBBridgeCommit();
            JBRebuild(cell);
            return;
        }
        return;
    }

    if (JBEq(kind, "signal")) {
        /* 唯一主题选择区：写同一个 SignalShape（0..34），全局只有一个蓝勾 */
        for (int i = 0; i < JB_SIGNAL_STYLE_COUNT; i++) {
            CGRect tile = JBSignalTileFrame(size, i);
            if (!CGRectContainsPoint(CGRectInset(tile, -5, -5), p)) continue;
            JBBridgeWriteInt("SignalShape", i);
            JBBridgeLog("grid tap signal -> %d", i);
            JBBridgeWriteBool("SignalEnabled", 1);
            JBBridgeCommit();
            JBRebuildAllSignalCells();
            return;
        }
        return;
    }

    if (JBEq(kind, "cellular")) {
        /* 蜂窝主题选择区：写同一个 CellularShape（0..24），点选即启用 */
        for (int i = 0; i < JB_CELLULAR_STYLE_COUNT; i++) {
            CGRect tile = JBCellTileFrame(size, i);
            if (!CGRectContainsPoint(CGRectInset(tile, -5, -5), p)) continue;
            JBBridgeWriteInt("CellularShape", i);
            JBBridgeLog("grid tap cellular -> %d", i);
            JBBridgeWriteBool("CellularEnabled", 1);
            JBBridgeCommit();
            JBRebuildAllCellularCells();
            JBRefreshCellularSwitch();
            return;
        }
        return;
    }

    if (JBEq(kind, "wifi")) {
        /* WiFi 主题选择区：写同一个 WifiShape（0..24），点选即启用 */
        for (int i = 0; i < JB_WIFI_STYLE_COUNT; i++) {
            CGRect tile = JBWifiTileFrame(size, i);
            if (!CGRectContainsPoint(CGRectInset(tile, -5, -5), p)) continue;
            JBBridgeWriteInt("WifiShape", i);
            JBBridgeLog("grid tap wifi -> %d", i);
            JBBridgeWriteBool("WifiEnabled", 1);
            JBBridgeCommit();
            JBRebuildAllWifiCells();
            JBRefreshCellularSwitch(); /* 通用：遍历可见 UISwitch 同步为 ON */
            return;
        }
        return;
    }

    if (JBEq(kind, "color")) {
        BOOL isColor = JBEq(kind, "color");
        int count = isColor ? 9 : 20;
        for (int i = 0; i < count; i++) {
            CGRect tile = JBChipTile(isColor, size, i, count);
            if (!CGRectContainsPoint(CGRectInset(tile, -6, -6), p)) continue;
            if (isColor) {
                JBBridgeWriteInt("Theme", i);
            } else {
                JBBridgeWriteInt("IconShape", JBShapeIDs[i]);
            }
            JBBridgeLog("grid tap %s -> %d", kind, i);
            JBBridgeCommit();
            return;
        }
        return;
    }

    if (JBEq(kind, "stroke")) {
        for (int i = 0; i < 3; i++) {
            CGRect tile = JBStrokeTile(size, i);
            if (!CGRectContainsPoint(CGRectInset(tile, -6, -6), p)) continue;
            JBBridgeWriteInt("StrokeWeight", i);
            JBBridgeLog("grid tap stroke -> %d", i);
            JBBridgeCommit();
            return;
        }
        return;
    }

    if (JBEq(kind, "spin") || JBEq(kind, "spinAxis")) {
        BOOL axis = JBEq(kind, "spinAxis");
        int count = axis ? 2 : 5;
        for (int i = 0; i < count; i++) {
            if (!CGRectContainsPoint(CGRectInset(JBPillRect(size, i, count), -4, -8), p)) continue;
            if (axis) JBBridgeWriteInt("SpinAxis", i);
            else JBBridgeWriteInt("SpinWhen", i);
            JBBridgeCommit();
            JBRebuild(cell);
            return;
        }
        return;
    }

    if (JBEq(kind, "duoNumPos")) {
        for (int i = 0; i < 3; i++) {
            if (!CGRectContainsPoint(CGRectInset(JBPillRect(size, i, 3), -4, -8), p)) continue;
            JBBridgeWriteInt("DuoNumPos", i);
            JBBridgeLog("duo numpos -> %d", i);
            JBBridgeCommit();
            JBRebuild(cell);
            return;
        }
        return;
    }

    if (JBEq(kind, "duoColorMode")) {
        for (int i = 0; i < 3; i++) {
            if (!CGRectContainsPoint(CGRectInset(JBPillRect(size, i, 3), -4, -8), p)) continue;
            JBBridgeWriteInt("DuoColorMode", i);
            JBBridgeLog("duo colormode -> %d", i);
            JBBridgeCommit();
            JBRebuild(cell);
            JBRebuildDuoPreview();
            return;
        }
        return;
    }

    if (JBEq(kind, "font") || JBEq(kind, "offsetX") || JBEq(kind, "offsetY") ||
        JBEq(kind, "spinSpeed") || JBEq(kind, "batterySize") || JBEq(kind, "signalSize") ||
        JBEq(kind, "cellularSize") || JBEq(kind, "wifiSize") ||
        JBEq(kind, "batteryOffsetX") || JBEq(kind, "batteryOffsetY") ||
        JBEq(kind, "signalOffsetX") || JBEq(kind, "signalOffsetY") ||
        JBEq(kind, "cellularOffsetX") || JBEq(kind, "cellularOffsetY") ||
        JBEq(kind, "wifiOffsetX") || JBEq(kind, "wifiOffsetY") ||
        JBEq(kind, "duoSize") || JBEq(kind, "duoOffsetX") || JBEq(kind, "duoOffsetY") ||
        JBEq(kind, "duoCenterX") || JBEq(kind, "duoCenterY") || JBEq(kind, "duoFontScale")) {
        CGRect box = JBStepperBox(size);
        BOOL inHot = CGRectContainsPoint(CGRectInset(box, -8, -14), p);
        int side = 0; /* -1=减号区 0=热区外或中间数值区 1=加号区 */
        if (inHot) {
            if (p.x < box.origin.x + 38) side = -1;
            else if (p.x > CGRectGetMaxX(box) - 38) side = 1;
        }
        JBBridgeLog("stepper tap kind=%s p=(%.1f,%.1f) box=(%.1f,%.1f,%.1f,%.1f) hot=%d side=%d cur=%.2f",
                    kind, p.x, p.y, box.origin.x, box.origin.y, box.size.width, box.size.height,
                    inHot ? 1 : 0, side, JBStepperValue(kind));
        if (!inHot || side == 0) return;
        double step = JBEq(kind, "font") ? 0.2
                     : ((JBEq(kind, "batterySize") || JBEq(kind, "signalSize") ||
                         JBEq(kind, "cellularSize") || JBEq(kind, "wifiSize") ||
                         JBEq(kind, "duoSize") || JBEq(kind, "duoFontScale")) ? 0.05
                     : ((JBEq(kind, "batteryOffsetX") || JBEq(kind, "batteryOffsetY") ||
                         JBEq(kind, "signalOffsetX") || JBEq(kind, "signalOffsetY") ||
                         JBEq(kind, "cellularOffsetX") || JBEq(kind, "cellularOffsetY") ||
                         JBEq(kind, "wifiOffsetX") || JBEq(kind, "wifiOffsetY") ||
                         JBEq(kind, "duoOffsetX") || JBEq(kind, "duoOffsetY") ||
                         JBEq(kind, "duoCenterX") || JBEq(kind, "duoCenterY")) ? 0.5 : 0.1));
        if (side < 0) {
            JBStepperApply(kind, JBStepperValue(kind) - step);
        } else {
            JBStepperApply(kind, JBStepperValue(kind) + step);
        }
    }
}

/* ---------------- 重建 ---------------- */

static void JBRebuild(id cell) {
    id box = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!box) return;
    id subs = JBSend0(box, "subviews");
    NSUInteger n = subs ? ((NSUInteger (*)(id, SEL))objc_msgSend)(subs, sel_registerName("count")) : 0;
    for (NSUInteger i = 0; i < n; i++) {
        id view = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(subs, sel_registerName("objectAtIndex:"), i);
        JBSend0(view, "removeFromSuperview");
    }

    const char *kind = JBKind(cell);
    if (JBLogBudget > 0) {
        JBLogBudget--;
        CGSize s = JBBoundsSize(box);
        JBBridgeLog("grid rebuild kind=%s box=%.0fx%.0f", kind ? kind : "(nil)", s.width, s.height);
    }
    if (!kind) return;

    if (JBEq(kind, "hub")) JBBuildHub(cell);
    else if (JBEq(kind, "back")) JBBuildBack(cell);
    else if (JBEq(kind, "shape")) JBBuildShapeCard(cell);
    else if (JBEq(kind, "signal")) JBBuildSignalCard(cell);
    else if (JBEq(kind, "cellular")) JBBuildCellularCard(cell);
    else if (JBEq(kind, "wifi")) JBBuildWifiCard(cell);
    else if (JBEq(kind, "color")) JBBuildChips(cell);
    else if (JBEq(kind, "stroke")) JBBuildStroke(cell);
    else if (JBEq(kind, "spin") || JBEq(kind, "spinAxis")) JBBuildPills(cell, kind);
    else if (JBEq(kind, "duoNumPos")) JBBuildDuoNumPos(cell);
    else if (JBEq(kind, "duoColorMode")) JBBuildDuoColorMode(cell);
    else if (JBEq(kind, "duoPreview")) JBBuildDuoPreview(cell);
    else if (JBEq(kind, "font") || JBEq(kind, "offsetX") || JBEq(kind, "offsetY") ||
             JBEq(kind, "spinSpeed") || JBEq(kind, "batterySize") || JBEq(kind, "signalSize") ||
             JBEq(kind, "cellularSize") || JBEq(kind, "wifiSize") ||
             JBEq(kind, "batteryOffsetX") || JBEq(kind, "batteryOffsetY") ||
             JBEq(kind, "signalOffsetX") || JBEq(kind, "signalOffsetY") ||
             JBEq(kind, "cellularOffsetX") || JBEq(kind, "cellularOffsetY") ||
             JBEq(kind, "wifiOffsetX") || JBEq(kind, "wifiOffsetY") ||
             JBEq(kind, "duoSize") || JBEq(kind, "duoOffsetX") || JBEq(kind, "duoOffsetY") ||
             JBEq(kind, "duoCenterX") || JBEq(kind, "duoCenterY") || JBEq(kind, "duoFontScale"))
        JBBuildStepper(cell, kind);
}

/* 重建已注册的主题 signal cell（当前只有一个；选主题/切形态后刷新蓝勾与预览） */
static void JBRebuildAllSignalCells(void) {
    id table = JBSigCellTable();
    if (!table) return;
    id arr = JBSend0(table, "allObjects");
    if (!arr) return;
    NSUInteger n = ((NSUInteger (*)(id, SEL))objc_msgSend)(arr, sel_registerName("count"));
    for (NSUInteger i = 0; i < n; i++) {
        id cell = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(arr, sel_registerName("objectAtIndex:"), i);
        if (cell) JBRebuild(cell);
    }
}

/* 重建已注册的主题 cellular cell（选蜂窝主题后刷新蓝勾与缩略图） */
static void JBRebuildAllCellularCells(void) {
    id table = JBCellCellTable();
    if (!table) return;
    id arr = JBSend0(table, "allObjects");
    if (!arr) return;
    NSUInteger n = ((NSUInteger (*)(id, SEL))objc_msgSend)(arr, sel_registerName("count"));
    for (NSUInteger i = 0; i < n; i++) {
        id cell = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(arr, sel_registerName("objectAtIndex:"), i);
        if (cell) JBRebuild(cell);
    }
}

/* 重建已注册的主题 wifi cell（选 WiFi 主题后刷新蓝勾与缩略图） */
static void JBRebuildAllWifiCells(void) {
    id table = JBWifiCellTable();
    if (!table) return;
    id arr = JBSend0(table, "allObjects");
    if (!arr) return;
    NSUInteger n = ((NSUInteger (*)(id, SEL))objc_msgSend)(arr, sel_registerName("count"));
    for (NSUInteger i = 0; i < n; i++) {
        id cell = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(arr, sel_registerName("objectAtIndex:"), i);
        if (cell) JBRebuild(cell);
    }
}

/* 重建已注册的 Duo 预览卡 cell（颜色段切换后即时刷新预览，不等整表 reloadData） */
static void JBRebuildDuoPreview(void) {
    id table = JBDuoPreviewCellTable();
    if (!table) return;
    id arr = JBSend0(table, "allObjects");
    if (!arr) return;
    NSUInteger n = ((NSUInteger (*)(id, SEL))objc_msgSend)(arr, sel_registerName("count"));
    for (NSUInteger i = 0; i < n; i++) {
        id cell = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(arr, sel_registerName("objectAtIndex:"), i);
        if (cell) JBRebuild(cell);
    }
}

/* ---------------- 手势 relay（运行时建类，零类数据） ---------------- */

static id JBRelay = nil;
static char JBTapKey;
static char JBCellKey;

static void JBRelayTap(id self, SEL _cmd, id gesture) {
    (void)self; (void)_cmd;
    if (!gesture) return;
    long state = ((long (*)(id, SEL))objc_msgSend)(gesture, sel_registerName("state"));
    if (state != 3 /* Ended */) return;
    id view = JBSend0(gesture, "view");
    if (!view) return;
    id target = objc_getAssociatedObject(view, &JBCellKey);
    if (!target) target = view;
    CGPoint p = ((CGPoint (*)(id, SEL, id))objc_msgSend)(gesture, sel_registerName("locationInView:"), view);
    {
        const char *tk = JBKind(target);
        JBBridgeLog("tap relay kind=%s cls=%s p=(%.1f,%.1f)",
                    tk ? tk : "(nil)", class_getName(object_getClass(target)), p.x, p.y);
    }
    JBTapAtPoint(target, p);
    JBRebuild(target);
}

static id JBRelayObject(void) {
    if (JBRelay) return JBRelay;
    Class base = JBC("NSObject");
    if (!base) return nil;
    Class cls = objc_getClass("JBGridTapRelay");
    if (!cls) {
        cls = objc_allocateClassPair(base, "JBGridTapRelay", 0);
        if (!cls) return nil;
        class_addMethod(cls, sel_registerName("jbCellTap:"), (IMP)JBRelayTap, "v@:@");
        objc_registerClassPair(cls);
    }
    JBRelay = JBSend0((id)cls, "alloc");
    if (JBRelay) JBSend0(JBRelay, "init");
    return JBRelay;
}

static void JBDeferredRebuild(void *context) {
    id cell = (__bridge id)context;
    if (cell) JBRebuild(cell);
    if (context) CFRelease((CFTypeRef)context);
}

void JBAttachGrid(id cell) {
    if (!cell) return;
    const char *kind = JBKind(cell);
    if (!kind) return;

    /* hub/back 是纯手势自定义行，关掉系统选中灰底，避免点卡片时整行闪灰 */
    if (JBEq(kind, "hub") || JBEq(kind, "back"))
        JBSendI(cell, "setSelectionStyle:", 0 /* UITableViewCellSelectionStyleNone */);

    if (JBEq(kind, "signal")) JBSigCellRegister(cell);
    if (JBEq(kind, "cellular")) JBCellCellRegister(cell);
    if (JBEq(kind, "wifi")) JBWifiCellRegister(cell);
    if (JBEq(kind, "duoPreview")) JBDuoPreviewCellRegister(cell);

    /* 容器挂在 cell 本体上，不用 contentView（PSTableCell 的 contentView 尺寸/裁剪不可控） */
    id box = objc_getAssociatedObject(cell, &JBBoxKey);
    if (!box) {
        box = JBViewNew("UIView", CGRectMake(0, 0, 320, 178));
        if (!box) return;
        JBSendV1(box, "setBackgroundColor:", JBColorWhite(1.0, 0.0));
        objc_setAssociatedObject(cell, &JBBoxKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(box, &JBCellKey, cell, OBJC_ASSOCIATION_ASSIGN);
    }
    CGSize cellSize = JBBoundsSize(cell);
    CGSize boxSize = cellSize;
    if (boxSize.width < 40.0) boxSize.width = 320.0;
    if (boxSize.height < 10.0) boxSize.height = 178.0;
    JBSetFrame(box, CGRectMake(0, 0, boxSize.width, boxSize.height));

    JBSendV1(cell, "addSubview:", box);
    JBSendV1(cell, "bringSubviewToFront:", box);
    JBRebuild(cell);
    dispatch_async_f(dispatch_get_main_queue(), (void *)CFRetain((CFTypeRef)cell), JBDeferredRebuild);

    if (objc_getAssociatedObject(cell, &JBTapKey) == nil) {
        id relay = JBRelayObject();
        Class gclass = JBC("UITapGestureRecognizer");
        if (relay && gclass) {
            id gesture = JBSend0((id)gclass, "alloc");
            gesture = ((id (*)(id, SEL, id, SEL))objc_msgSend)(
                gesture, sel_registerName("initWithTarget:action:"), relay,
                sel_registerName("jbCellTap:"));
            if (gesture) {
                JBSendV1(box, "addGestureRecognizer:", gesture);
                objc_setAssociatedObject(cell, &JBTapKey, gesture, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        }
    }

    if (JBLogBudget > 0) {
        JBLogBudget--;
        JBBridgeLog("grid attach kind=%s cls=%s cell=%.0fx%.0f", kind,
                    class_getName(object_getClass(cell)), cellSize.width, cellSize.height);
    }
}

static void JBAttachOrProbe(id cell) {
    if (!cell) return;
    const char *kind = JBKind(cell);
    if (kind) {
        JBAttachGrid(cell);
    }
}

/* 页面布局完成后再扫一遍可见 cell —— cellForRow 阶段 bounds 还是 0，
   靠这里补；滚动时新出现的行由 willDisplayCell 兜 */
void JBSweepCells(id controller) {
    if (!controller) return;
    JBSSetControllerRaw((void *)controller);
    id table = JBResponds(controller, "table") ? JBSend0(controller, "table") : nil;
    if (!table) {
        id view = JBSend0(controller, "view");
        if (view && JBResponds(view, "visibleCells")) table = view;
    }
    if (!table || !JBResponds(table, "visibleCells")) return;
    id cells = JBSend0(table, "visibleCells");
    if (!cells) return;
    NSUInteger n = ((NSUInteger (*)(id, SEL))objc_msgSend)(cells, sel_registerName("count"));
    for (NSUInteger i = 0; i < n; i++) {
        id cell = ((id (*)(id, SEL, NSUInteger))objc_msgSend)(cells, sel_registerName("objectAtIndex:"), i);
        JBAttachOrProbe(cell);
    }
}

/* ---------------- cellForRow 钩子 ---------------- */

static IMP JBOrigCellForRow = NULL;

static id JBSCellForRow(id self, SEL _cmd, id table, id indexPath) {
    if (!JBOrigCellForRow) return nil;
    /* 渲染钩子一定在我们的页面触发，这里回传真实 controller，不依赖 viewWillAppear */
    JBSSetControllerRaw((void *)self);
    /* 系统若在 viewWillAppear 后重载主 plist，这里异步把 specifiers 纠正回当前页 */
    JBSEnsureFiltered((void *)self);
    id cell = ((id (*)(id, SEL, id, id))JBOrigCellForRow)(self, _cmd, table, indexPath);
    if (cell) JBAttachOrProbe(cell);
    return cell;
}

static void JBSWillDisplayCell(id self, SEL _cmd, id table, id cell, id indexPath) {
    (void)table; (void)indexPath; (void)self; (void)_cmd;
    JBSSetControllerRaw((void *)self);
    JBAttachOrProbe(cell);
}

void JBSGridHookInstall(void) {
    static int done = 0;
    if (done) return;
    Class cls = JBC("PSListController");
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel_registerName("tableView:cellForRowAtIndexPath:"));
    if (!m) return;
    IMP prev = method_setImplementation(m, (IMP)JBSCellForRow);
    if (prev && prev != (IMP)JBSCellForRow) JBOrigCellForRow = prev;
    done = (JBOrigCellForRow != NULL);
    if (!class_getInstanceMethod(cls, sel_registerName("tableView:willDisplayCell:forRowAtIndexPath:"))) {
        class_addMethod(cls, sel_registerName("tableView:willDisplayCell:forRowAtIndexPath:"),
                        (IMP)JBSWillDisplayCell, "v@:@@@");
    }
    JBBridgeLog("grid hook done=%d", done);
}



/* JBSupport.m 的构造器会调它。重写时漏了这个符号，而 prefs 目标用
 * -undefined dynamic_lookup，链接期不报错，运行时 dyld 找不到符号 → 整个
 * dylib 静默加载失败（页面只剩纯 plist，一格都画不出来，也不崩）。 */
int JBCellsInstall(void) { return 1; }

/*
 * JBWifiDraw.h — 季伯状态栏 · WiFi 图标矢量绘制（25 款主题，5 套 × 5 款）
 *
 * 设计盒 72 x 54（比例 4:3，贴近真机 WiFi 占位约 18 x 13pt），y 向下。
 * 主体：底部圆点 + 3 道同心弧（半径 11.5 / 20 / 28.5），随真实 WiFi 强度
 *       numberOfActiveBars（0..3）从内向外点亮，未激活弧画同色暗槽。
 *
 * 纯 C + CoreGraphics，SB dylib 与 Prefs dylib 共同编译（与 JBCellularDraw 同构）。
 * 视觉权威来源：tools/render_wifi_preview.py（v2 设计稿，已与用户对齐风格）。
 * 所有圆角半径统一 clamp 到 min(r, w/2, h/2)，尺寸/有限性校验，防真机 CG 断言。
 */
#ifndef JBWifiDraw_h
#define JBWifiDraw_h

#include <CoreGraphics/CoreGraphics.h>

#define JB_WIFI_STYLE_COUNT 25

/* 主题中文名 / 描述（Prefs 网格与诊断用；SB 侧可不调用）。越界返回安全默认。 */
const char *JBWifiStyleName(int style);
const char *JBWifiStyleDesc(int style);

/* 在已给定的 rect 内等比 fit 绘制（调用方负责 CTM；内部自行 save/restore）。
 * activeBars：激活弧数 0..3（内部 clamp）；dark：预留（当前主题自带衬底，不依赖底色）。 */
void JBWifiDraw(CGContextRef ctx, CGRect rect, int style, int activeBars, int dark);

/* 渲染成位图（SB layer.contents / 设置页 UIImageView 共用）。
 * wPt/hPt 为 pt 尺寸，scale 通常取 [UIScreen scale]（SB 侧 JBPixelScale）。 */
CGImageRef JBWifiCreateImage(int style, int activeBars,
                              double wPt, double hPt, double scale);

#endif /* JBWifiDraw_h */

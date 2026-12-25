#ifndef JB_CELLULAR_DRAW_H
#define JB_CELLULAR_DRAW_H

#include <CoreGraphics/CoreGraphics.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 蜂窝网络制式徽章主题数量（5 套 x 5 款 = 25）。后期加款：在 JBCellularDraw.c
 * 的名字/描述表、cellDrawStyle switch 里追加即可，设置页网格与 SpringBoard hook
 * 都按这个数量自动扩展。 */
#define JB_CELLULAR_STYLE_COUNT 25

/* 主题显示名（UTF-8 静态 C 字符串，设置页卡片用）；越界返回空串。 */
const char *JBCellularStyleName(int style);

/* 主题一句话描述（UTF-8）；越界返回空串。 */
const char *JBCellularStyleDesc(int style);

/* 在 rect 内按 120x64 设计盒等比居中绘制蜂窝网络制式徽章。
 * networkText 为当前制式 UTF-8 字符串（"5G"/"4G"/"LTE"/"5GA"），NULL 或空串按 "5G"。
 * dark=1 预留：当前 25 款均自带不透明底板 + 高对比文字，深浅状态栏底都可见。 */
void JBCellularDraw(CGContextRef ctx, CGRect rect, int style,
                    const char *networkText, int dark);

/* 直接渲染成一张 RGBA 位图（wPt*hPt 点，scale 倍像素），供 SpringBoard
 * layer.contents 与设置页 UIImageView 共用。返回的 CGImage 由调用方 CGImageRelease。 */
CGImageRef JBCellularCreateImage(int style, const char *networkText,
                                 double wPt, double hPt, double scale);

#ifdef __cplusplus
}
#endif

#endif /* JB_CELLULAR_DRAW_H */

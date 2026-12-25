/* #include guard for local additive helpers — renders synthetic scrolling pages */
#ifndef JLS_TEST_SCENE_H
#define JLS_TEST_SCENE_H
#include <stdint.h>
#include "JLSFrame.h"

/* 造一张"长网页"：宽 w，高 h。带渐变背景 + 随机条纹 + 每 40 行一条深色分隔线 + 行标记色块，
 * 保证有足够纹理让位移估计可判；同时每行都不完全相同，避免平坦匹配。 */
uint8_t *SceneMakePage(int w, int h);

/* 从长页面里"截一屏"：返回一帧 RGBA，模拟手机屏幕在页面中滚动 off 像素。 */
void SceneGrab(const uint8_t *page, int pageW, int pageH, int screenW, int screenH,
               int offset, JLSRGBA *out);

/* 造一帧纯色（用于"纯色页不可判"的负向测试） */
void SceneSolid(int w, int h, uint8_t r, uint8_t g, uint8_t b, JLSRGBA *out);

void SceneFreeFrame(JLSRGBA *f);

/* 周期性列表页（UITableView 风格，最容易骗一维估计算法） */
uint8_t *SceneMakeListPage(int w, int h, int itemH);

/* 确定性噪声 / 纵向模糊，模拟录屏编码失真 */
void SceneAddNoise(JLSRGBA *f, int amp, uint32_t seed);
void SceneBlurY(JLSRGBA *f);

#endif
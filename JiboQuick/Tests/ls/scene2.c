/* scene2.c — 更贴近真机的合成场景：周期性列表页、带噪声/模糊的帧 */
#include <stdlib.h>
#include <string.h>
#include "scene.h"

/* 周期性列表页：每 ITEM_H 行一条完全相同的分隔线 + 重复的行底色，
 * 这是最容易骗过一维位移估计的纹理。真实 App 的 UITableView 就是这样。 */
uint8_t *SceneMakeListPage(int w, int h, int itemH) {
    uint8_t *p = (uint8_t *)malloc((size_t)w * h * 4);
    if (!p) return NULL;
    for (int y = 0; y < h; y++) {
        int inItem = y % itemH;
        for (int x = 0; x < w; x++) {
            uint8_t *q = p + ((size_t)y * w + x) * 4;
            int v;
            if (inItem == 0)         v = 30;              /* 分隔线（每项相同） */
            else if (inItem < 4)     v = 240;             /* 高光 */
            else                     v = 190 + (inItem % 5);
            /* 文字块：每项内相同位置的深色斑块，跨项完全相同 → 强周期 */
            if (x > 20 && x < 210 && inItem > 10 && inItem < 22) v = 45;
            if (x > 230 && x < 340 && inItem > 26 && inItem < 34) v = 60;
            /* 右侧小缩略图区：每项都有，但有细微差别，避免整屏完全无解 */
            if (x > w - 90 && x < w - 20 && inItem > 6 && inItem < itemH - 6) {
                v = 120 + ((inItem * 7 + (int)((y / itemH) % 13)) % 40);
            }
            q[0] = (uint8_t)v;
            q[1] = (uint8_t)((v + 3) & 0xFF);
            q[2] = (uint8_t)((v + 9) & 0xFF);
            q[3] = 255;
        }
    }
    return p;
}

/* 给帧加确定性噪声（模拟录屏的 H.264 量化噪声） */
void SceneAddNoise(JLSRGBA *f, int amp, uint32_t seed) {
    if (!f || !f->px) return;
    for (int y = 0; y < f->h; y++) {
        uint8_t *row = f->px + (size_t)y * f->stride;
        for (int x = 0; x < f->w; x++) {
            seed = seed * 1103515245u + 12345u;
            int n = (int)((seed >> 17) % (2 * amp + 1)) - amp;
            for (int c = 0; c < 3; c++) {
                int v = row[(size_t)x * 4 + c] + n;
                row[(size_t)x * 4 + c] = (uint8_t)(v < 0 ? 0 : (v > 255 ? 255 : v));
            }
        }
    }
}

/* 纵向 3 抽头模糊，模拟视频编码的纵向泄漏 */
void SceneBlurY(JLSRGBA *f) {
    if (!f || !f->px) return;
    uint8_t *tmp = (uint8_t *)malloc((size_t)f->stride);
    if (!tmp) return;
    for (int y = 1; y < f->h - 1; y++) {
        uint8_t *cur = f->px + (size_t)y * f->stride;
        uint8_t *up  = f->px + (size_t)(y - 1) * f->stride;
        uint8_t *dn  = f->px + (size_t)(y + 1) * f->stride;
        memcpy(tmp, cur, (size_t)f->stride);
        for (int x = 0; x < f->w; x++) {
            for (int c = 0; c < 3; c++) {
                int s = (int)up[(size_t)x * 4 + c] + 2 * (int)tmp[(size_t)x * 4 + c] + (int)dn[(size_t)x * 4 + c];
                cur[(size_t)x * 4 + c] = (uint8_t)(s / 4);
            }
        }
    }
    free(tmp);
}
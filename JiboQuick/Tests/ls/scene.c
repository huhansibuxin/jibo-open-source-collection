/* scene.c — 合成可滚动页面，供离线验证拼接算法 */
#include <stdlib.h>
#include <string.h>
#include "scene.h"

uint8_t *SceneMakePage(int w, int h) {
    uint8_t *p = (uint8_t *)malloc((size_t)w * h * 4);
    if (!p) return NULL;
    uint32_t seed = 0x12345678u;
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            uint8_t *q = p + ((size_t)y * w + x) * 4;
            /* 背景：横向渐变 + 纵向慢变 */
            int base = 40 + (x * 90) / (w > 1 ? w - 1 : 1);
            base += (y * 30) / (h > 1 ? h - 1 : 1);
            /* 纹理：确定性伪随机噪声，保证相邻行不同 */
            seed = seed * 1103515245u + 12345u;
            int noise = (int)((seed >> 16) & 0x3F);
            /* 每 40 行一条深色分隔线 */
            int dark = (y % 40 == 0) ? 90 : 0;
            /* 行标识色块：每行右侧 24px 用行号调制，便于肉眼核对拼接是否错位 */
            int marker = 0;
            if (x > w - 28 && x < w - 4) {
                marker = 200 - (y % 160) * 1;
            }
            int v = base + noise - dark;
            if (marker) v = marker;
            if (v < 0) v = 0;
            if (v > 255) v = 255;
            q[0] = (uint8_t)v;
            q[1] = (uint8_t)((v + y) & 0xFF);
            q[2] = (uint8_t)((v + x / 3) & 0xFF);
            q[3] = 255;
        }
    }
    return p;
}

void SceneGrab(const uint8_t *page, int pageW, int pageH, int screenW, int screenH,
               int offset, JLSRGBA *out) {
    if (!page || !out) return;
    uint8_t *buf = (uint8_t *)malloc((size_t)screenW * screenH * 4);
    int stride = screenW * 4;
    for (int y = 0; y < screenH; y++) {
        int sy = offset + y;
        uint8_t *dst = buf + (size_t)y * stride;
        if (sy >= 0 && sy < pageH) {
            memcpy(dst, page + (size_t)sy * pageW * 4, (size_t)screenW * 4);
        } else {
            memset(dst, 0, (size_t)screenW * 4);
            dst[3] = 255;
        }
    }
    out->px = buf;
    out->w = screenW;
    out->h = screenH;
    out->stride = stride;
    out->t = 0;
}

void SceneSolid(int w, int h, uint8_t r, uint8_t g, uint8_t b, JLSRGBA *out) {
    uint8_t *buf = (uint8_t *)malloc((size_t)w * h * 4);
    for (int i = 0; i < w * h; i++) {
        buf[i * 4 + 0] = r; buf[i * 4 + 1] = g; buf[i * 4 + 2] = b; buf[i * 4 + 3] = 255;
    }
    out->px = buf; out->w = w; out->h = h; out->stride = w * 4; out->t = 0;
}

void SceneFreeFrame(JLSRGBA *f) {
    if (!f) return;
    free(f->px);
    f->px = NULL;
}
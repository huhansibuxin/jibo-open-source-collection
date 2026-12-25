/* JLSPng.h — 零依赖 PNG 输出（zlib deflate，无过滤），用于把画布存盘/测试比对 */
#ifndef JLS_PNG_H
#define JLS_PNG_H
#include <stdint.h>
#include <stddef.h>

/* 写 RGBA8888 到 PNG 文件。成功返回 0。 */
int JLSPngWriteRGBA(const char *path, const uint8_t *rgba, int w, int h, int stride);

/* 写进内存（malloc，调用者 free）。成功返回 0，out 与 outLen 有效。 */
int JLSPngEncodeRGBA(const uint8_t *rgba, int w, int h, int stride, uint8_t **out, size_t *outLen);

#endif
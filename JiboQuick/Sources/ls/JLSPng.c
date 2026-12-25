/* JLSPng.c — 零依赖 PNG 写出（zlib） */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include "JLSPng.h"

static void be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);  p[3] = (uint8_t)v;
}

static int chunk(FILE *f, const char *type, const uint8_t *data, uint32_t len) {
    uint8_t hdr[8];
    be32(hdr, len);
    memcpy(hdr + 4, type, 4);
    if (fwrite(hdr, 1, 8, f) != 8) return -1;
    if (len && fwrite(data, 1, len, f) != len) return -1;

    /* CRC over type + data */
    uLong c = crc32(0L, Z_NULL, 0);
    c = crc32(c, (const Bytef *)type, 4);
    if (len) c = crc32(c, data, len);
    uint8_t cb[4];
    be32(cb, (uint32_t)c);
    if (fwrite(cb, 1, 4, f) != 4) return -1;
    return 0;
}

/* 过滤策略：全用 filter 1（Sub）能显著压缩 UI 截图这类横向渐变的图；
 * 但 filter Sub 需要按字节递推，写起来稍复杂。这里用 filter 0(无) + zlib，最稳。 */
int JLSPngWriteRGBA(const char *path, const uint8_t *rgba, int w, int h, int stride) {
    if (!path || !rgba || w <= 0 || h <= 0) return -1;

    size_t rawLen = (size_t)h * (1 + (size_t)w * 4);
    uint8_t *raw = (uint8_t *)malloc(rawLen);
    if (!raw) return -1;
    for (int y = 0; y < h; y++) {
        uint8_t *dst = raw + (size_t)y * (1 + (size_t)w * 4);
        dst[0] = 0;
        memcpy(dst + 1, rgba + (size_t)y * stride, (size_t)w * 4);
    }
    uLongf zLen = compressBound((uLong)rawLen);
    uint8_t *zbuf = (uint8_t *)malloc(zLen);
    if (!zbuf) { free(raw); return -1; }
    if (compress2(zbuf, &zLen, raw, (uLong)rawLen, 6) != Z_OK) {
        free(raw); free(zbuf); return -1;
    }
    free(raw);

    FILE *f = fopen(path, "wb");
    if (!f) { free(zbuf); return -1; }

    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    if (fwrite(sig, 1, 8, f) != 8) { fclose(f); free(zbuf); return -1; }

    uint8_t ihdr[13];
    be32(ihdr, (uint32_t)w);
    be32(ihdr + 4, (uint32_t)h);
    ihdr[8] = 8;    /* bit depth */
    ihdr[9] = 6;    /* color type RGBA */
    ihdr[10] = 0;   /* compression */
    ihdr[11] = 0;   /* filter */
    ihdr[12] = 0;   /* interlace */
    int rc = 0;
    rc |= chunk(f, "IHDR", ihdr, 13);
    rc |= chunk(f, "IDAT", zbuf, (uint32_t)zLen);
    rc |= chunk(f, "IEND", NULL, 0);
    fclose(f);
    free(zbuf);
    return rc == 0 ? 0 : -1;
}

int JLSPngEncodeRGBA(const uint8_t *rgba, int w, int h, int stride, uint8_t **out, size_t *outLen) {
    if (!rgba || !out || !outLen || w <= 0 || h <= 0) return -1;
    size_t rawLen = (size_t)h * (1 + (size_t)w * 4);
    uint8_t *raw = (uint8_t *)malloc(rawLen);
    if (!raw) return -1;
    for (int y = 0; y < h; y++) {
        uint8_t *dst = raw + (size_t)y * (1 + (size_t)w * 4);
        dst[0] = 0;
        memcpy(dst + 1, rgba + (size_t)y * stride, (size_t)w * 4);
    }
    uLongf zLen = compressBound((uLong)rawLen);
    uint8_t *zbuf = (uint8_t *)malloc(zLen);
    if (!zbuf) { free(raw); return -1; }
    if (compress2(zbuf, &zLen, raw, (uLong)rawLen, 6) != Z_OK) {
        free(raw); free(zbuf); return -1;
    }
    free(raw);

    size_t total = 8 + (12 + 13) + (12 + zLen) + 12;
    uint8_t *buf = (uint8_t *)malloc(total);
    if (!buf) { free(zbuf); return -1; }
    size_t o = 0;
    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    memcpy(buf, sig, 8); o = 8;

    #define PUT_CHUNK(t, d, n) do { \
        be32(buf + o, (uint32_t)(n)); memcpy(buf + o + 4, (t), 4); o += 8; \
        if ((n)) { memcpy(buf + o, (d), (n)); o += (n); } \
        uLong cc = crc32(0L, Z_NULL, 0); cc = crc32(cc, (const Bytef *)(t), 4); \
        if ((n)) cc = crc32(cc, (const Bytef *)(d), (n)); \
        be32(buf + o, (uint32_t)cc); o += 4; } while (0)

    uint8_t ihdr[13];
    be32(ihdr, (uint32_t)w);
    be32(ihdr + 4, (uint32_t)h);
    ihdr[8] = 8; ihdr[9] = 6; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
    PUT_CHUNK("IHDR", ihdr, 13);
    PUT_CHUNK("IDAT", zbuf, (uint32_t)zLen);
    PUT_CHUNK("IEND", NULL, 0);
    #undef PUT_CHUNK
    free(zbuf);
    *out = buf;
    *outLen = o;
    return 0;
}
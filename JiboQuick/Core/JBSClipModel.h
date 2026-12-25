#ifndef JBS_CLIP_MODEL_H
#define JBS_CLIP_MODEL_H

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* 剪贴板历史的无状态策略层。
 *
 * 为什么必须独立：UIPasteboard 给东西全是"整段字符串"，
 * 而历史列表要的是"一行预览"。中文按字节切就是乱码、
 * emoji 会被切成半个代理对、URL 里的换行会把表格撑爆。
 * 这些全部在 C 里做穷举断言，ObjC 侧只负责取数据和绘制。 */

#define JBS_CLIP_MAX_ENTRIES      200
#define JBS_CLIP_MAX_TOTAL_BYTES  (2 * 1024 * 1024)
#define JBS_CLIP_MAX_ENTRY_BYTES  (256 * 1024)
#define JBS_CLIP_MIN_USEFUL_BYTES 1
#define JBS_CLIP_PREVIEW_BYTES    180      /* 概览行最多这么长的原始字节 */

/* UTF-8 解码一个码位，返回消耗的字节数；非法序列返回 1（调用方跳过 1 字节）。
 * *cp 写入码位值；*cpLen 写入该码位在 UTF-8 里"应该"占几位（1..4），
 * 用于判断截断点是不是落在半个字符上。 */
static inline size_t JBSClipUTF8Decode(const unsigned char *s, size_t n,
                                       uint32_t *cp, int *cpLen) {
    if (!s || n == 0) { if (cp) *cp = 0; if (cpLen) *cpLen = 1; return 0; }
    unsigned char b0 = s[0];
    if (b0 < 0x80) { if (cp) *cp = b0; if (cpLen) *cpLen = 1; return 1; }

    int need;
    uint32_t v;
    uint32_t min;
    if ((b0 & 0xE0) == 0xC0)      { need = 2; v = b0 & 0x1F; min = 0x80; }
    else if ((b0 & 0xF0) == 0xE0) { need = 3; v = b0 & 0x0F; min = 0x800; }
    else if ((b0 & 0xF8) == 0xF0) { need = 4; v = b0 & 0x07; min = 0x10000; }
    else { if (cp) *cp = 0xFFFD; if (cpLen) *cpLen = 1; return 1; }

    if (n < (size_t)need) {   /* 尾部被截断：不算半个字符，按非法处理 */
        if (cp) *cp = 0xFFFD; if (cpLen) *cpLen = 1; return 1;
    }
    for (int i = 1; i < need; i++) {
        if ((s[i] & 0xC0) != 0x80) { if (cp) *cp = 0xFFFD; if (cpLen) *cpLen = 1; return 1; }
        v = (v << 6) | (s[i] & 0x3F);
    }
    if (v < min || v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF)) {
        if (cp) *cp = 0xFFFD; if (cpLen) *cpLen = 1; return 1;
    }
    if (cp) *cp = v;
    if (cpLen) *cpLen = need;
    return (size_t)need;
}

/* 往前找最后一个完整码位的边界（<= limit 的最大合法切点）。
 * 用于"绝不能切在字符中间"。 */
static inline size_t JBSClipSafeBoundary(const unsigned char *s, size_t n, size_t limit) {
    if (!s || n == 0) return 0;
    if (limit > n) limit = n;
    size_t i = 0, last = 0;
    while (i < limit) {
        uint32_t cp; int clen;
        size_t used = JBSClipUTF8Decode(s + i, n - i, &cp, &clen);
        if (used == 0) break;
        if (i + used > limit) break;   /* 会切到一半就停在 last */
        i += used;
        last = i;
    }
    return last;
}

/* 制表符/换行/全角空格全部压成单个半角空格，首尾空白清掉。
 * 历史列表是单行显示，任何换行都会让行高跳动。 */
static inline size_t JBSClipFlatten(const unsigned char *src, size_t n,
                                    unsigned char *dst, size_t cap) {
    if (!dst || cap == 0) return 0;
    dst[0] = 0;
    if (!src || n == 0) return 0;
    size_t out = 0;
    int pendingSpace = 0;
    for (size_t i = 0; i < n; ) {
        uint32_t cp; int clen;
        size_t used = JBSClipUTF8Decode(src + i, n - i, &cp, &clen);
        if (used == 0) break;
        int isSpace = (cp == '\t' || cp == '\n' || cp == '\r' || cp == ' '
                       || cp == 0x3000 || cp == 0x00A0 || cp == 0x2028 || cp == 0x2029);
        if (isSpace) { pendingSpace = (out > 0); }
        else {
            if (pendingSpace) {
                if (out + 1 >= cap) break;
                dst[out++] = ' ';
                pendingSpace = 0;
            }
            if (out + used >= cap) break;
            memcpy(dst + out, src + i, used);
            out += used;
        }
        i += used;
    }
    dst[out] = 0;
    return out;
}

/* 生成一行预览：先压平，再按字节上限截断到完整码位，末尾追加省略号。
 * 返回写入 dst 的字节数（不含 NUL）。dst 至少要 cap>=8。 */
static inline size_t JBSClipPreview(const unsigned char *src, size_t n,
                                    unsigned char *dst, size_t cap,
                                    size_t maxBytes) {
    if (!dst || cap < 8) return 0;
    dst[0] = 0;
    if (maxBytes == 0) maxBytes = JBS_CLIP_PREVIEW_BYTES;
    if (maxBytes > cap - 5) maxBytes = cap - 5;   /* 给 "…" + NUL 留空间 */
    unsigned char tmp[1024];
    size_t tmpCap = sizeof(tmp);
    size_t flat;
    if (n < 900) {
        flat = JBSClipFlatten(src, n, tmp, tmpCap);
    } else {
        /* 超长内容只压平前 900 字节，后面反正显示不出来 */
        flat = JBSClipFlatten(src, 900, tmp, tmpCap);
    }
    if (flat <= maxBytes) {
        memcpy(dst, tmp, flat);
        dst[flat] = 0;
        return flat;
    }
    size_t cut = JBSClipSafeBoundary(tmp, flat, maxBytes);
    memcpy(dst, tmp, cut);
    memcpy(dst + cut, "\xE2\x80\xA6", 3);        /* U+2026 … */
    dst[cut + 3] = 0;
    return cut + 3;
}

/* 要不要存进历史。返回 0 = 跳过，1 = 存。
 * 跳过理由由 reason 输出（便于设置页显示"为什么这条没进去"）。 */
typedef enum {
    JBSClipKeep = 0,
    JBSClipSkipEmpty,
    JBSClipSkipTooBig,
    JBSClipSkipConcealed,
    JBSClipSkipDup,
} JBSClipDecision;

/* hasText：这条有没有普通文本。concealed：UIPasteboard 声明的敏感类型
 * （org.nspasteboard.ConcealedType、密码管理器的 transient 类型等）。
 * byteLen：文本 UTF-8 字节数。dupOfTop：与历史第一条内容完全相同。 */
static inline JBSClipDecision JBSClipDecide(int hasText, int concealed,
                                            size_t byteLen, int dupOfTop) {
    if (concealed) return JBSClipSkipConcealed;
    if (!hasText) return JBSClipSkipEmpty;
    if (byteLen < JBS_CLIP_MIN_USEFUL_BYTES) return JBSClipSkipEmpty;
    if (byteLen > JBS_CLIP_MAX_ENTRY_BYTES) return JBSClipSkipTooBig;
    if (dupOfTop) return JBSClipSkipDup;
    return JBSClipKeep;
}

static inline const char *JBSClipDecisionName(JBSClipDecision d) {
    switch (d) {
        case JBSClipKeep: return "keep";
        case JBSClipSkipEmpty: return "skip-empty";
        case JBSClipSkipTooBig: return "skip-too-big";
        case JBSClipSkipConcealed: return "skip-concealed";
        case JBSClipSkipDup: return "skip-dup";
    }
    return "skip-unknown";
}

/* 淘汰多少条：给定现有条数/总字节数，加上一条新条目（newBytes）之后，
 * 为了满足上限需要删几条最老的。返回 0 表示不用删。 */
static inline int JBSClipEvictCount(int existing, size_t totalBytes, size_t newBytes,
                                    int maxEntries, size_t maxBytes) {
    if (maxEntries <= 0) maxEntries = JBS_CLIP_MAX_ENTRIES;
    if (maxBytes == 0) maxBytes = JBS_CLIP_MAX_TOTAL_BYTES;
    int need = 0;
    int after = existing + 1;
    if (after > maxEntries) need = after - maxEntries;
    size_t bytes = totalBytes + newBytes;
    /* 字节超限时继续按"平均一条多大"估算还要删几条 */
    if (bytes > maxBytes && existing > 0) {
        size_t perEntry = totalBytes / (size_t)existing;
        if (perEntry < 64) perEntry = 64;
        int extra = (int)((bytes - maxBytes) / perEntry);
        if ((size_t)extra * perEntry < (bytes - maxBytes)) extra += 1;
        if (need + extra > existing) extra = existing - need;
        if (extra > 0) need += extra;
    }
    if (need > existing) need = existing;
    return need;
}

/* 展开一个日期到"刚刚 / 3 分钟前 / 昨天 14:22 / 12-19 14:22"这种短标签。
 * now/last 都是 Unix 秒。dst 需 >= 24 字节。返回写入长度。 */
static inline size_t JBSClipTimeLabel(int64_t now, int64_t last,
                                      char *dst, size_t cap) {
    if (!dst || cap == 0) return 0;
    dst[0] = 0;                    /* 先清零：cap 不够时调用方至少拿到空串 */
    if (cap < 8) return 0;
    int64_t d = now - last;
    if (d < 0) d = 0;
    if (d < 60) {
        snprintf(dst, cap, "刚刚");
        return strlen(dst);
    }
    if (d < 3600) {
        snprintf(dst, cap, "%lld 分钟前", (long long)(d / 60));
        return strlen(dst);
    }
    if (d < 86400) {
        snprintf(dst, cap, "%lld 小时前", (long long)(d / 3600));
        return strlen(dst);
    }
    /* 超过一天：显示 "N 天前"，不解析时区 —— UI 侧用 NSString 补日期更准，
     * 这里只保证不会返回空串或越界。 */
    snprintf(dst, cap, "%lld 天前", (long long)(d / 86400));
    return strlen(dst);
}

/* 剪贴板条目类型的判定。
 * UIPasteboard 的 type 是 UTI 字符串数组。我们只在"有纯文本"或
 * "有 URL"时存一条，图片不存（体积不可控，且截图面板另有处理）。 */
static inline int JBSClipHasRichText(int hasString, int hasURL) {
    return (hasString || hasURL) ? 1 : 0;
}

/* 内容看起来像密码/验证码：不自动存，改成"手动确认"。
 * 规则刻意保守——只拦典型形态，不做启发式猜测，避免正常文本被误判。 */
static inline int JBSClipLooksLikeSecret(const unsigned char *s, size_t n) {
    if (!s || n == 0 || n > 64) return 0;
    size_t letters = 0, digits = 0, symbols = 0, spaces = 0;
    int sawUpper = 0, sawLower = 0;
    for (size_t i = 0; i < n; ) {
        uint32_t cp; int clen;
        size_t used = JBSClipUTF8Decode(s + i, n - i, &cp, &clen);
        if (used == 0) break;
        if (cp < 0x80) {
            if (cp >= 'A' && cp <= 'Z') { letters++; sawUpper = 1; }
            else if (cp >= 'a' && cp <= 'z') { letters++; sawLower = 1; }
            else if (cp >= '0' && cp <= '9') digits++;
            else if (cp == ' ') spaces++;
            else symbols++;
        } else {
            /* 非 ASCII 一律视为"不像密码"，正常中文句子不该被拦 */
            return 0;
        }
        i += used;
    }
    if (spaces > 0) return 0;                        /* 带空格的是句子 */
    if (letters + digits == 0) return 0;
    /* 纯数字 4~8 位且**无任何符号**：典型短信验证码。
     * symbols 必须为 0 —— 否则 "2026-12-22"（8 位数字 + 2 个连字符）会被误拦。 */
    if (letters == 0 && symbols == 0 && digits >= 4 && digits <= 8) return 1;
    /* 大小写字母 + 数字混合、无空格、总长 8~32：典型密码 */
    if (letters >= 6 && digits >= 2 && symbols <= 2 && n >= 8 && n <= 32
        && sawUpper && sawLower) return 1;
    return 0;
}

#endif /* JBS_CLIP_MODEL_H */
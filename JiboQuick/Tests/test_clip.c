/* 剪贴板策略回归。这层最容易在真机上出两类问题：
 *   a) 中文/emoji 被切在半个码位上 → 列表里出现"�"
 *   b) 容量淘汰算错 → 数据库无限涨或一次删光
 * 这里对全部边界做硬断言，包括畸形 UTF-8 和代理对。 */
#include "../Core/JBSClipModel.h"
#include <stdio.h>
#include <stdlib.h>

static int checks = 0;
static int failures = 0;

#define CHECK(cond, ...) do { \
    checks++; \
    if (!(cond)) { failures++; \
        fprintf(stderr, "FAIL %s:%d  ", __FILE__, __LINE__); \
        fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } \
} while (0)

/* 判断一段字节是否是合法 UTF-8（不含半个字符、不含替代码位） */
static int valid_utf8(const unsigned char *s, size_t n) {
    size_t i = 0;
    while (i < n) {
        uint32_t cp; int clen;
        size_t used = JBSClipUTF8Decode(s + i, n - i, &cp, &clen);
        if (used == 0) return 0;
        if (used == 1 && cp == 0xFFFD) return 0;   /* 非法字节 */
        i += used;
    }
    return 1;
}

static void test_utf8_decode(void) {
    uint32_t cp; int clen;
    CHECK(JBSClipUTF8Decode((const unsigned char *)"A", 1, &cp, &clen) == 1 && cp == 'A' && clen == 1, "ascii");
    /* 中文 "中" E4 B8 AD */
    CHECK(JBSClipUTF8Decode((const unsigned char *)"\xE4\xB8\xAD", 3, &cp, &clen) == 3
          && cp == 0x4E2D && clen == 3, "cjk");
    /* emoji "😀" F0 9F 98 80 */
    CHECK(JBSClipUTF8Decode((const unsigned char *)"\xF0\x9F\x98\x80", 4, &cp, &clen) == 4
          && cp == 0x1F600 && clen == 4, "emoji");
    /* 半个中文字（只有前两字节）必须是非法，不能"猜"出来 */
    CHECK(JBSClipUTF8Decode((const unsigned char *)"\xE4\xB8", 2, &cp, &clen) == 1
          && cp == 0xFFFD, "truncated cjk must be invalid");
    /* 孤立续字节 */
    CHECK(JBSClipUTF8Decode((const unsigned char *)"\x80", 1, &cp, &clen) == 1
          && cp == 0xFFFD, "lone continuation");
    /* overlong 编码 (0xC0 0x80 = overlong NUL) 必须拒 */
    CHECK(JBSClipUTF8Decode((const unsigned char *)"\xC0\x80", 2, &cp, &clen) == 1
          && cp == 0xFFFD, "overlong must be rejected");
    /* UTF-8 里不允许的代理码位 ED A0 80 (D800) */
    CHECK(JBSClipUTF8Decode((const unsigned char *)"\xED\xA0\x80", 3, &cp, &clen) == 1
          && cp == 0xFFFD, "surrogate must be rejected");
    /* 超出 U+10FFFF 的 (F4 90 80 80) */
    CHECK(JBSClipUTF8Decode((const unsigned char *)"\xF4\x90\x80\x80", 4, &cp, &clen) == 1
          && cp == 0xFFFD, "beyond max cp");
    /* 空输入不得崩溃 */
    CHECK(JBSClipUTF8Decode(NULL, 0, &cp, &clen) == 0, "null input");
    CHECK(JBSClipUTF8Decode((const unsigned char *)"", 0, &cp, &clen) == 0, "empty");
}

static void test_safe_boundary(void) {
    const unsigned char *s = (const unsigned char *)"中文abc";
    size_t n = strlen((const char *)s);
    CHECK(n == 9, "byte length of 中文abc should be 9, got %zu", n);
    /* 切在 5 会切坏第二个中文（3+3=6 才完整），必须退回到 3 */
    CHECK(JBSClipSafeBoundary(s, n, 5) == 3, "cut must back off to 3, got %zu",
          JBSClipSafeBoundary(s, n, 5));
    CHECK(JBSClipSafeBoundary(s, n, 4) == 3, "cut 4 -> 3");
    CHECK(JBSClipSafeBoundary(s, n, 6) == 6, "cut 6 exact");
    CHECK(JBSClipSafeBoundary(s, n, 9) == 9, "cut full");
    CHECK(JBSClipSafeBoundary(s, n, 100) == 9, "cut beyond end");

    /* 4 字节 emoji：切在 1..3 都必须退回到 0 */
    const unsigned char *e = (const unsigned char *)"\xF0\x9F\x98\x80";
    for (size_t cut = 1; cut <= 3; cut++)
        CHECK(JBSClipSafeBoundary(e, 4, cut) == 0, "emoji cut %zu must be 0", cut);
    CHECK(JBSClipSafeBoundary(e, 4, 4) == 4, "emoji full");

    /* 穷举：任何切点下，前 N 字节都必须是合法 UTF-8 前缀 */
    const unsigned char *mix = (const unsigned char *)"a中😀bの";
    size_t mn = strlen((const char *)mix);
    for (size_t cut = 0; cut <= mn; cut++) {
        size_t safe = JBSClipSafeBoundary(mix, mn, cut);
        CHECK(safe <= cut, "boundary must not exceed limit");
        CHECK(valid_utf8(mix, safe), "prefix %zu bytes is not valid utf8", safe);
    }
}

static void test_flatten(void) {
    unsigned char out[256];
    const char *in = "  hello   world  ";
    size_t n = JBSClipFlatten((const unsigned char *)in, strlen(in), out, sizeof(out));
    CHECK(n == 11 && strcmp((const char *)out, "hello world") == 0,
          "flatten trim/collapse got %zu '%s'", n, out);

    const char *multi = "第一行\n第二行\t第三行";
    n = JBSClipFlatten((const unsigned char *)multi, strlen(multi), out, sizeof(out));
    CHECK(strcmp((const char *)out, "第一行 第二行 第三行") == 0, "newline flatten got '%s'", out);

    const char *fwide = "甲　乙";
    n = JBSClipFlatten((const unsigned char *)fwide, strlen(fwide), out, sizeof(out));
    CHECK(strcmp((const char *)out, "甲 乙") == 0, "ideographic space got '%s'", out);

    n = JBSClipFlatten((const unsigned char *)"   \n\t  ", 7, out, sizeof(out));
    CHECK(n == 0 && out[0] == 0, "all-blank must be empty");

    n = JBSClipFlatten((const unsigned char *)"\n\n  x\n\n", 7, out, sizeof(out));
    CHECK(strcmp((const char *)out, "x") == 0, "leading space leak: '%s'", out);

    unsigned char tiny[5];
    const char *longs = "abcdefghij";
    n = JBSClipFlatten((const unsigned char *)longs, strlen(longs), tiny, sizeof(tiny));
    CHECK(n == 4 && tiny[4] == 0 && strcmp((const char *)tiny, "abcd") == 0,
          "tiny cap got %zu '%s'", n, tiny);

    CHECK(JBSClipFlatten(NULL, 0, out, sizeof(out)) == 0, "null src");
    CHECK(JBSClipFlatten((const unsigned char *)"x", 1, NULL, 0) == 0, "null dst");
}

static void test_preview(void) {
    unsigned char out[256];

    size_t n = JBSClipPreview((const unsigned char *)"短文本", 9, out, sizeof(out), 100);
    CHECK(strcmp((const char *)out, "短文本") == 0, "short preview got '%s'", out);
    CHECK(n == 9, "short preview length %zu", n);

    char big[1024];
    memset(big, 0, sizeof(big));
    for (int i = 0; i < 100; i++) strcat(big, "汉字");   /* 600 字节 */
    size_t blen = strlen(big);
    n = JBSClipPreview((const unsigned char *)big, blen, out, sizeof(out), 60);
    CHECK(n <= 63, "preview too long: %zu", n);
    CHECK(strncmp((const char *)out + n - 3, "\xE2\x80\xA6", 3) == 0, "must end with ellipsis");
    size_t bodyLen = n - 3;
    CHECK(bodyLen % 3 == 0, "chinese body must be multiple of 3, got %zu", bodyLen);
    CHECK(valid_utf8(out, n), "preview is not valid utf8");

    char emo[512];
    memset(emo, 0, sizeof(emo));
    for (int i = 0; i < 50; i++) strcat(emo, "\xF0\x9F\x98\x80");
    size_t en = strlen(emo);
    n = JBSClipPreview((const unsigned char *)emo, en, out, sizeof(out), 41);
    CHECK(valid_utf8(out, n), "emoji preview invalid utf8");
    size_t emoBody = n - 3;
    CHECK(emoBody % 4 == 0, "emoji body must be multiple of 4, got %zu", emoBody);

    const char *mixStr = "abc中文\xF0\x9F\x98\x80xyz";
    size_t mixLen = strlen(mixStr);
    for (size_t cap = 8; cap <= mixLen + 8; cap++) {
        n = JBSClipPreview((const unsigned char *)mixStr, mixLen, out, sizeof(out), cap);
        CHECK(valid_utf8(out, n), "mixed preview invalid at cap %zu", cap);
        CHECK(n <= cap + 3, "preview exceeded cap %zu: %zu", cap, n);
    }

    unsigned char small[8];
    memset(small, 0xAA, sizeof(small));
    n = JBSClipPreview((const unsigned char *)big, blen, small, sizeof(small), 100);
    CHECK(n < sizeof(small), "small cap overflow: %zu", n);
    CHECK(small[n] == 0, "small cap not terminated");

    CHECK(JBSClipPreview((const unsigned char *)"x", 1, out, 4, 10) == 0, "cap too small");
    CHECK(JBSClipPreview((const unsigned char *)"x", 1, NULL, 100, 10) == 0, "null dst");
    CHECK(JBSClipPreview((const unsigned char *)"", 0, out, sizeof(out), 10) == 0, "empty input");
    CHECK(out[0] == 0, "empty must yield empty string");
}

static void test_decide(void) {
    CHECK(JBSClipDecide(1, 0, 10, 0) == JBSClipKeep, "normal text");
    CHECK(JBSClipDecide(0, 0, 0, 0) == JBSClipSkipEmpty, "no text");
    CHECK(JBSClipDecide(1, 0, 0, 0) == JBSClipSkipEmpty, "zero bytes");
    CHECK(JBSClipDecide(1, 1, 10, 0) == JBSClipSkipConcealed, "concealed wins over text");
    CHECK(JBSClipDecide(1, 0, JBS_CLIP_MAX_ENTRY_BYTES + 1, 0) == JBSClipSkipTooBig, "too big");
    CHECK(JBSClipDecide(1, 0, JBS_CLIP_MAX_ENTRY_BYTES, 0) == JBSClipKeep, "exactly max is ok");
    CHECK(JBSClipDecide(1, 0, 10, 1) == JBSClipSkipDup, "dup");
    CHECK(JBSClipDecide(1, 1, 10, 1) == JBSClipSkipConcealed, "concealed before dup");
    CHECK(strcmp(JBSClipDecisionName(JBSClipSkipConcealed), "skip-concealed") == 0, "name");
}

static void test_evict(void) {
    CHECK(JBSClipEvictCount(10, 1000, 100, 200, 2 * 1024 * 1024) == 0, "no evict");
    CHECK(JBSClipEvictCount(199, 1000, 100, 200, 2 * 1024 * 1024) == 0, "exactly at cap");
    CHECK(JBSClipEvictCount(200, 1000, 100, 200, 2 * 1024 * 1024) == 1, "evict one");
    int ev = JBSClipEvictCount(100, 900000, 200000, 200, 1000000);
    CHECK(ev >= 1, "byte overflow must evict");
    CHECK(ev <= 100, "must not evict more than exists");
    CHECK(JBSClipEvictCount(3, 100, 100, 2, 1000) == 2, "evict down to cap");
    CHECK(JBSClipEvictCount(0, 0, 5, 200, 1000000) == 0, "empty store");
    CHECK(JBSClipEvictCount(1, 0, 5000, 200, 1000) >= 0, "zero total bytes");

    /* 穷举：任何输入下删除数必须在 [0, existing] */
    for (int existing = 0; existing <= 260; existing += 13) {
        for (size_t total = 0; total <= 3000000; total += 250000) {
            for (size_t nb = 0; nb <= 300000; nb += 50000) {
                int k = JBSClipEvictCount(existing, total, nb, 200, 2 * 1024 * 1024);
                CHECK(k >= 0 && k <= existing, "evict out of range %d (existing %d)", k, existing);
            }
        }
    }
}

static void test_time_label(void) {
    char buf[32];
    size_t n = JBSClipTimeLabel(1000, 990, buf, sizeof(buf));
    CHECK(strcmp(buf, "刚刚") == 0, "just now got '%s'", buf);
    CHECK(n == strlen(buf), "time label length mismatch");
    JBSClipTimeLabel(1000, 1000 - 300, buf, sizeof(buf));
    CHECK(strcmp(buf, "5 分钟前") == 0, "5 minutes got '%s'", buf);
    JBSClipTimeLabel(100000, 100000 - 7200, buf, sizeof(buf));
    CHECK(strcmp(buf, "2 小时前") == 0, "2 hours got '%s'", buf);
    JBSClipTimeLabel(1000000, 1000000 - 86400 * 3, buf, sizeof(buf));
    CHECK(strcmp(buf, "3 天前") == 0, "3 days got '%s'", buf);
    /* 时间倒流（改过系统时间）不得出负数 */
    JBSClipTimeLabel(100, 200, buf, sizeof(buf));
    CHECK(strcmp(buf, "刚刚") == 0, "future timestamp got '%s'", buf);
    /* 小 buffer 不得溢出，且必须先清零 */
    char tiny[6];
    JBSClipTimeLabel(1000, 1000 - 7200, tiny, sizeof(tiny));
    CHECK(strlen(tiny) < sizeof(tiny), "time label overflowed tiny buffer");
    CHECK(JBSClipTimeLabel(0, 0, buf, 4) == 0, "cap too small must return 0");
    CHECK(buf[0] == 0, "cap too small must still clear the buffer");
}

static void test_secret(void) {
    /* 6 位验证码 */
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"123456", 6) == 1, "6-digit code");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"1234", 4) == 1, "4-digit code");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"12345", 5) == 1, "5-digit code");

    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"123", 3) == 0, "3 digits is not a code");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"123456789", 9) == 0, "9 digits too long");

    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"Abcdef12", 8) == 1, "password shape");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"MyP4ssw0rd", 10) == 1, "password shape 2");

    /* 正常句子绝不误判 */
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"hello world", 11) == 0, "sentence");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"你好这是一句话", 21) == 0, "chinese");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"https://a.com/x", 16) == 0, "url");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"abcdefgh", 8) == 0, "lowercase only");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"ABCDEFGH", 8) == 0, "uppercase only");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"2026-12-22", 10) == 0, "date");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"13800138000", 11) == 0, "phone number");
    CHECK(JBSClipLooksLikeSecret(NULL, 0) == 0, "null");
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)"123456", 0) == 0, "zero len");
    char huge[200];
    memset(huge, 'a', sizeof(huge));
    CHECK(JBSClipLooksLikeSecret((const unsigned char *)huge, sizeof(huge)) == 0, "huge input");
}

int main(void) {
    test_utf8_decode();
    test_safe_boundary();
    test_flatten();
    test_preview();
    test_decide();
    test_evict();
    test_time_label();
    test_secret();
    printf("clip model: checks=%d failures=%d\n", checks, failures);
    return failures ? 1 : 0;
}
/* test_queue.c — 单槽"只留最新帧"队列测试
 *
 * 重点验证的不是线程安全（单进程测不了真竞争），而是**所有权**：
 * 队列接管帧的 px 后，调用者不能再释放；覆盖时必须释放旧帧，
 * 否则每帧漏 1~14MB，录 30 秒就 OOM。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "JLSQueue.h"

static int g_fail = 0, g_pass = 0;
#define CHECK(c, fmt, ...) do { if (c) g_pass++; else { g_fail++; printf("  FAIL: " fmt "\n", ##__VA_ARGS__); } } while (0)

static JLSRGBA mkframe(int w, int h, uint8_t seed) {
    JLSRGBA f = {0};
    f.px = (uint8_t *)malloc((size_t)w * h * 4);
    memset(f.px, seed, (size_t)w * h * 4);
    f.w = w; f.h = h; f.stride = w * 4; f.t = seed;
    return f;
}

static void test_basic(void) {
    JLSQueueClear();
    JLSQueueResetStats();

    JLSRGBA f = mkframe(64, 48, 7);
    int rc = JLSQueuePushLatest(&f);
    CHECK(rc == 0, "first push returns 0 (no overwrite), got %d", rc);
    CHECK(JLSQueueHasPending() == 1, "has pending");

    JLSRGBA out = {0};
    CHECK(JLSQueuePop(&out) == 1, "pop ok");
    CHECK(out.w == 64 && out.h == 48, "dims preserved");
    CHECK(out.px && out.px[0] == 7, "pixel data preserved");
    CHECK(JLSQueueHasPending() == 0, "empty after pop");
    CHECK(JLSQueuePop(&out) == 0, "pop on empty returns 0");
    JLSQueueFreeFrame(&out);

    JLSQueueStats st; JLSQueueGetStats(&st);
    printf("  [basic] pushed=%ld popped=%ld overwritten=%ld\n",
           st.pushed, st.popped, st.overwritten);
    CHECK(st.pushed == 1 && st.popped == 1 && st.overwritten == 0, "stats correct");
}

static void test_overwrite(void) {
    JLSQueueClear();
    JLSQueueResetStats();

    for (int i = 0; i < 5; i++) {
        JLSRGBA f = mkframe(32, 32, (uint8_t)(i + 1));
        int rc = JLSQueuePushLatest(&f);
        if (i > 0) CHECK(rc == 1, "push %d should overwrite", i);
    }
    JLSRGBA out = {0};
    CHECK(JLSQueuePop(&out) == 1, "pop latest");
    CHECK(out.px[0] == 5, "latest frame kept (got %d)", out.px ? out.px[0] : -1);
    CHECK(JLSQueueHasPending() == 0, "only one slot");
    JLSQueueFreeFrame(&out);

    JLSQueueStats st; JLSQueueGetStats(&st);
    printf("  [overwrite] pushed=%ld overwritten=%ld (expect 5/4)\n",
           st.pushed, st.overwritten);
    CHECK(st.pushed == 5 && st.overwritten == 4, "overwrite counted");
}

static void test_clear(void) {
    JLSQueueClear();
    JLSRGBA f = mkframe(16, 16, 9);
    JLSQueuePushLatest(&f);
    JLSQueueClear();
    CHECK(JLSQueueHasPending() == 0, "clear empties");
    JLSRGBA out = {0};
    CHECK(JLSQueuePop(&out) == 0, "pop after clear = 0");
}

static void test_bad_input(void) {
    JLSQueueClear();
    CHECK(JLSQueuePushLatest(NULL) == -1, "NULL rejected");
    JLSRGBA bad = {0};
    CHECK(JLSQueuePushLatest(&bad) == -1, "zero-dim rejected");
    bad.px = (uint8_t *)malloc(4); bad.w = 0; bad.h = 0;
    CHECK(JLSQueuePushLatest(&bad) == -1, "w/h 0 rejected");
    free(bad.px);
}

int main(void) {
    printf("=== JiboLongShot queue tests ===\n");
    printf("[1] basic\n");       test_basic();
    printf("[2] overwrite\n");   test_overwrite();
    printf("[3] clear\n");       test_clear();
    printf("[4] bad input\n");   test_bad_input();
    printf("\nRESULT: pass=%d fail=%d\n", g_pass, g_fail);
    return g_fail ? 1 : 0;
}
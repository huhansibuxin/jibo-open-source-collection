/* JLSQueue.c — 单槽最新帧队列
 *
 * 线程安全用"自旋锁 + 双缓冲槽"实现，不用 pthread mutex：
 * 采集回调（ReplayKit 的高优先级队列）与主线程 tick 争用极短，
 * 自旋几轮就拿到，比系统调用进内核快。iSH 上没法跑真线程竞争测试，
 * 但逻辑正确性（覆盖语义/所有权）可以完整验证。
 */
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include "JLSQueue.h"

static JLSRGBA        gSlot;          /* 槽内容 */
static atomic_int     gHas = 0;       /* 槽是否有效 */
static atomic_flag    gLock = ATOMIC_FLAG_INIT;
static JLSQueueStats  gStats;
static atomic_int     gStatLock = 0;

static inline void lock(void)   { while (atomic_flag_test_and_set_explicit(&gLock, memory_order_acquire)) { } }
static inline void unlock(void) { atomic_flag_clear_explicit(&gLock, memory_order_release); }

int JLSQueuePushLatest(const JLSRGBA *frame) {
    if (!frame || !frame->px || frame->w <= 0 || frame->h <= 0) return -1;

    /* 像素所有权转移：调用者不再释放这块内存 */
    lock();
    int overwrote = 0;
    if (atomic_load(&gHas)) {
        free(gSlot.px);               /* 丢旧帧，被新帧覆盖 */
        overwrote = 1;
    }
    gSlot = *frame;
    atomic_store(&gHas, 1);
    unlock();

    while (atomic_exchange(&gStatLock, 1)) { }
    gStats.pushed++;
    if (overwrote) gStats.overwritten++;
    atomic_store(&gStatLock, 0);
    return overwrote;
}

int JLSQueuePop(JLSRGBA *out) {
    if (!out) return 0;
    lock();
    int has = atomic_load(&gHas);
    if (has) {
        *out = gSlot;
        memset(&gSlot, 0, sizeof gSlot);
        atomic_store(&gHas, 0);
    }
    unlock();
    if (!has) return 0;

    while (atomic_exchange(&gStatLock, 1)) { }
    gStats.popped++;
    atomic_store(&gStatLock, 0);
    return 1;
}

int JLSQueueHasPending(void) { return atomic_load(&gHas); }

void JLSQueueClear(void) {
    lock();
    if (atomic_load(&gHas)) {
        free(gSlot.px);
        memset(&gSlot, 0, sizeof gSlot);
        atomic_store(&gHas, 0);
    }
    unlock();
}

void JLSQueueFreeFrame(JLSRGBA *f) {
    if (!f) return;
    free(f->px);
    f->px = NULL;
    f->w = f->h = f->stride = 0;
}

void JLSQueueGetStats(JLSQueueStats *st) {
    if (!st) return;
    while (atomic_exchange(&gStatLock, 1)) { }
    *st = gStats;
    atomic_store(&gStatLock, 0);
}

void JLSQueueResetStats(void) {
    while (atomic_exchange(&gStatLock, 1)) { }
    memset(&gStats, 0, sizeof gStats);
    atomic_store(&gStatLock, 0);
}
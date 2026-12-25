/* JLSQueue.h — 单槽"只留最新帧"队列（纯 C，可离线测试）
 *
 * 为什么是单槽而不是 FIFO：
 *   静止判定必须基于最新画面。若积压 5 帧，用户已经停手 2 秒，
 *   队列里还在消费 1.5 秒前的帧，停止判定会滞后甚至永不触发。
 *   单槽 + 覆盖旧帧 = 判定永远反映最新屏幕状态。
 */
#ifndef JLS_QUEUE_H
#define JLS_QUEUE_H
#include "JLSFrame.h"

/* 推入一帧（拷贝像素所有权）。若槽已满则丢弃旧帧。
 * 返回 1 = 覆盖了旧帧，0 = 直接放入，-1 = 参数错误。 */
int  JLSQueuePushLatest(const JLSRGBA *frame);

/* 取出一帧（所有权转移给调用者，用 JLSQueueFreeFrame 释放）。
 * 返回 1 = 取到，0 = 空。 */
int  JLSQueuePop(JLSRGBA *out);

/* 当前槽里有没有帧 */
int  JLSQueueHasPending(void);

/* 丢弃槽内内容 */
void JLSQueueClear(void);

void JLSQueueFreeFrame(JLSRGBA *f);

/* 统计 */
typedef struct {
    long pushed;
    long popped;
    long overwritten;
} JLSQueueStats;
void JLSQueueGetStats(JLSQueueStats *st);
void JLSQueueResetStats(void);

#endif
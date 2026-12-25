/* 离线跑 test_e2e 用的宿主桩：移植版把 ReplayKit 采集换成了宿主钩子 */

/* 单调时钟：真机由 JBSLongShotV2.m 提供（mach_absolute_time 换算），
 * 离线测试用 POSIX 时钟顶上 */
/* 不依赖 CLOCK_MONOTONIC 的严格特性宏：直接用 timespec_get 的墙钟即可，
 * 离线测试只关心"单调递增、差值正确"，不关心基准点 */
#include <time.h>
double JLSMonotonic(void) {
    struct timespec ts;
    timespec_get(&ts, TIME_UTC);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

/* 兼容头：公共 iOS SDK 不含 libproc.h，这里提供工程实际用到的声明。
   用 -Iinclude 加入搜索路径后，#include <libproc.h> 会命中的就是本文件。 */
#ifndef JM_LIBPROC_SHIM_H
#define JM_LIBPROC_SHIM_H

#include <stdint.h>
#include <sys/types.h>

#define PROC_PIDPATHINFO_MAXSIZE 4096

/* proc_pidinfo flavors */
#define PROC_PIDTASKINFO 4

struct proc_taskinfo {
    uint64_t pti_virtual_size;
    uint64_t pti_resident_size;
    uint64_t pti_total_user;
    uint64_t pti_total_system;
    uint64_t pti_threads_user;
    uint64_t pti_threads_system;
    int32_t  pti_policy;
    int32_t  pti_faults;
    int32_t  pti_pageins;
    int32_t  pti_cow_faults;
    int32_t  pti_messages_sent;
    int32_t  pti_messages_received;
    int32_t  pti_syscalls_mach;
    int32_t  pti_syscalls_unix;
    int32_t  pti_csw;
    int32_t  pti_threadnum;
    int32_t  pti_numrunning;
    int32_t  pti_priority;
};

/* rusage flavors */
#define RUSAGE_INFO_V0 0
#define RUSAGE_INFO_V1 1
#define RUSAGE_INFO_V2 2
#define RUSAGE_INFO_V3 3
#define RUSAGE_INFO_V4 4
#define RUSAGE_INFO_V5 5
#define RUSAGE_INFO_V6 6

#ifdef __cplusplus
extern "C" {
#endif

int proc_pidpath(int pid, void *buffer, uint32_t buffersize);
int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize);

#ifdef __cplusplus
}
#endif

#endif /* JM_LIBPROC_SHIM_H */
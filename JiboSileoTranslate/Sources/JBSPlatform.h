#ifndef JBS_PLATFORM_H
#define JBS_PLATFORM_H
static inline int JBSOSAllowed(long major,long minor,long patch) {
    if (major<15 || major>17 || minor<0 || patch<0) return 0;
    if (major<17) return 1;
    return minor<3 || (minor==3 && patch<=1);
}
#endif

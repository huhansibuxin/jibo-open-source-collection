#ifndef LC_POLICY_H
#define LC_POLICY_H
#include <stdbool.h>
#include <stdint.h>

typedef enum { LCLamp = 0, LCCamera = 1, LCBoth = 2 } LCPosition;
static inline bool LCChosen(bool enabled, long position, long side) {
    return enabled && (side == LCLamp || side == LCCamera) &&
           (position == LCBoth || position == side);
}

typedef struct { double last; bool running; } LCGate;
static inline bool LCStart(LCGate *g, bool active, bool visible, bool recognized, double now) {
    // One gate across both controls: two concurrent taps must not submit twice.
    if (!active || !visible || !recognized || g->running || !(now >= 0.0) ||
        !(now - g->last >= 0.72)) return false;
    g->last = now;
    g->running = true;
    return true;
}
static inline void LCFinish(LCGate *g) {g->running = false;}

typedef enum { LCUnavailable, LCInFlight, LCEmpty, LCDispatch } LCDecision;
static inline LCDecision LCAction(bool valid, bool clearing, bool known, uint64_t count) {
    if (!valid) return LCUnavailable;
    if (clearing) return LCInFlight;
    if (known && count == 0) return LCEmpty;
    return LCDispatch;
}
#endif

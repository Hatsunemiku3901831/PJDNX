#include <stdbool.h>
#include "input_map.h"

static struct {
    bool down[KBD_COUNT];
    uint32_t held;
    int owner[2][2];  // [stick][axis], zero for neutral, otherwise IM_LUP ... IM_RRIGHT
} kbd;

static void kbd_direction(int fn, bool pressed) {
    int home = fn >= IM_RUP;
    int axis = (fn == IM_LUP || fn == IM_LDOWN || fn == IM_RUP || fn == IM_RDOWN);
    int *local = &kbd.owner[home][axis], *other = &kbd.owner[1-home][axis];
    if (pressed) {
        if (*local && !*other) *other = fn;
        else *local = fn;
    } else {
        if (*local == fn) *local = 0;
        if (*other == fn) *other = 0;
    }
}

static int32_t kbd_axis(int stick, int axis) {
    int fn = kbd.owner[stick][axis];
    if (!fn) return 0;
    return (fn == IM_LUP || fn == IM_RUP || fn == IM_LRIGHT || fn == IM_RRIGHT)
        ? DM_STICK_MAX : -DM_STICK_MAX;
}

static bool kbd_update(size_t i, bool pressed) {
    kbd.down[i] = pressed;
    uint32_t before = kbd.held;
    kbd.held = 0;
    for (size_t j = 0; j < KBD_COUNT; ++j)
        if (kbd.down[j]) kbd.held |= 1u << kbd_fn(j);
    bool changed = before != kbd.held;
    if (changed && kbd_fn(i) >= IM_LUP) kbd_direction(kbd_fn(i), pressed);
    return changed;
}

static bool kbd_clear_locked(void) {
    bool had = kbd.held != 0;
    memset(&kbd, 0, sizeof kbd);
    return had;
}

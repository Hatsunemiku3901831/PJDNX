#include <stdbool.h>
#include "input_map.h"

static struct {
    enum { KBD_UP, KBD_HELD, KBD_INTERRUPTED } state[KBD_COUNT];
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
    // An interrupted shortcut stays physically down until release, including during key repeat.
    if ((kbd.state[i] != KBD_UP) == pressed) return false;
    kbd.state[i] = pressed ? KBD_HELD : KBD_UP;
    int fn = kbd_fn(i);
    bool interrupt = pressed && fn < 4;
    uint32_t before = kbd.held;
    kbd.held = 0;
    for (size_t j = 0; j < KBD_COUNT; ++j) {
        if (kbd.state[j] != KBD_HELD) continue;
        int active = kbd_fn(j);
        uint32_t mask = pjd_masks[active];
        if (interrupt && active > IM_RRIGHT && (mask & (DM_BTN_A | DM_BTN_B | DM_BTN_X | DM_BTN_Y)))
            kbd.state[j] = KBD_INTERRUPTED;
        else kbd.held |= mask;
    }
    bool changed = before != kbd.held;
    if (changed && fn >= IM_LUP && fn <= IM_RRIGHT) kbd_direction(fn, pressed);
    return changed;
}

static bool kbd_clear_locked(void) {
    bool had = kbd.held != 0;
    memset(&kbd, 0, sizeof kbd);
    return had;
}

/* 3D at half the game's rate, drawn by the engine's own split-frame path. The six places are in hooks.tsv. */
#include <stdint.h>

enum { PJD_STAGE_GATE = 16 };
static int pjd_stage_half, pjd_stage_blend;

static void pjd_stage_gate(uint64_t *regs, int event) {
    if (event > 2) {                    // the setters: handheld and docked, heavy and light songs
        regs[1] = pjd_stage_half;
    } else if (!pjd_stage_half) {
        return;
    } else if (event == 2) {            // as if the history were short: one picture instead of a mix of two
        if (!pjd_stage_blend) regs[8] = 0;
    } else {                            // the flags' first value, and the phase, so that the first frame opens a picture
        regs[9] |= 0x7800ull << 32;
        *(uint32_t *)(uintptr_t)(regs[19] + 0x65708f88) = 1;
    }
}

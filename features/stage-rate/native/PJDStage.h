/* Leave startup at full rate so the main menu can build its background.
   Apply the requested rate to the engine's four scene setters in hooks.tsv. */
#include <stdint.h>

enum { PJD_STAGE_GATE = 16 };
static int pjd_stage_half;

static void pjd_stage_gate(uint64_t *regs, int event) {
    (void)event;
    regs[1] = pjd_stage_half;
}

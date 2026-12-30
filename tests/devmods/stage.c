#include <stdio.h>
#include "PJDStage.h"

int main(void) {
    for (int half = 0; half <= 1; ++half) {
        pjd_stage_half = half;
        uint32_t phase = 7;
        uint64_t regs[20] = {0};
        regs[19] = (uintptr_t)&phase - 0x65708f88;
        regs[9] = 0x1032055a00000001ull;
        pjd_stage_gate(regs, 1);
        printf("%llx %u\n", (unsigned long long)regs[9], phase);
        for (int blend = 0; blend <= 1; ++blend) {
            pjd_stage_blend = blend;
            regs[8] = 2;
            pjd_stage_gate(regs, 2);
            printf("%d", (int)regs[8]);
        }
        for (int event = 3; event <= 6; ++event) {
            printf(" ");
            for (int value = 0; value <= 1; ++value) {
                regs[1] = value;
                pjd_stage_gate(regs, event);
                printf("%d", (int)regs[1]);
            }
        }
        puts("");
    }
}

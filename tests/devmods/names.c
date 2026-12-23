#include "PJDNames.h"

int main(int argc, char **argv) {
    size_t names;
    int line = pjd_read_names(argv[1], &names);
    if (line) {
        printf("error %d\n", line);
        return 0;
    }
    printf("names %zu\n", names);
    for (int i = 2; i < argc; ++i) {
        int kind;
        unsigned id;
        sscanf(argv[i], "%d:%u", &kind, &id);
        uint64_t regs[100] = {0};
        uint32_t stack[64] = {0};
        regs[99] = (uintptr_t)stack;
        stack[(16 + (kind == 1 ? 0xb0 : 0x88)) / sizeof *stack] = id;
        pjd_name_gate(regs, kind);
        puts(regs[0] ? (const char *)(uintptr_t)regs[0] : "-");
    }
    return 0;
}

#ifndef PJD_NAMES_H
#define PJD_NAMES_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { PJD_NAME_GATE = 19, PJD_NAME_IDS = 1536 };

/* Modules (1) and customize items (2) can share the same id. */
static const char *pjd_names[3][PJD_NAME_IDS];

static int pjd_name_row(char *row);

static int pjd_read_names(const char *layer, size_t *count) {
    char path[strlen(layer) + sizeof "/tables/names.tsv"];
    snprintf(path, sizeof path, "%s/tables/names.tsv", layer);
    FILE *file = fopen(path, "rb");
    if (!file) return -1;

    size_t bytes = 0;
    while (fgetc(file) != EOF) ++bytes;
    if (ferror(file)) {
        fclose(file);
        return -1;
    }
    rewind(file);
    /* The names point into this buffer for the life of the process. */
    char *text = malloc(bytes + 1);
    size_t read = fread(text, 1, bytes, file);
    fclose(file);
    if (read != bytes) return -1;
    text[bytes] = 0;

    *count = 0;
    for (char *row = text; row < text + bytes; ++*count) {
        char *end = strchr(row, '\n');
        if (!end) return (int)*count + 1;
        *end = 0;
        if (!pjd_name_row(row)) return (int)*count + 1;
        row = end + 1;
    }
    return 0;
}

static int pjd_name_row(char *row) {
    int kind = row[0] - '0';
    if (kind < 1 || kind > 2 || row[1] != '\t' || row[2] < '0' || row[2] > '9') return 0;
    char *tab;
    long id = strtol(row + 2, &tab, 10);
    if (id >= PJD_NAME_IDS || *tab != '\t' || !tab[1]) return 0;
    pjd_names[kind][id] = tab + 1;
    return 1;
}

static void pjd_name_gate(uint64_t *regs, int kind) {
    /* entry.S saves the gate's sp after the frame pointer and link register were pushed. */
    const char *sp = (const char *)(uintptr_t)regs[99] + 16;
    uint32_t id = *(const uint32_t *)(sp + (kind == 1 ? 0xb0 : 0x88));
    if (id < PJD_NAME_IDS && pjd_names[kind][id]) regs[0] = (uint64_t)(uintptr_t)pjd_names[kind][id];
}

#endif

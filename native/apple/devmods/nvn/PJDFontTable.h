#ifndef PJD_FONT_TABLE_H
#define PJD_FONT_TABLE_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    uint16_t (*cells)[4];
    uint16_t *points;
    size_t cell_count, point_count;
} pjd_font_table;

static int pjd_font_row(const char *row, pjd_font_table *out) {
    int cell = !strncmp(row, "cell\t", 5);
    if (cell && out->point_count) return 0;
    if (!cell && strncmp(row, "extra\t", 6)) return 0;
    const char *field = row + (cell ? 5 : 6);
    unsigned count = cell ? 4 : 1;
    uint16_t values[4];
    for (unsigned i = 0; i < count; i++) {
        size_t n = strspn(field, cell ? "0123456789" : "0123456789abcdef");
        if (!n || field[n] != (i + 1 == count ? '\n' : '\t')) return 0;
        unsigned long value = strtoul(field, NULL, cell ? 10 : 16);
        if (value > UINT16_MAX) return 0;
        values[i] = (uint16_t)value;
        field += n + 1;
    }
    if (cell) {
        out->cells = realloc(out->cells, (out->cell_count + 1) * sizeof *out->cells);
        memcpy(out->cells[out->cell_count++], values, sizeof values);
    } else {
        out->points = realloc(out->points, (out->point_count + 1) * sizeof *out->points);
        out->points[out->point_count++] = values[0];
    }
    return 1;
}

static int pjd_read_font(const char *layer, pjd_font_table *out) {
    char path[strlen(layer) + sizeof "/tables/font.tsv"];
    snprintf(path, sizeof path, "%s/tables/font.tsv", layer);
    FILE *file = fopen(path, "rb");
    if (!file) return -1;
    *out = (pjd_font_table){0};
    char row[sizeof "cell\t65535\t65535\t65535\t65535\n"];
    int line = 0;
    while (fgets(row, sizeof row, file)) {
        line++;
        if (!pjd_font_row(row, out)) {
            fclose(file);
            return line;
        }
    }
    int error = ferror(file) ? line + 1 : 0;
    fclose(file);
    return error;
}

#endif

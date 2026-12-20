#include <stdio.h>
#include "extension.h"
#include "PJDRoster.h"
#include "PJDFontTable.h"

int main(int argc, char **argv) {
    static const pjd_ext_song songs[] = {{5, "a/pv-1", "a"}, {7, "b/pv-2", "b"}, {9, "c/pv-3", "c"}};
    static const uint8_t masks[] = {3, 0, 2};
    pjd_roster roster = {0};
    pjd_font_table font = {0};
    int line = pjd_read_roster(argv[1], songs, masks, 3, &roster);
    if (line) {
        printf("roster error %d\n", line);
        return 0;
    }
    line = pjd_read_font(argv[1], &font);
    if (line) {
        printf("font error %d\n", line);
        return 0;
    }
    printf("songs %zu\n", roster.count);
    for (size_t i = 0; i < roster.count; i++) {
        const pjd_ext_song *song = &roster.songs[i];
        printf("%d %s %s %u\n", song->pv, song->identity, song->revision, roster.masks[i]);
    }
    printf("font %zu %zu\n", font.cell_count, font.point_count);
    for (size_t i = 0; i < font.cell_count; i++) {
        const uint16_t *p = font.cells[i];
        printf("cell %u %u %u %u\n", p[0], p[1], p[2], p[3]);
    }
    for (size_t i = 0; i < font.point_count; i++) printf("extra %x\n", font.points[i]);
    return 0;
}

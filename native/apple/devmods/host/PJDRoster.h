#ifndef PJD_ROSTER_H
#define PJD_ROSTER_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    pjd_ext_song *songs;
    uint8_t *masks;
    size_t count;
} pjd_roster;

static int pjd_roster_row(char *row, pjd_ext_song *song, uint8_t *mask);

static int pjd_read_roster(const char *layer, const pjd_ext_song *songs,
                           const uint8_t *masks, size_t count, pjd_roster *out) {
    char path[strlen(layer) + sizeof "/tables/roster.tsv"];
    snprintf(path, sizeof path, "%s/tables/roster.tsv", layer);
    FILE *file = fopen(path, "rb");
    if (!file) return -1;

    size_t bytes = 0, total = count;
    for (int c; (c = fgetc(file)) != EOF; ++bytes)
        if (c == '\n') ++total;
    if (ferror(file)) {
        fclose(file);
        return -1;
    }
    rewind(file);
    /* The appended identities and revisions point into this buffer. */
    char *text = malloc(bytes + 1);
    size_t read = fread(text, 1, bytes, file);
    fclose(file);
    if (read != bytes) return -1;
    text[bytes] = 0;

    pjd_ext_song *joined = malloc(total * sizeof *joined);
    uint8_t *bits = malloc(total);
    memcpy(joined, songs, count * sizeof *joined);
    memcpy(bits, masks, count);
    size_t i = count;
    for (char *row = text; row < text + bytes; ++i) {
        int line = (int)(i - count + 1);
        char *end = strchr(row, '\n');
        if (!end) return line;
        *end = 0;
        if (!pjd_roster_row(row, &joined[i], &bits[i])) return line;
        row = end + 1;
    }
    *out = (pjd_roster){joined, bits, total};
    return 0;
}

static int pjd_roster_row(char *row, pjd_ext_song *song, uint8_t *mask) {
    char *tab;
    long slot = strtol(row, &tab, 10);
    if (*row < '0' || *row > '9' || slot < 1 || slot > 4095 || *tab != '\t') return 0;
    char *key = tab + 1;
    char *pv = key + strspn(key, "abcdefghijklmnopqrstuvwxyz0123456789_-");
    if (pv == key || strncmp(pv, "/pv-", 4)) return 0;
    char *number = pv + 4;
    tab = number + strspn(number, "0123456789");
    if (tab == number || *tab != '\t') return 0;
    *tab = 0;
    char *revision = tab + 1;
    if (strspn(revision, "0123456789abcdef") != 64 || revision[64] != '\t') return 0;
    revision[64] = 0;
    char *bits = revision + 65;
    if (*bits < '0' || *bits > '3' || bits[1]) return 0;
    *song = (pjd_ext_song){(int32_t)slot, key, revision};
    *mask = *bits - '0';
    return 1;
}

#endif

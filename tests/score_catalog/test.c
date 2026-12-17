#include "extension.h"
#include <sqlite3.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { MAX = 1024, NATIVE = 221 };
typedef struct {
    pjd_ext_song song;
    char key[201], rev[65];
    uint32_t marker;
} Item;
static unsigned char base[PJD_EXT_SLOTS][PJD_EXT_STRIDE], saved[sizeof base];
static Item items[MAX];
static pjd_ext_song songs[MAX];
static size_t n;
static void (*gate)(uint64_t *, int);
static const char *database;
void gate_obs_set(int id, void (*fn)(uint64_t *, int)) {
    assert(id == PJD_EXT_GATE);
    gate = fn;
}
int gate_obs_present(int id) { return id == PJD_EXT_GATE; }
static void fatal(const char *s) {
    fprintf(stderr, "unexpected fatal: %s\n", s);
    abort();
}
static void refresh(void) {
    for (size_t i = 0; i < n; i++) {
        items[i].song.identity = items[i].key;
        items[i].song.revision = items[i].rev;
        songs[i] = items[i].song;
    }
}
static void start(int mode) {
    refresh();
    assert(pjd_ext_install((uintptr_t)base - 0x4d0e171c, database, songs, n, "synthetic-rule-v1", mode,
                           fatal) == SQLITE_OK);
}
static void unchanged(void) { assert(!memcmp(saved, base, sizeof base)); }
static int load_records(void) {
    uint64_t r[31] = {[20] = (uintptr_t)base, [25] = PJD_EXT_SLOTS, [26] = PJD_EXT_STRIDE};
    size_t seen = 0, count = 0;
    do {
        gate(r, 12);
        int32_t id;
        unsigned char *p = (unsigned char *)(uintptr_t)r[20];
        memcpy(&id, p, 4);
        if (seen >= PJD_EXT_SLOTS && id != -1) {
            size_t idx = seen - PJD_EXT_SLOTS;
            uint32_t value;
            assert(idx < n && id == items[idx].song.pv);
            memcpy(&value, p + 16, sizeof value);
            assert(value == items[idx].marker);
            assert(p[PJD_EXT_STRIDE - 1] == 0x56);
            count++;
        }
        gate(r, 13);
        --r[25];
        r[20] += r[26];
        assert(++seen <= n + PJD_EXT_SLOTS);
    } while (r[25]);
    assert(seen == n + PJD_EXT_SLOTS && r[20] == (uintptr_t)base + sizeof base);
    unchanged();
    return (int)count;
}
static unsigned char *allocate(int32_t id, int event) {
    static const unsigned dest[] = {0, 1, 19, 1, 28, 26, 27, 20, 19, 21, 20, 21};
    uint64_t r[31] = {0};
    r[event == 2 || event == 7 || event == 8] = (uint32_t)id;
    r[dest[event]] = (uintptr_t)base[NATIVE];
    gate(r, event);
    return (unsigned char *)(uintptr_t)r[dest[event]];
}
static void commit(void) {
    uint64_t r[31] = {1};
    gate(r, 14);
    r[0] = 0;
    gate(r, 15);
    unchanged();
}
int main(int argc, char **argv) {
    assert(argc == 3 || argc == 4);
    database = argv[2];
    FILE *f = fopen(argv[1], "rb");
    assert(f);
    char line[512];
    size_t bases = 0;
    memset(base, 0xff, sizeof base);
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, "base\t", 5)) {
            int id = atoi(line + 5);
            assert(id > 0 && bases < NATIVE);
            memcpy(base[bases], &id, 4);
            uint32_t val = 0xa5000000u + (uint32_t)bases;
            memcpy(base[bases] + 16, &val, 4);
            bases++;
        } else if (!strncmp(line, "song\t", 5)) {
            int id;
            char key[201], rev[65], extra;
            assert(n < MAX && sscanf(line, "song\t%d\t%200[^\t]\t%64s %c", &id, key, rev, &extra) == 3);
            items[n].song.pv = id;
            strcpy(items[n].key, key);
            strcpy(items[n].rev, rev);
            items[n].marker = (uint32_t)n + 1000;
            n++;
        } else
            assert(!"invalid fixture");
    }
    fclose(f);
    assert(bases == NATIVE && n > 1 && n <= MAX);
    base[NATIVE][PJD_EXT_STRIDE - 1] = 0x56;
    memcpy(saved, base, sizeof base);
    if (argc == 4) {
        assert(!strcmp(argv[3], "verify"));
        start(0);
        assert(load_records() == (int)n);
        pjd_ext_close();
        unchanged();
        puts("PASS fresh-process reload");
        return 0;
    }
    start(0);
    assert(load_records() == 0);
    for (size_t i = 0; i < n; i++) {
        unsigned char *p = allocate(items[i].song.pv, 1 + (int)(i % 11));
        assert(p != base[NATIVE]);
        memcpy(p, &items[i].song.pv, 4);
        memcpy(p + 16, &items[i].marker, 4);
        for (int event = 1; event <= 11; event++)
            assert(p == allocate(items[i].song.pv, event));
    }
    unchanged();
    commit();
    pjd_ext_close();
    start(1);
    assert(load_records() == 0);
    pjd_ext_close();
    start(2);
    assert(load_records() == 0);
    pjd_ext_close();
    start(0);
    assert(load_records() == (int)n);
    pjd_ext_close();
    char original[65];
    strcpy(original, items[0].rev);
    strcpy(items[0].rev, "synthetic-new-revision");
    start(0);
    assert(load_records() == (int)n - 1);
    pjd_ext_close();
    strcpy(items[0].rev, original);
    /* Reorder the real identities and assign new synthetic numeric PVs. */
    for (size_t i = 0; i < n / 2; i++) {
        Item tmp = items[i];
        items[i] = items[n - 1 - i];
        items[n - 1 - i] = tmp;
    }
    for (size_t i = 0; i < n; i++)
        items[i].song.pv = 20000 + (int)i;
    start(0);
    assert(load_records() == (int)n);
    commit();
    pjd_ext_close();
    /* Remove one identity from the active catalog; this does not delete its DB row. */
    Item removed = items[n - 1];
    n--;
    start(0);
    assert(load_records() == (int)n);
    commit();
    pjd_ext_close();
    items[n++] = removed;
    start(0);
    assert(load_records() == (int)n);
    pjd_ext_close();
    unchanged();
    printf("PASS native=%d extras=%zu total=%zu crossed300=%s reopen=ok remap=ok remove_restore=ok "
           "revision=ok modes=ok gates=15\n",
           NATIVE, n, NATIVE + n, NATIVE + n > 300 ? "yes" : "no");
}

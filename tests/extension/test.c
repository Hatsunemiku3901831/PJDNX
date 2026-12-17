#include "extension.h"
#include <assert.h>
#include <setjmp.h>
#include <sqlite3.h>
#include <stdio.h>
#include <string.h>

enum { N = 350 };
static unsigned char base[PJD_EXT_SLOTS][PJD_EXT_STRIDE], saved[sizeof base];
static pjd_ext_song songs[N];
static char keys[N][32];
static void (*gate)(uint64_t *, int);
static int present = 1, expect_failure;
static jmp_buf failure;
static const char *db;
void gate_obs_set(int id, void (*fn)(uint64_t *, int)) {
    assert(id == 18);
    gate = fn;
}
int gate_obs_present(int id) { return id == 18 && present; }
static void fatal(const char *message) {
    assert(expect_failure && message && *message);
    longjmp(failure, 1);
}
static int start(const char *rules, int mode) {
    return pjd_ext_install((uintptr_t)base - 0x4d0e171c, db, songs, N, rules, mode, fatal);
}
static int load_records(void) {
    uint64_t regs[31] = {[20] = (uintptr_t)base, [25] = PJD_EXT_SLOTS, [26] = PJD_EXT_STRIDE};
    int count = 0, seen = 0;
    do {
        gate(regs, 12);
        int32_t id;
        const unsigned char *slot = (const unsigned char *)(uintptr_t)regs[20];
        memcpy(&id, slot, 4);
        if (seen >= PJD_EXT_SLOTS && id >= 0) {
            int i = seen - PJD_EXT_SLOTS;
            assert(i < N && songs[i].pv == id);
            assert(slot[16] == (unsigned char)i && slot[PJD_EXT_STRIDE - 1] == 0x56);
            ++count;
        }
        gate(regs, 13);
        --regs[25];
        regs[20] += regs[26];
        assert(++seen <= N + PJD_EXT_SLOTS);
    } while (regs[25]);
    assert(seen == N + PJD_EXT_SLOTS);
    assert(regs[20] == (uintptr_t)base + sizeof base);
    return count;
}
static unsigned char *allocate(int32_t id, int event) {
    const unsigned reg[] = {0, 1, 19, 1, 28, 26, 27, 20, 19, 21, 20, 21};
    uint64_t regs[31] = {0};
    regs[event == 2 || event == 7 || event == 8] = id;
    regs[reg[event]] = (uintptr_t)base[2];
    gate(regs, event);
    return (unsigned char *)(uintptr_t)regs[reg[event]];
}

static void check_visibility(unsigned char *slot, unsigned editions) {
    unsigned char original[PJD_EXT_STRIDE];
    memcpy(original, slot, sizeof original);
    for (int i = 0; i < 15; ++i) {
        uintptr_t ptr = (uintptr_t)slot + 4 + 0x120 * i;
        for (int delta = -1; delta <= 1; ++delta) {
            uint64_t regs[31] = {ptr + delta};
            gate(regs, 16);
            if (!delta && ((i == 3 && (editions & 1)) || (i == 8 && (editions & 2)))) {
                assert(regs[0] != ptr && ((const unsigned char *)(uintptr_t)regs[0])[0x11d] == 1);
            } else assert(regs[0] == ptr + delta);
        }
    }
    assert(!memcmp(slot, original, sizeof original));
}

int main(int argc, char **argv) {
    assert(argc == 2);
    db = argv[1];
    for (int i = 0; i < N; ++i) {
        snprintf(keys[i], sizeof keys[i], "fixture-%d", i);
        songs[i] = (pjd_ext_song){900 + i, keys[i], "rev-one"};
    }
    memset(base, 0xff, sizeof base);
    base[2][PJD_EXT_STRIDE - 1] = 0x56;
    memcpy(saved, base, sizeof base);
    present = 0;
    assert(start("rules", 0) == SQLITE_MISUSE);
    present = 1;
    assert(!pjd_ext_install((uintptr_t)base - 0x4d0e171c, db, NULL, 0, "rules", 0, fatal));
    static const uint8_t jp_only[] = {0, 3};
    pjd_ext_chart_masks(NULL, jp_only, sizeof jp_only);
    int32_t id = 1;
    memcpy(base[0], &id, 4);
    check_visibility(base[0], 3);
    uint64_t last[31] = {[20] = (uintptr_t)base[PJD_EXT_SLOTS-1], [25] = 1, [26] = PJD_EXT_STRIDE};
    gate(last, 13);
    assert(last[20] == (uintptr_t)base[PJD_EXT_SLOTS-1] && last[25] == 1);
    pjd_ext_close();
    memcpy(base, saved, sizeof base);
    songs[0].pv = songs[1].pv;
    assert(start("rules", 0) == SQLITE_MISUSE);
    songs[0].pv = 900;
    assert(!start("rules", 0) && !load_records());
    assert(allocate(100, 2) == base[2]);
    static const uint8_t editions[N] = {3, 1, 2};
    static const uint8_t native[] = {0, 1, 2, 3};
    pjd_ext_chart_masks(editions, native, sizeof native);
    check_visibility(base[2], 0);
    for (int32_t id = 0; id <= 4; ++id) {
        memcpy(base[0], &id, 4);
        memcpy(base[PJD_EXT_SLOTS - 1], &id, 4);
        check_visibility(base[0], id < 4 ? native[id] : 0);
        check_visibility(base[PJD_EXT_SLOTS - 1], id < 4 ? native[id] : 0);
    }
    memset(base[0], 0xff, 4);
    memset(base[PJD_EXT_SLOTS - 1], 0xff, 4);
    uintptr_t outside[] = {(uintptr_t)base - PJD_EXT_STRIDE + 0x364,
                           (uintptr_t)base + sizeof base + 0x364};
    for (size_t i = 0; i < sizeof outside / sizeof outside[0]; ++i) {
        uint64_t read[31] = {outside[i]};
        gate(read, 16);
        assert(read[0] == outside[i]);
    }
    for (int i = 0; i < N; ++i) {
        unsigned char *slot = allocate(songs[i].pv, 1 + i % 11);
        assert(slot != base[2] && slot[PJD_EXT_STRIDE - 1] == 0x56);
        check_visibility(slot, 0);
        memcpy(slot, &songs[i].pv, 4);
        check_visibility(slot, editions[i]);
        slot[16] = (unsigned char)i;
        assert(slot == allocate(songs[i].pv, 1));
    }
    assert(!memcmp(saved, base, sizeof base));
    uint64_t regs[31] = {1};
    gate(regs, 14);
    regs[0] = 0;
    gate(regs, 15);
    pjd_ext_close();
    assert(!gate);
    for (int mode = 1; mode <= 2; ++mode) {
        assert(!start("rules", mode) && !load_records());
        pjd_ext_chart_masks(editions, native, sizeof native);
        int32_t native_id = 3;
        memcpy(base[0], &native_id, 4);
        check_visibility(base[0], 0);
        memset(base[0], 0xff, 4);
        unsigned char *slot = allocate(songs[0].pv, 1);
        memcpy(slot, &songs[0].pv, 4);
        check_visibility(slot, 0);
        pjd_ext_close();
    }
    assert(!start("other-rules", 0) && !load_records());
    pjd_ext_close();
    songs[0].revision = "rev-two";
    assert(!start("rules", 0) && load_records() == N - 1);
    pjd_ext_close();
    songs[0].revision = "rev-one";
    for (int i = 0; i < N; ++i)
        songs[i].pv += 10000;
    assert(!start("rules", 0) && load_records() == N);
    memcpy(base[0], &songs[0].pv, 4);
    expect_failure = 1;
    if (!setjmp(failure)) {
        load_records();
        assert(!"must reject PV collision with base save");
    }
    memset(base, 0, sizeof base);
    if (!setjmp(failure)) {
        load_records();
        assert(!"must reject a completely full legacy save");
    }
    memcpy(base, saved, sizeof base);
    if (!setjmp(failure)) {
        regs[0] = 1;
        gate(regs, 14);
        gate(regs, 15);
        assert(!"must reject failed guest commit");
    }
    pjd_ext_close();
    assert(!gate);
    assert(!memcmp(saved, base, sizeof base));
    puts("PASS 350 extras, 11 stores, 300 base, 3 modes, revision, remap, collision, commit failure");
}

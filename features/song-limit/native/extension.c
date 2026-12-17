/* JP v524288 experimental record storage. No calls into guest code from gates. */
#include "extension.h"
#include <pthread.h>
#include <sqlite3.h>
#include <stdlib.h>
#include <string.h>

extern void gate_obs_set(int id, void (*fn)(uint64_t *, int));
extern int gate_obs_present(int id);

enum { TABLE = 0x4d0e171c, LOAD = 12, STEP = 13, WRITE_PRIMARY = 14, COMMITTED = 15,
       CHART_READ = 16 };
typedef struct { uint8_t bytes[PJD_EXT_STRIDE]; } Record;
typedef struct { int32_t id; char *key, *rev; } Entry;
static struct {
    sqlite3 *db;
    uintptr_t table;
    Entry *catalog;
    const uint8_t *extra_masks;
    const uint8_t *native_masks;
    size_t native_count;
    Record *pool; /* element 0 is the predecessor for the original guest increment */
    size_t count;
    char *rules;
    int mode;
    int installed;
    void (*fatal)(const char *);
} state;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static _Thread_local int primary_written;

void pjd_ext_chart_masks(const uint8_t *extra, const uint8_t *native, size_t native_count) {
    state.extra_masks = extra;
    state.native_masks = native;
    state.native_count = native_count;
}

static int32_t id_at(const void *p) {
    int32_t id;
    memcpy(&id, p, sizeof id);
    return id;
}

static size_t find_pv(int32_t pv) {
    for (size_t i = 0; i < state.count; ++i)
        if (state.catalog[i].id == pv) return i + 1;
    return 0;
}

static char *copy_text(const char *text) {
    size_t bytes = strlen(text) + 1;
    char *copy = malloc(bytes);
    if (copy) memcpy(copy, text, bytes);
    return copy;
}

static int transfer(int writing) {
    static const char fetch[] =
        "SELECT data FROM extension_jp108 WHERE song=? AND revision=? AND rules=? AND mode=?";
    static const char store[] =
        "INSERT OR REPLACE INTO extension_jp108(song, revision, rules, mode, data) VALUES(?,?,?,?,?)";
    sqlite3_stmt *stmt = NULL;
    int rc = sqlite3_exec(state.db, writing ? "BEGIN IMMEDIATE" : "BEGIN", NULL, NULL, NULL);
    if (rc != SQLITE_OK) return rc;
    rc = sqlite3_prepare_v2(state.db, writing ? store : fetch, -1, &stmt, NULL);
    for (size_t i = 1; rc == SQLITE_OK && i <= state.count; ++i) {
        Entry *entry = &state.catalog[i-1];
        Record *record = &state.pool[i];
        if (writing && id_at(record) == -1) continue;
        if (writing && id_at(record) != entry->id) {
            rc = SQLITE_CORRUPT;
            break;
        }
        if ((rc = sqlite3_bind_text(stmt, 1, entry->key, -1, SQLITE_STATIC)) ||
            (rc = sqlite3_bind_text(stmt, 2, entry->rev, -1, SQLITE_STATIC)) ||
            (rc = sqlite3_bind_text(stmt, 3, state.rules, -1, SQLITE_STATIC)) ||
            (rc = sqlite3_bind_int(stmt, 4, state.mode))) break;
        if (writing) {
            /* The numeric PV is session-local. Keep only the opaque payload. */
            rc = sqlite3_bind_blob(stmt, 5, record->bytes + 4, PJD_EXT_STRIDE - 4, SQLITE_TRANSIENT);
            if (rc) break;
        }
        rc = sqlite3_step(stmt);
        if (!writing && rc == SQLITE_ROW) {
            const void *payload = sqlite3_column_blob(stmt, 0);
            if (!payload || sqlite3_column_bytes(stmt, 0) != PJD_EXT_STRIDE - 4) {
                rc = SQLITE_CORRUPT;
                break;
            }
            memcpy(record->bytes, &entry->id, 4);
            memcpy(record->bytes + 4, payload, PJD_EXT_STRIDE - 4);
            rc = sqlite3_step(stmt);
        }
        if (rc != SQLITE_DONE) break;
        rc = sqlite3_reset(stmt);
    }
    sqlite3_finalize(stmt);
    if (!rc) rc = sqlite3_exec(state.db, "COMMIT", NULL, NULL, NULL);
    if (rc) sqlite3_exec(state.db, "ROLLBACK", NULL, NULL, NULL);
    return rc;
}

/* Redirect only the getter's visibility read; leave the record unchanged. */
static void chart_read(uint64_t *regs) {
    static const uint8_t visible[0x120] = {[0x11d] = 1};
    if (state.mode != 0) return;
    uintptr_t delta = regs[0] - (uintptr_t)state.pool;
    size_t slot = delta / PJD_EXT_STRIDE;
    unsigned mask = 0;
    if (state.extra_masks && slot && slot <= state.count &&
        id_at(&state.pool[slot]) == state.catalog[slot-1].id) {
        mask = state.extra_masks[slot-1];
    } else if (state.native_masks) {
        delta = regs[0] - state.table;
        slot = delta / PJD_EXT_STRIDE;
        if (slot >= PJD_EXT_SLOTS) return;
        int32_t id = id_at((void *)(state.table + slot * PJD_EXT_STRIDE));
        if (id < 0 || (size_t)id >= state.native_count) return;
        mask = state.native_masks[id];
    }
    if (!mask) return;
    unsigned off = delta % PJD_EXT_STRIDE;
    if ((off == 0x364 && (mask & 1)) || (off == 0x904 && (mask & 2)))
        regs[0] = (uintptr_t)visible;
}

static const char *route(uint64_t *regs, int event) {
    if (!state.count && event != CHART_READ) return NULL;
    static const uint8_t destinations[] = {0, 1, 19, 1, 28, 26, 27, 20, 19, 21, 20, 21};
    const uintptr_t last = state.table + (PJD_EXT_SLOTS - 1) * PJD_EXT_STRIDE;
    if (event > 0 && event < LOAD) {
        unsigned dest = destinations[event];
        unsigned pv_reg = (event == 2 || event == 7 || event == 8);
        uint32_t pv = (uint32_t)regs[pv_reg];
        size_t slot = pv <= INT32_MAX ? find_pv((int32_t)pv) : 0;
        if (!slot) return NULL;
        uintptr_t original = regs[dest];
        if (original < state.table || original > last || (original - state.table) % PJD_EXT_STRIDE ||
            id_at((void *)original) != -1) return "extension: unexpected allocation slot";
        Record *extra = &state.pool[slot];
        if (id_at(extra) == -1) {
            /* Copy the actual initialized blank, including nonzero defaults.
             * The original STR and BL perform the ID write and tree insertion. */
            memcpy(extra, (void *)original, sizeof *extra);
        } else if (id_at(extra) != (int32_t)pv) return "extension: stale record";
        regs[dest] = (uintptr_t)extra;
    } else if (event == LOAD) {
        uintptr_t p = regs[20];
        if (regs[26] != PJD_EXT_STRIDE) return "extension: load stride";
        if (p >= state.table && p <= last && (p - state.table) % PJD_EXT_STRIDE == 0) {
            size_t index = (p - state.table) / PJD_EXT_STRIDE;
            if (regs[25] != PJD_EXT_SLOTS - index) return "extension: load count";
            if (index == 0) {
                int blank = 0;
                for (size_t i = 0; i < PJD_EXT_SLOTS; ++i) {
                    int32_t id = id_at((void *)(p + i * PJD_EXT_STRIDE));
                    if (find_pv(id)) return "extension: PV already in base save";
                    if (id == -1) blank = 1;
                }
                /* A full legacy array never reaches the STR gates on a miss.
                 * Refuse it before any tree insertion, even on an unbounded scan. */
                if (!blank) return "extension: full legacy save is unsupported";
            }
        } else {
            uintptr_t pool = (uintptr_t)state.pool;
            if (p <= pool || p > (uintptr_t)&state.pool[state.count] ||
                (p - pool) % PJD_EXT_STRIDE) return "extension: load outside record arrays";
            size_t slot = (p - pool) / PJD_EXT_STRIDE;
            if (regs[25] != state.count + 1 - slot) return "extension: extra load count";
            int32_t id = id_at(&state.pool[slot]);
            if (id != -1 && id != state.catalog[slot - 1].id) return "extension: load identity";
        }
    } else if (event == STEP) {
        if (regs[20] == last) {
            if (regs[25] != 1 || regs[26] != PJD_EXT_STRIDE) return "extension: unexpected load tail";
            /* Replay SUBS and ADD in the guest. They advance to pool[1].
             * No change to the original save length, tree ABI or allocator. */
            regs[20] = (uintptr_t)state.pool;
            regs[25] = state.count + 1;
        } else if (regs[20] == (uintptr_t)&state.pool[state.count]) {
            if (regs[25] != 1 || regs[26] != PJD_EXT_STRIDE) return "extension: unexpected extra tail";
            regs[20] = last; /* Original ADD leaves x20 one past the real array. */
        }
    } else if (event == WRITE_PRIMARY) {
        primary_written = regs[0] == 1;
        if (!primary_written) return "extension: primary write failed";
    } else if (event == COMMITTED) {
        if (!primary_written) return NULL;
        primary_written = 0;
        if ((uint32_t)regs[0]) return "extension: guest commit failed";
        if (transfer(1)) return "extension: side database transaction failed";
    } else if (event == CHART_READ) {
        chart_read(regs);
    } else return "extension: unknown gate";
    return NULL;
}

static void observe(uint64_t *regs, int event) {
    pthread_mutex_lock(&lock);
    const char *reason = route(regs, event);
    pthread_mutex_unlock(&lock);
    if (reason) {
        state.fatal(reason);
        abort(); /* Never resume a failing callback and overwrite a base slot. */
    }
}

void pjd_ext_close(void) {
    if (state.installed) gate_obs_set(PJD_EXT_GATE, NULL);
    if (state.db) sqlite3_close(state.db);
    if (state.catalog) {
        for (size_t i = 0; i < state.count; ++i) {
            free(state.catalog[i].key);
            free(state.catalog[i].rev);
        }
    }
    free(state.catalog);
    free(state.rules);
    free(state.pool);
    memset(&state, 0, sizeof state);
    primary_written = 0;
}

int pjd_ext_install(uintptr_t main_base, const char *db_path, const pjd_ext_song *songs,
                    size_t count, const char *rules, int mode, void (*fatal)(const char *)) {
    if (!main_base || main_base > UINTPTR_MAX - TABLE - PJD_EXT_SLOTS * PJD_EXT_STRIDE ||
        !db_path || !*db_path || (count != 0) != (songs != NULL) || count > INT32_MAX ||
        !rules || !*rules || mode < 0 || mode > 2 || !fatal || state.pool ||
        !gate_obs_present(PJD_EXT_GATE)) return SQLITE_MISUSE;
    state.count = count;
    state.catalog = calloc(count ? count : 1, sizeof(Entry));
    state.pool = calloc(count + 1, sizeof(Record));
    state.rules = copy_text(rules);
    state.table = main_base + TABLE;
    state.mode = mode;
    state.fatal = fatal;
    int rc = SQLITE_NOMEM;
    if (!state.catalog || !state.pool || !state.rules) goto fail;
    for (size_t i = 0; i < count; ++i) {
        const pjd_ext_song *item = &songs[i];
        rc = SQLITE_MISUSE;
        if (item->pv < 1 || !item->identity || !*item->identity ||
            !item->revision || !*item->revision) goto fail;
        for (size_t j = 0; j < i; ++j)
            if (item->pv == songs[j].pv || !strcmp(item->identity, songs[j].identity)) goto fail;
        Entry *entry = &state.catalog[i];
        entry->id = item->pv;
        entry->key = copy_text(item->identity);
        entry->rev = copy_text(item->revision);
        rc = SQLITE_NOMEM;
        if (!entry->key || !entry->rev) goto fail;
        memset(state.pool[i+1].bytes, 0xff, 4);
    }
    rc = sqlite3_open_v2(db_path, &state.db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE |
                         SQLITE_OPEN_FULLMUTEX, NULL);
    if (rc) goto fail;
    rc = sqlite3_exec(state.db,
        "CREATE TABLE IF NOT EXISTS extension_jp108("
        "song TEXT NOT NULL, revision TEXT NOT NULL, rules TEXT NOT NULL, mode INTEGER NOT NULL,"
        "data BLOB NOT NULL CHECK(typeof(data)='blob' AND length(data)=4592),"
        "PRIMARY KEY(song,revision,rules,mode)) WITHOUT ROWID", NULL, NULL, NULL);
    if (!rc) rc = transfer(0);
    if (!rc) {
        gate_obs_set(PJD_EXT_GATE, observe);
        state.installed = 1;
        return SQLITE_OK;
    }
fail:
    pjd_ext_close();
    return rc;
}

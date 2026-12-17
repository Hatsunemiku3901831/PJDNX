#include "scores.h"
#include <string.h>
#include <stdio.h>
static const char *schema =
    "CREATE TABLE scores(song TEXT NOT NULL,difficulty TEXT NOT NULL,edition TEXT NOT NULL,revision TEXT "
    "NOT NULL,rules TEXT NOT NULL,mode INTEGER NOT NULL CHECK(mode BETWEEN 0 AND 2),score INTEGER NOT "
    "NULL,recorded_ms INTEGER NOT NULL,PRIMARY KEY(song,difficulty,edition,revision,rules,mode))";
static int schema_ok(sqlite3 *db) {
    sqlite3_stmt *s = 0;
    int rc = sqlite3_prepare_v2(db, "SELECT sql FROM sqlite_master WHERE type='table' AND name='scores' "
                                "AND NOT EXISTS(SELECT 1 FROM sqlite_master WHERE name NOT GLOB 'sqlite_*' AND name!='scores')",
                                -1, &s, 0);
    if (rc == SQLITE_OK) {
        int step = sqlite3_step(s);
        const unsigned char *sql = step == SQLITE_ROW ? sqlite3_column_text(s, 0) : 0;
        rc = sql && strcmp((const char *)sql, schema) == 0 ? SQLITE_OK : SQLITE_SCHEMA;
    }
    sqlite3_finalize(s);
    return rc;
}
static int empty_db(sqlite3 *db) {
    sqlite3_stmt *s = 0;
    int rc = sqlite3_prepare_v2(db, "SELECT count(*) FROM sqlite_master WHERE name NOT GLOB 'sqlite_*'",
                                -1, &s, 0);
    if (rc == SQLITE_OK)
        rc = sqlite3_step(s) == SQLITE_ROW && sqlite3_column_int64(s, 0) == 0 ? SQLITE_OK : SQLITE_SCHEMA;
    sqlite3_finalize(s);
    return rc;
}
static int valid(const pjd_key *k) {
    return k && k->song && *k->song && k->difficulty && *k->difficulty && k->edition && *k->edition &&
           k->revision && *k->revision && k->rules && *k->rules && k->mode >= 0 && k->mode <= 2;
}
static int bindkey(sqlite3_stmt *s, const pjd_key *k) {
    const char *v[] = {k->song, k->difficulty, k->edition, k->revision, k->rules};
    int rc = SQLITE_OK;
    for (int i = 0; i < 5 && rc == SQLITE_OK; i++)
        rc = sqlite3_bind_text(s, i + 1, v[i], -1, SQLITE_TRANSIENT);
    return rc == SQLITE_OK ? sqlite3_bind_int(s, 6, k->mode) : rc;
}
int pjd_open(const char *path, sqlite3 **out) {
    if (!path || !*path || !out)
        return SQLITE_MISUSE;
    *out = 0;
    sqlite3 *db = 0;
    int rc = sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, 0);
    if (rc != SQLITE_OK) {
        sqlite3_close(db);
        return rc;
    }
    sqlite3_stmt *s = 0;
    int ver = -1;
    rc = sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &s, 0);
    if (rc == SQLITE_OK && sqlite3_step(s) == SQLITE_ROW)
        ver = sqlite3_column_int(s, 0);
    else if (rc == SQLITE_OK)
        rc = SQLITE_ERROR;
    sqlite3_finalize(s);
    if (rc == SQLITE_OK && ver == 1)
        rc = schema_ok(db);
    else if (rc == SQLITE_OK && ver == 0) {
        rc = sqlite3_exec(db, "BEGIN IMMEDIATE", 0, 0, 0);
        if (rc == SQLITE_OK)
            rc = empty_db(db);
        if (rc == SQLITE_OK)
            rc = sqlite3_exec(db, schema, 0, 0, 0);
        if (rc == SQLITE_OK)
            rc = sqlite3_exec(db, "PRAGMA user_version=1; COMMIT", 0, 0, 0);
    } else if (rc == SQLITE_OK)
        rc = SQLITE_SCHEMA;
    if (rc != SQLITE_OK) {
        sqlite3_exec(db, "ROLLBACK", 0, 0, 0);
        sqlite3_close(db);
        return rc;
    }
    *out = db;
    return SQLITE_OK;
}
int pjd_put(sqlite3 *db, const pjd_key *k, const pjd_score *v) {
    if (!db || !valid(k) || !v || v->score < 0 || v->recorded_ms < 0)
        return SQLITE_MISUSE;
    sqlite3_stmt *s = 0;
    int rc = sqlite3_prepare_v2(db,
                                "INSERT INTO scores VALUES(?,?,?,?,?,?,?,?) ON "
                                "CONFLICT(song,difficulty,edition,revision,rules,mode) DO UPDATE SET "
                                "score=excluded.score,recorded_ms=excluded.recorded_ms",
                                -1, &s, 0);
    if (rc == SQLITE_OK)
        rc = bindkey(s, k);
    if (rc == SQLITE_OK)
        rc = sqlite3_bind_int64(s, 7, v->score);
    if (rc == SQLITE_OK)
        rc = sqlite3_bind_int64(s, 8, v->recorded_ms);
    if (rc == SQLITE_OK) {
        rc = sqlite3_step(s);
        if (rc == SQLITE_DONE)
            rc = SQLITE_OK;
    }
    sqlite3_finalize(s);
    return rc;
}
int pjd_get(sqlite3 *db, const pjd_key *k, pjd_score *v) {
    if (!db || !valid(k) || !v)
        return SQLITE_MISUSE;
    sqlite3_stmt *s = 0;
    int rc = sqlite3_prepare_v2(db,
                                "SELECT score,recorded_ms FROM scores WHERE song=? AND difficulty=? AND "
                                "edition=? AND revision=? AND rules=? AND mode=?",
                                -1, &s, 0);
    if (rc == SQLITE_OK)
        rc = bindkey(s, k);
    if (rc == SQLITE_OK) {
        rc = sqlite3_step(s);
        if (rc == SQLITE_ROW) {
            v->score = sqlite3_column_int64(s, 0);
            v->recorded_ms = sqlite3_column_int64(s, 1);
            rc = SQLITE_OK;
        } else if (rc == SQLITE_DONE)
            rc = SQLITE_NOTFOUND;
    }
    sqlite3_finalize(s);
    return rc;
}
static int copydb(sqlite3 *dst, sqlite3 *src) {
    sqlite3_backup *b = sqlite3_backup_init(dst, "main", src, "main");
    if (!b)
        return sqlite3_errcode(dst);
    int rc = sqlite3_backup_step(b, -1);
    int end = sqlite3_backup_finish(b);
    return rc == SQLITE_DONE ? end : rc;
}
int pjd_backup(sqlite3 *db, const char *path) {
    if (!db || !path || !*path)
        return SQLITE_MISUSE;
    if (!sqlite3_get_autocommit(db))
        return SQLITE_BUSY;
    // Reserve a new name before SQLite opens it. An existing backup is never replaced.
    FILE *f = fopen(path, "wbx");
    if (!f)
        return SQLITE_CANTOPEN;
    if (fclose(f) != 0) {
        remove(path);
        return SQLITE_IOERR;
    }
    sqlite3 *d = 0;
    int rc = sqlite3_open_v2(path, &d, SQLITE_OPEN_READWRITE, 0);
    if (rc == SQLITE_OK)
        rc = copydb(d, db);
    if (d)
        sqlite3_close(d);
    if (rc != SQLITE_OK)
        remove(path);
    return rc;
}
int pjd_restore(sqlite3 *db, const char *path) {
    if (!db || !path || !*path)
        return SQLITE_MISUSE;
    if (!sqlite3_get_autocommit(db))
        return SQLITE_BUSY;
    sqlite3 *s = 0;
    int rc = sqlite3_open_v2(path, &s, SQLITE_OPEN_READONLY, 0);
    sqlite3_stmt *q = 0;
    // Keep the same read snapshot through integrity checks and the atomic SQLite copy.
    if (rc == SQLITE_OK)
        rc = sqlite3_exec(s, "BEGIN", 0, 0, 0);
    if (rc == SQLITE_OK)
        rc = sqlite3_prepare_v2(s, "PRAGMA integrity_check", -1, &q, 0);
    if (rc == SQLITE_OK) {
        int step = sqlite3_step(q);
        const unsigned char *t = step == SQLITE_ROW ? sqlite3_column_text(q, 0) : 0;
        rc = t && !strcmp((const char *)t, "ok") ? SQLITE_OK : SQLITE_CORRUPT;
    }
    sqlite3_finalize(q);
    q = 0;
    if (rc == SQLITE_OK)
        rc = sqlite3_prepare_v2(s, "PRAGMA user_version", -1, &q, 0);
    if (rc == SQLITE_OK)
        rc = (sqlite3_step(q) == SQLITE_ROW && sqlite3_column_int(q, 0) == 1) ? SQLITE_OK : SQLITE_SCHEMA;
    sqlite3_finalize(q);
    if (rc == SQLITE_OK)
        rc = schema_ok(s);
    if (rc == SQLITE_OK)
        rc = copydb(db, s);
    if (s) {
        sqlite3_exec(s, "ROLLBACK", 0, 0, 0);
        sqlite3_close(s);
    }
    return rc;
}

#include "../../features/song-limit/scores/scores.h"
#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
int main(void) {
    const char *dir = getenv("PJD_SCORE_TEST_DIR");
    assert(dir && *dir);
    char path[1024], bak[1024], bad[1024];
    assert(snprintf(path, sizeof(path), "%s/test.db", dir) > 0);
    assert(snprintf(bak, sizeof(bak), "%s/backup.db", dir) > 0);
    assert(snprintf(bad, sizeof(bad), "%s/bad.db", dir) > 0);
    sqlite3 *db = 0;
    assert(pjd_open(path, &db) == SQLITE_OK);
    pjd_key k = {"", "hard", "normal", "r1", "rules1", 0};
    pjd_score v = {0, 123}, got;
    char id[32];
    assert(sqlite3_exec(db, "BEGIN", 0, 0, 0) == SQLITE_OK);
    for (int i = 0; i < 350; i++) {
        snprintf(id, sizeof(id), "fixture:%d", i);
        k.song = id;
        v.score = i;
        assert(pjd_put(db, &k, &v) == SQLITE_OK);
    }
    assert(sqlite3_exec(db, "COMMIT", 0, 0, 0) == SQLITE_OK);
    for (int i = 349; i >= 0; i--) {
        snprintf(id, sizeof(id), "fixture:%d", i);
        k.song = id;
        assert(pjd_get(db, &k, &got) == SQLITE_OK && got.score == i);
    }
    k.song = "fixture:1";
    k.mode = 1;
    v.score = 900;
    assert(pjd_put(db, &k, &v) == SQLITE_OK);
    k.mode = 2;
    v.score = 901;
    assert(pjd_put(db, &k, &v) == SQLITE_OK);
    k.mode = 0;
    assert(pjd_get(db, &k, &got) == SQLITE_OK && got.score == 1);
    k.revision = "r2";
    assert(pjd_get(db, &k, &got) == SQLITE_NOTFOUND);
    k.revision = "r1";
    assert(sqlite3_exec(db, "BEGIN", 0, 0, 0) == SQLITE_OK);
    v.score = 777;
    assert(pjd_put(db, &k, &v) == SQLITE_OK);
    v.score = -1;
    assert(pjd_put(db, &k, &v) == SQLITE_MISUSE);
    assert(sqlite3_exec(db, "ROLLBACK", 0, 0, 0) == SQLITE_OK);
    assert(pjd_get(db, &k, &got) == SQLITE_OK && got.score == 1);
    assert(pjd_backup(db, bak) == SQLITE_OK);
    assert(pjd_backup(db, bak) == SQLITE_CANTOPEN);
    assert(sqlite3_exec(db, "BEGIN", 0, 0, 0) == SQLITE_OK);
    assert(pjd_backup(db, bad) == SQLITE_BUSY);
    assert(pjd_restore(db, bak) == SQLITE_BUSY);
    assert(sqlite3_exec(db, "ROLLBACK", 0, 0, 0) == SQLITE_OK);
    sqlite3 *other = 0;
    assert(sqlite3_open(bad, &other) == SQLITE_OK);
    assert(sqlite3_exec(other, "CREATE TABLE scores(x); PRAGMA user_version=1", 0, 0, 0) == SQLITE_OK);
    sqlite3_close(other);
    other = 0;
    assert(pjd_open(bad, &other) == SQLITE_SCHEMA && !other);
    assert(pjd_restore(db, bad) == SQLITE_SCHEMA);
    assert(pjd_get(db, &k, &got) == SQLITE_OK && got.score == 1);
    remove(bad);
    v.score = 42;
    assert(pjd_put(db, &k, &v) == SQLITE_OK);
    assert(pjd_restore(db, bak) == SQLITE_OK);
    sqlite3_close(db);
    assert(pjd_open(path, &db) == SQLITE_OK);
    assert(pjd_get(db, &k, &got) == SQLITE_OK && got.score == 1);
    k.mode = 1;
    assert(pjd_get(db, &k, &got) == SQLITE_OK && got.score == 900);
    sqlite3_close(db);
    remove(path);
    remove(bak);
    puts("scores fixtures passed");
    return 0;
}

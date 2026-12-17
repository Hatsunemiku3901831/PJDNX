#ifndef PJD_SCORES_H
#define PJD_SCORES_H
#include <stdint.h>
#include <sqlite3.h>
typedef struct {
    const char *song, *difficulty, *edition, *revision, *rules;
    int mode;
} pjd_key;
typedef struct {
    int64_t score, recorded_ms;
} pjd_score;
int pjd_open(const char *, sqlite3 **);
int pjd_put(sqlite3 *, const pjd_key *, const pjd_score *);
int pjd_get(sqlite3 *, const pjd_key *, pjd_score *);
int pjd_backup(sqlite3 *, const char *);
int pjd_restore(sqlite3 *, const char *);
#endif

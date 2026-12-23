#ifndef PJD_EDEN_H
#define PJD_EDEN_H

#include "extension.h"
#include "lyrics.h"

/* One immutable, standard-mode session. Zero-initialize before first use.
   Only start and stop while all guest threads are stopped. */
typedef struct {
    pjd_lyric_runtime lyrics;
    int attached;
} pjd_eden_session;

#ifdef __cplusplus
extern "C" {
#endif

int pjd_eden_start(pjd_eden_session *session, uintptr_t table, const char *database,
                   const pjd_ext_song *songs, size_t count, const char *score_rules,
                   void (*fatal)(const char *));
void pjd_eden_stop(pjd_eden_session *session);
#ifdef __cplusplus
}
#endif
#endif

#include "eden.h"
#include "observer.h"
#include <sqlite3.h>
#include <string.h>

/* Match the two independent observer IDs in the fixed ARM64 profile. */
extern int gate_obs_present(int id);

int pjd_eden_start(pjd_eden_session *session, uintptr_t table, const char *database,
                   const pjd_ext_song *songs, size_t count, const char *score_rules,
                   void (*fatal)(const char *)) {
    if (!session || session->attached || !gate_obs_present(PJD_EXT_GATE) ||
        !gate_obs_present(PJD_LYRIC_GATE)) return SQLITE_MISUSE;
    memset(&session->lyrics, 0, sizeof session->lyrics);
    if (pjd_lyric_observer_install(&session->lyrics, fatal)) return SQLITE_MISUSE;
    int rc = pjd_ext_install(table, database, songs, count, score_rules, 0, fatal);
    if (rc) {
        pjd_lyric_observer_close();
        return rc;
    }
    session->attached = 1;
    return SQLITE_OK;
}

void pjd_eden_stop(pjd_eden_session *session) {
    if (!session || !session->attached) return;
    pjd_ext_close();
    pjd_lyric_observer_close();
    memset(session, 0, sizeof *session);
}

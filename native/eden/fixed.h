#ifndef PJD_EDEN_FIXED_H
#define PJD_EDEN_FIXED_H

#include <string.h>
#include "eden.h"
#include "pjd_eden_catalog.h"
#if PJD_DEVMODS
#include "PJDRoster.h"

/* Installation returns a session error, not the offending catalog index. */
static size_t pjd_roster_conflict_line(const pjd_roster *roster, size_t first) {
    const pjd_ext_song *songs = roster->songs;
    for (size_t i = first; i < roster->count; ++i)
        for (size_t j = 0; j < i; ++j)
            if (songs[i].pv == songs[j].pv || !strcmp(songs[i].identity, songs[j].identity))
                return i - first + 1;
    return 0;
}
#endif

/* Include in the one translation unit that starts the fixed session. Supply the
 * measured full main build ID (32 bytes) and both file digests as lower-case hex.
 * A mismatch fails before either callback is registered or the database opened. */
static inline int pjd_eden_start_fixed(pjd_eden_session *session, uintptr_t base,
                                       const char *database, const char *build,
                                       const char *manifest, const char *object,
#if PJD_DEVMODS
                                       size_t *attached,
#endif
                                       void (*fatal)(const char *)) {
    if (!build || !manifest || !object || strcmp(build, PJD_EDEN_MAIN_BUILD) ||
        strcmp(manifest, PJD_EDEN_MANIFEST_SHA256) || strcmp(object, PJD_EDEN_OBJECT_SHA256))
        return -1;
#if PJD_DEVMODS
    *attached = sizeof pjd_eden_extra / sizeof pjd_eden_extra[0];
    const char *layer = getenv("PJD_DEVICE_LAYER");
    if (layer && *layer) {
        pjd_roster roster;
        int line = pjd_read_roster(layer, pjd_eden_extra, pjd_extra_masks, *attached, &roster);
        if (line) die("PJDIOS: device roster.tsv line %d: read failed", line);
        int rc = pjd_eden_start(session, base + PJD_EDEN_RECORD_TABLE, database,
                                roster.count ? roster.songs : NULL, roster.count,
                                PJD_EDEN_SCORE_RULES, fatal);
        if (rc) die("PJDIOS: device roster.tsv line %zu: session rejected (%d)",
                    pjd_roster_conflict_line(&roster, *attached), rc);
        pjd_ext_chart_masks(roster.masks, pjd_native_masks, sizeof pjd_native_masks);
        *attached = roster.count;
        return 0;
    }
#endif
    int rc = pjd_eden_start(session, base + PJD_EDEN_RECORD_TABLE, database,
                            sizeof pjd_eden_extra ? pjd_eden_extra : NULL,
                            sizeof pjd_eden_extra / sizeof pjd_eden_extra[0],
                            PJD_EDEN_SCORE_RULES, fatal);
#ifdef PJD_CHART_MASKS
    _Static_assert(sizeof pjd_extra_masks == sizeof pjd_eden_extra / sizeof pjd_eden_extra[0],
                   "chart eligibility must use the entire fixed roster");
    if (!rc) pjd_ext_chart_masks(pjd_extra_masks, pjd_native_masks, sizeof pjd_native_masks);
#endif
    return rc;
}

#endif

#ifndef PJD_EDEN_FIXED_H
#define PJD_EDEN_FIXED_H

#include <string.h>
#include "eden.h"
#include "pjd_eden_catalog.h"

/* Include in the one translation unit that starts the fixed session. Supply the
 * measured full main build ID (32 bytes) and both file digests as lower-case hex.
 * A mismatch fails before either callback is registered or the database opened. */
static inline int pjd_eden_start_fixed(pjd_eden_session *session, uintptr_t base,
                                       const char *database, const char *build,
                                       const char *manifest, const char *object,
                                       void (*fatal)(const char *)) {
    if (!build || !manifest || !object || strcmp(build, PJD_EDEN_MAIN_BUILD) ||
        strcmp(manifest, PJD_EDEN_MANIFEST_SHA256) || strcmp(object, PJD_EDEN_OBJECT_SHA256))
        return -1;
    int rc = pjd_eden_start(session, base, database, sizeof pjd_eden_extra ? pjd_eden_extra : NULL,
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

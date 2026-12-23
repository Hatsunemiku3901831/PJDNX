/* Included by the Apple JP host after dm.h, for the combined build only. */
#include "fixed.h"
#include <stdlib.h>
#if PJD_DEVMODS
#include "PJDNames.h"
#endif

static void pjd_eden_fatal(const char *message) {
    die("PJDIOS: %s", message);
}

static void pjd_attach_ensemble(void) {
    static pjd_eden_session session;
    const char *build = getenv("PJD_MAIN_BUILD");
    const char *manifest = getenv("PJD_MANIFEST");
    const char *object = getenv("PJD_OBJECT");
    uintptr_t base = 0;
    for (int i = 0; i < g_nmod; ++i) {
        if (strcmp(g_mod[i].name, "main")) continue;
        if (base) die("PJDIOS: duplicate main");
        base = (uintptr_t)g_mod[i].base;
    }
    if (!base || !build || strncmp(build, dm_main_build(), 32))
        die("PJDIOS: unexpected loaded main");
#if PJD_DEVMODS
    size_t attached;
    int rc = pjd_eden_start_fixed(&session, base, getenv("PJD_EXTENSION_DB"), build,
                                  manifest, object, &attached, pjd_eden_fatal);
#else
    int rc = pjd_eden_start_fixed(&session, base, getenv("PJD_EXTENSION_DB"), build,
                                  manifest, object, pjd_eden_fatal);
#endif
    if (rc) die("PJDIOS: fixed session rejected (%d)", rc);
#if PJD_DEVMODS
    LOG("PJDIOS: attached %zu songs, score gate 18, lyric gate 17, standard mode", attached);
    const char *costumes = getenv("PJD_DEVICE_COSTUMES");
    if (costumes) {
        size_t names;
        int line = pjd_read_names(costumes, &names);
        if (line) die("PJDIOS: device names.tsv line %d: read failed", line);
        gate_obs_set(PJD_NAME_GATE, pjd_name_gate);
        LOG("PJDIOS: %zu imported names", names);
    }
#else
    LOG("PJDIOS: attached %zu songs, score gate 18, lyric gate 17, standard mode",
        sizeof pjd_eden_extra / sizeof pjd_eden_extra[0]);
#endif
}

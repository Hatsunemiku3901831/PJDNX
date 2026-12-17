/* Included by the JP score experiment only, after dm.h. */
#include "PJDRegistration.h"

static void pjd_stop(const char *message) {
    die("%s", message);
}

static void pjd_attach_records(void) {
    const char *path = getenv("PJD_EXTENSION_DB");
    if (!path || !*path || !gate_obs_present(PJD_EXT_GATE) ||
        strcmp(dm_main_build(), "e2c90615267660a5a9d164454fdc99ca"))
        die("PJDIOS: incompatible score experiment or no application storage");
    uintptr_t main_base = 0;
    for (int i = 0; i < g_nmod; i++) {
        if (!strcmp(g_mod[i].name, "main")) {
            if (main_base) die("PJDIOS: duplicate main module");
            main_base = (uintptr_t)g_mod[i].base;
        }
    }
    const size_t count = sizeof pjd_songs / sizeof pjd_songs[0];
    int rc = pjd_ext_install(main_base, path, pjd_songs, count, PJD_RULE_SHA, 0, pjd_stop);
    if (rc) die("PJDIOS: could not initialize the separate score store (%d)", rc);
    LOG("PJDIOS: attached %zu experimental JP score records for user 1", count);
}

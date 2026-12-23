#ifndef PJDIOS_EXTENSION_H
#define PJDIOS_EXTENSION_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { PJD_EXT_GATE = 18, PJD_EXT_STRIDE = 0x11f4, PJD_EXT_SLOTS = 300 };
typedef struct {
    int32_t pv;
    const char *identity;
    const char *revision;
} pjd_ext_song;

/* Call after load_modules and before the guest starts. Return is SQLITE_OK (0)
 * or a nonzero error. Supply the absolute address of the game's record table, a
 * private, per-user database path and a callback that stops the session. Only one
 * mode and ruleset per guest lifetime. */
int pjd_ext_install(uintptr_t table, const char *db_path, const pjd_ext_song *songs,
                    size_t count, const char *rules, int mode, void (*fatal)(const char *));
/* Before guest entry, bind catalog-indexed extra and PV-indexed native masks.
 * Bits 1 and 2 enable EX and EX EXTRA respectively. Arrays live for the session. */
void pjd_ext_chart_masks(const uint8_t *extra, const uint8_t *native, size_t native_count);
void pjd_ext_close(void); /* Only after all guest threads have stopped. */

#ifdef __cplusplus
}
#endif
#endif

#ifndef PJD_LYRIC_OBSERVER_H
#define PJD_LYRIC_OBSERVER_H
#include "lyrics.h"
enum { PJD_LYRIC_GATE=17, PJD_LYRIC_BUFFER_OFFSET=0x2cef0 };
/* Experimental OBS protocol. Register only after version verification.
   Caller owns runtime and must serialize all gate calls and renderer access. */
int pjd_lyric_observer_install(pjd_lyric_runtime *runtime,void (*fatal)(const char *));
void pjd_lyric_observer_close(void);
#endif

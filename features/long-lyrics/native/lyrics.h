#ifndef PJD_LYRIC_RUNTIME_H
#define PJD_LYRIC_RUNTIME_H
#include <stddef.h>
#include <stdint.h>
enum { PJD_LYRIC_NATIVE_BYTES=76, PJD_LYRIC_MAX_BYTES=255, PJD_LYRIC_OBJECTS=32 };
enum { PJD_LYRIC_ERROR=-1, PJD_LYRIC_SHORT=0, PJD_LYRIC_LONG=1 };
typedef struct {
    uintptr_t owner;
    const char *native;
    size_t length;
    int occupied,pending,visible;
    char expected[PJD_LYRIC_MAX_BYTES+1];
    char staging[PJD_LYRIC_MAX_BYTES+1];
    char display[PJD_LYRIC_MAX_BYTES+1];
} pjd_lyric_object;
typedef struct { pjd_lyric_object objects[PJD_LYRIC_OBJECTS]; } pjd_lyric_runtime;
/* Zero-initialize the runtime before use. Caller serializes operations and keeps context and returned pointers alive.
   src must be accessible through src[length], including the NUL. A failure
   must stop the event rather than falling back to truncated native copying. */
int pjd_lyric_prepare(pjd_lyric_runtime *,uintptr_t owner,const char *native,
                      const char *src,size_t length,char **destination,size_t *capacity);
/* Invoke only after the original copy returns; length is its full source length. */
int pjd_lyric_publish(pjd_lyric_runtime *,uintptr_t owner,const char *destination,size_t length);
/* NULL means keep the guest's native display pointer. */
const char *pjd_lyric_display(pjd_lyric_runtime *,uintptr_t owner,const char *native);
void pjd_lyric_clear(pjd_lyric_runtime *,uintptr_t owner);
void pjd_lyric_release(pjd_lyric_runtime *,uintptr_t owner);
#endif


#include "Vorbis.h"

// The host already links the push API and these six shared entry points.
#define STB_VORBIS_NO_PUSHDATA_API
#define STB_VORBIS_NO_STDIO
#define STB_VORBIS_NO_INTEGER_CONVERSION
#define stb_vorbis_get_info pjd_vorbis_get_info
#define stb_vorbis_get_comment pjd_vorbis_get_comment
#define stb_vorbis_get_error pjd_vorbis_get_error
#define stb_vorbis_close pjd_vorbis_close
#define stb_vorbis_get_sample_offset pjd_vorbis_get_sample_offset
#define stb_vorbis_get_file_offset pjd_vorbis_get_file_offset
#include "stb_vorbis.c"

int64_t pjd_vorbis_samples(const uint8_t *bytes, int size, int *error) {
    stb_vorbis *decoder = stb_vorbis_open_memory(bytes, size, error, NULL);
    if (!decoder) return 0;
    int64_t total = 0;
    int samples;
    do {
        samples = stb_vorbis_get_frame_float(decoder, NULL, NULL);
        total += samples;
        *error = stb_vorbis_get_error(decoder);
    } while (samples && !*error);
    stb_vorbis_close(decoder);
    return total;
}

uint32_t pjd_ogg_crc(const uint8_t *page, int size) {
    crc32_init();
    uint32_t crc = 0;
    for (int i = 0; i < size; ++i)
        crc = crc32_update(crc, i >= 22 && i < 26 ? 0 : page[i]);
    return crc;
}

// Included by the Apple host only for the verified JP 1.0.8 Simplified Chinese deployment.
#include <CommonCrypto/CommonDigest.h>

static void pjd_font_upload(id encoder, id<MTLTexture> tex, const void *bytes) {
    static const char *const known[] = {
        "b8ef11e3b719e5e2046f59cf0cd089505983b790370cdecadf8a980f735be1ad",
        "71f1dd91b7d5d58a5ca36cdf89f16d696bf81484f9666ee2162a77bfb638f7c3",
        "e98e6555b1f65f64c44e22e124b2716a66a1676c8e51d5e80204b1068e3fff74",
        "65760b7eaaec4ed731cb8301cd9ec96e74fd53a3830e1bafccb9a48ea92ec88b"
    };
    static const uint16_t cells[][4] = {
        /* PJD_FONT_CELLS */
    };
    static id<MTLTexture> atlas[4];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    char hex[65];
    CC_SHA256(bytes, 4096 * 4096, hash);
    for (unsigned i = 0; i < sizeof hash; i++) snprintf(hex + 2*i, 3, "%02x", hash[i]);
    int slot = 0;
    while (slot < 4 && strcmp(hex, known[slot])) slot++;
    if (slot == 4) {
        MLOG("[PJD font] skipped unrelated BC3 texture %s", hex);
        return;
    }
    atlas[slot] = tex;
    int weight = slot & 1;
    id<MTLTexture> dst = atlas[weight], src = atlas[weight + 2];
    if (!src || !dst) return;
#if PJD_DEVMODS
    const char *layer = getenv("PJD_DEVICE_LAYER");
    if (layer && *layer && !pjd_layer_font) {
        static pjd_font_table table;
        int line = pjd_read_font(layer, &table);
        if (line) MDIE("PJD font: device tables/font.tsv line %d", line);
        pjd_layer_font = &table;
    }
    const uint16_t (*active)[4] = pjd_layer_font ? pjd_layer_font->cells : cells;
    size_t count = pjd_layer_font ? pjd_layer_font->cell_count : sizeof cells / sizeof cells[0];
    for (unsigned i = 0; i < count; i++) {
        const uint16_t *p = active[i];
#else
    for (unsigned i = 0; i < sizeof cells / sizeof cells[0]; i++) {
        const uint16_t *p = cells[i];
#endif
        enc_b_copy_texture(encoder, src, 0, 0, MTLOriginMake(p[0],p[1],0), MTLSizeMake(40,40,1),
                           dst, 0, 0, MTLOriginMake(p[2],p[3],0));
    }
#if PJD_DEVMODS
    MLOG("[PJD font] weight %d added %zu glyphs", weight, count);
#else
    MLOG("[PJD font] weight %d added %zu glyphs", weight, sizeof cells / sizeof cells[0]);
#endif
}

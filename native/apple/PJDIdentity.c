/* Reconstruct the build object's hash from the 15 sections linked into this app.
 * Called at boot before load_modules maps and relocates any guest data. */
#include <CommonCrypto/CommonDigest.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <stdbool.h>
#include <stdlib.h>
#include "PJDObject.h"

static void hex32(const unsigned char *bytes, char text[65]) {
    const char alphabet[] = "0123456789abcdef";
    for (int i = 0; i < 32; ++i) {
        text[i*2] = alphabet[bytes[i] >> 4];
        text[i*2+1] = alphabet[bytes[i] & 15];
    }
    text[64] = 0;
}

bool pjd_measure_ensemble(const char *manifest) {
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    CC_SHA256_Update(&ctx, pjd_prefix, sizeof pjd_prefix);
    for (size_t i = 0; i < sizeof pjd_parts / sizeof pjd_parts[0]; ++i) {
        unsigned long size = 0;
        const unsigned char *p = getsectiondata(&_mh_execute_header, pjd_parts[i].segment,
                                                 pjd_parts[i].section, &size);
        if (!p || size != pjd_parts[i].length) return false;
        CC_SHA256_Update(&ctx, p, (CC_LONG)size);
    }
    CC_SHA256_Update(&ctx, pjd_suffix, sizeof pjd_suffix);
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(hash, &ctx);
    char object[65], build[65];
    hex32(hash, object);
    hex32(pjd_nso_build, build);
    return !setenv("PJD_OBJECT", object, 1) && !setenv("PJD_MAIN_BUILD", build, 1) &&
           !setenv("PJD_MANIFEST", manifest, 1);
}

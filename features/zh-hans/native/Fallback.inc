// Runtime-only additions for lyric code points absent from both loaded 36 px maps.
#include <CoreText/CoreText.h>
#if PJD_DEVMODS
#include "PJDFontTable.h"
static const pjd_font_table *pjd_layer_font;
#endif

static void pjd_extra_glyphs(id encoder, id<MTLTexture> dst, int weight) {
    static const UniChar points[] = { /* PJD_EXTRA */ };
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
#if PJD_DEVMODS
    const UniChar *active = pjd_layer_font ? pjd_layer_font->points : points;
    size_t count = pjd_layer_font ? pjd_layer_font->point_count : sizeof points / sizeof points[0];
    for (unsigned i = 0; i < count; i++) {
        UniChar ch = active[i];
#else
    for (unsigned i = 0; i < sizeof points / sizeof points[0]; i++) {
        UniChar ch = points[i];
#endif
        CFStringRef string = CFStringCreateWithCharacters(NULL, &ch, 1);
        CTFontRef base = CTFontCreateWithName(weight ? CFSTR("PingFangSC-Semibold") :
                                              CFSTR("PingFangSC-Regular"), 35, NULL);
        CTFontRef font = CTFontCreateForString(base, string, CFRangeMake(0, 1));
        CFRelease(base);
        CFRelease(string);
        CGGlyph glyph;
        if (!font || !CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1) || !glyph)
            MDIE("PJD font: missing system glyph U+%04X", ch);
        CGRect box = CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationHorizontal, &glyph, NULL, 1);
        uint8_t alpha[40 * 40] = {0};
        CGContextRef ctx = CGBitmapContextCreate(alpha, 40, 40, 8, 40, gray, (CGBitmapInfo)kCGImageAlphaNone);
        if (!ctx || CGRectIsEmpty(box)) MDIE("PJD font: empty glyph U+%04X", ch);
        CGContextSetGrayFillColor(ctx, 1, 1);
        CGFloat scale = MIN(1., 34. / MAX(box.size.width, box.size.height));
        CGContextTranslateCTM(ctx, 19, 19);
        CGContextScaleCTM(ctx, scale, scale);
        CGPoint point = CGPointMake(-CGRectGetMidX(box), -CGRectGetMidY(box));
        CTFontDrawGlyphs(font, &glyph, &point, 1, ctx);
        CGContextRelease(ctx);
        CFRelease(font);
        // BC3 alpha endpoints 255/0 and six interpolated values, white colour plane.
        id<MTLBuffer> buffer;
        size_t offset = arena_alloc(256 * 10, &buffer);
        unsigned ink = 0;
        for (int by = 0; by < 10; by++) for (int bx = 0; bx < 10; bx++) {
            uint64_t bits = 255;
            for (int k = 0; k < 16; k++) {
                unsigned a = alpha[(39 - by * 4 - k / 4) * 40 + bx * 4 + k % 4];
                ink += a;
                unsigned q = ((255 - a) * 7 + 127) / 255;
                bits |= (uint64_t)(q == 7 ? 1 : q ? q + 1 : 0) << (16 + 3*k);
            }
            uint8_t *block = (uint8_t *)buffer.contents + offset + 256*by + 16*bx;
            memcpy(block, &bits, 8);
            memset(block + 8, 255, 4);
            memset(block + 12, 0, 4);
        }
        if (!ink) MDIE("PJD font: blank glyph U+%04X", ch);
        enc_b_copy_buffer_texture(encoder, buffer, offset, 256, 0, MTLSizeMake(40,40,1), dst,
                                  0, 0, MTLOriginMake(i*76,1512,0));
        MLOG("[PJD font] weight %d U+%04X ink=%u", weight, ch, ink);
    }
    CGColorSpaceRelease(gray);
}

#include "CThumbnail.h"
#include <limits.h>
#include <string.h>

enum { WIDTH = 132, HEIGHT = 68 };
typedef struct { int rgb[3], alpha; } Pixel;

static uint64_t alpha_indices(const Pixel *p);
static uint64_t colors(const Pixel *p, int first);

void pjd_thumbnail_bc3(const uint8_t *rgba, uint8_t *blocks) {
    for (int y = 0; y < HEIGHT; y += 4) {
        for (int x = 0; x < WIDTH; x += 4, blocks += 16) {
            Pixel p[16];
            int first = -1;
            for (int i = 0; i < 16; ++i) {
                const uint8_t *s = rgba + 4 * ((y + i/4) * WIDTH + x + i%4);
                p[i] = (Pixel){{s[0], s[1], s[2]}, s[3]};
                if (s[3] && first < 0) first = i;
            }
            if (first < 0) {
                memset(blocks, 0, 16);
                continue;
            }
            uint64_t a = alpha_indices(p), c = colors(p, first);
            for (int i = 0; i < 8; ++i) {
                blocks[i] = (uint8_t)(a >> (8*i));
                blocks[8+i] = (uint8_t)(c >> (8*i));
            }
        }
    }
}

// Both endpoint orders can represent full transparency and opacity. Keep the lower block error.
static uint64_t alpha_indices(const Pixel *p) {
    int lo = 255, hi = 0, inner_lo = 255, inner_hi = 0;
    for (int i = 0; i < 16; ++i) {
        int a = p[i].alpha;
        if (a < lo) lo = a;
        if (a > hi) hi = a;
        if (a && a < inner_lo) inner_lo = a;
        if (a < 255 && a > inner_hi) inner_hi = a;
    }
    if (lo == hi) return (uint64_t)hi;
    int best = INT_MAX;
    uint64_t result = 0;
    for (int mode = 0; mode < 2; ++mode) {
        if (mode && (inner_lo > inner_hi || best == 0)) break;
        int a = mode ? inner_lo : hi, b = mode ? inner_hi : lo, n = mode ? 5 : 7;
        int values[8] = {a, b, 0, 0, 0, 0, 0, 255};
        for (int i = 1; i < n; ++i) values[i+1] = ((n-i)*a + i*b)/n;
        uint64_t packed = (uint64_t)(a | b << 8);
        int total = 0, worst = 0;
        for (int i = 0; i < 16; ++i) {
            int nearest = 0, cost = INT_MAX;
            for (int j = 0; j < 8; ++j) {
                int d = values[j] - p[i].alpha;
                if (d*d < cost) { nearest = j; cost = d*d; }
            }
            total += cost;
            if (cost > worst) worst = cost;
            packed |= (uint64_t)nearest << (16 + 3*i);
        }
        // Eight evenly spaced levels bound the error at 18. Keep that bound even if six plus endpoints cost less.
        if (total < best && worst <= 18*18) { best = total; result = packed; }
    }
    return result;
}

static int quantize(const int *rgb) {
    return ((rgb[0]*31+127)/255 << 11) | ((rgb[1]*63+127)/255 << 5) | ((rgb[2]*31+127)/255);
}

static void expand(int word, int *rgb) {
    int r = word >> 11, g = (word >> 5) & 63, b = word & 31;
    rgb[0] = (r << 3) | (r >> 2);
    rgb[1] = (g << 2) | (g >> 4);
    rgb[2] = (b << 3) | (b >> 2);
}

static int distance(const int *a, const int *b) {
    int r = a[0]-b[0], g = a[1]-b[1], v = a[2]-b[2];
    return r*r + g*g + v*v;
}

static int rounded(int value, int divisor) {
    if (value <= 0) return 0;
    if (value >= 255 * divisor) return 255;
    return (value + divisor/2) / divisor;
}

// Start with the farthest visible pair, then refit by least squares and compare errors after quantization.
static uint64_t colors(const Pixel *p, int first) {
    int low = first, high = first, span = 0;
    for (int i = first; i < 16; ++i) if (p[i].alpha) {
        for (int j = i+1; j < 16; ++j) if (p[j].alpha) {
            int d = distance(p[i].rgb, p[j].rgb);
            if (d > span) { low = i; high = j; span = d; }
        }
    }
    int a = quantize(p[low].rgb), b = quantize(p[high].rgb), best = INT_MAX;
    uint64_t result = 0;
    for (int pass = 0; pass < 3; ++pass) {
        if (a < b) { int tmp = a; a = b; b = tmp; }
        int palette[4][3];
        expand(a, palette[0]);
        expand(b, palette[1]);
        for (int k = 0; k < 3; ++k) {
            palette[2][k] = (2 * palette[0][k] + palette[1][k]) / 3;
            palette[3][k] = (palette[0][k] + 2 * palette[1][k]) / 3;
        }
        uint64_t packed = (uint64_t)a | ((uint64_t)b << 16);
        int total = 0, aa = 0, ab = 0, bb = 0, ax[3] = {0}, bx[3] = {0};
        for (int i = first; i < 16; ++i) if (p[i].alpha) {
            int nearest = 0, cost = INT_MAX;
            for (int j = 0; j < 4; ++j) {
                int d = distance(p[i].rgb, palette[j]);
                if (d < cost) { nearest = j; cost = d; }
            }
            packed |= (uint64_t)nearest << (32 + 2*i);
            total += cost;
            static const int left[4] = {3, 0, 2, 1};
            int u = left[nearest], v = 3-u;
            aa += u*u; ab += u*v; bb += v*v;
            for (int k = 0; k < 3; ++k) {
                ax[k] += 3 * u * p[i].rgb[k];
                bx[k] += 3 * v * p[i].rgb[k];
            }
        }
        if (total >= best) break;
        best = total;
        result = packed;
        int det = aa*bb - ab*ab;
        if (!det || !total || pass == 2) break;
        int ca[3], cb[3];
        for (int k = 0; k < 3; ++k) {
            ca[k] = rounded(ax[k]*bb - bx[k]*ab, det);
            cb[k] = rounded(bx[k]*aa - ax[k]*ab, det);
        }
        int next_a = quantize(ca), next_b = quantize(cb);
        if (a == next_a && b == next_b) break;
        a = next_a;
        b = next_b;
    }
    return result;
}

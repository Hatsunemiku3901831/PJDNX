// From the Android port, MIT.
#pragma once
#include <stdint.h>

// One 132x68 RGBA8 tile including padding, in original row order, becomes 8976 bytes of BC3 blocks.
void pjd_thumbnail_bc3(const uint8_t *rgba, uint8_t *blocks);

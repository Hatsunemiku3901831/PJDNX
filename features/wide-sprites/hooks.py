# JP 1.0.8 large EDAN products only. Keep the texture/cache tag in bits 28..31.
# Shift the set field down by one bit, including the reverse lookup and cache key.
SPRITE_CUTS = (
    (0x1DB0A4, "08344079012d0012", "081840b9016d0f53", "AET: read full info and extract set 15..27"),
    (0x60C29C, "0a410a2a", "0a3d0a2a", "TXP: cache key uses set << 15"),
    (0x60C554, "283c0012", "28380012", "sprite: texture local mask"),
    (0x6101EC, "a86e1053", "a86e0f53", "sprite: draw set 15..27"),
    (0x610280, "083d4092", "08394092", "sprite: draw local mask"),
    (0x613828, "296c1053", "296c0f53", "sprite: texture set 15..27"),
    (0x61389C, "293c0012", "29380012", "sprite: texture index mask"),
    (0x6138BC, "296c1053", "296c0f53", "sprite: dimensions set 15..27"),
    (0x613900, "293c0012", "29380012", "sprite: dimensions local mask"),
    (0x613988, "296c1053", "296c0f53", "sprite: lookup set 15..27"),
    (0x61450C, "7c421c0b", "7c3e1c0b", "sprite DB: rebase by set << 15"),
    (0x615148, "9642080b", "963e080b", "sprite DB: reverse sprite key"),
    (0x615248, "8842080b", "883e080b", "sprite DB: reverse texture key"),
)


def cuts(main_text, ctx):
    return SPRITE_CUTS

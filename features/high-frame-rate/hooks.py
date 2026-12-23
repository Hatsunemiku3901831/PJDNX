from pjdios.common import hook_rows


# Three places, in table order. The first defers the integer accumulator until
# the current elapsed time exists. Its body stays, from the second instruction on:
# s0=speed (+0xc), s1=remainder (+0x10), retain the optional +0x18 ratio, fmadd
# elapsed (+0x130), truncate whole ticks to +0x14 and keep their fractional
# remainder. The third enters that body, which returns 0x1c past it via B, no BL.
def cuts(main_text, ctx):
    if ctx["params"]["framerate"] == 60:
        return []
    # The table leaves these original bytes out. They come from the verified main.
    return [(at, main_text[at:at + len(code) // 2].hex(), code, why)
            for at, _, code, why in hook_rows("cut", "high-frame-rate")]

from hashlib import sha256

from pjdios.common import require

# Replacement instructions only. Before bytes come from the verified JP text.
# At 1fedd4 defer the integer accumulator until the current elapsed time exists.
# Reuse its body at 1fedd8: s0=speed (+0xc), s1=remainder (+0x10), retain
# the optional +0x18 ratio, fmadd elapsed (+0x130), truncate whole ticks to
# +0x14 and keep their fractional remainder. Return to 1ff0d0 via B, no BL.
FRAME_CODE = (
    (0x1FEDD4, "1c000014600e40bd611240bd68624039c8000034628e432d4218231e03102e1e4248231e"
               "0008221e623241bd0004021f0800381e0101221e0038211e601200bd681600b9ae000014",
     "JP: accumulate whole logic ticks from the current fractional frame"),
    (0x1FF090, "0190241e0158211e680a40391f2003d5",
     "JP: min(elapsed * 60, 10) without rounding subframes up to one"),
    (0x1FF0B4, "e800003548ffff17", "JP: preserve paused tick state, otherwise accumulate before tasks"),
)


def cuts(main_text, ctx):
    if ctx["params"]["framerate"] == 60:
        return []
    require(sha256(main_text[0x1FEDC0:0x1FF0F4]).hexdigest() ==
            "56fdd0e81d6568798128d2c707315a2d45b20d8ef89bf9fa857efae701e9eae8",
            "JP frame timer or scheduler changed")
    return [(off, main_text[off:off + len(code) // 2].hex(), code, why) for off, code, why in FRAME_CODE]

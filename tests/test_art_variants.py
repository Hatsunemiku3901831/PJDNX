import struct
import unittest

from pjdios.art_variants import decode_sprite, inspect_farc
from pjdios.cover import _pack


def make_fixture(fmt=6, uv_bad=False):
    sprite = b"SONG_JK001\0"
    texname = b"TEX\0"
    b = bytearray(88)
    struct.pack_into("<8I", b, 0, 0, 0, 1, 1, 32, 72, 76, 80)
    struct.pack_into("<II8f", b, 32, 0, 0, 0, 0, 0.5 if uv_bad else 1, 1, 0, 0, 4, 4)
    struct.pack_into("<I", b, 72, len(b))
    b.extend(texname)
    struct.pack_into("<I", b, 76, len(b))
    b.extend(sprite)
    while len(b) % 4:
        b.append(0)
    txp = len(b)
    struct.pack_into("<I", b, 4, txp)
    b.extend(b"TXP\x03" + struct.pack("<III", 1, 0x01010101, 16))
    b.extend(struct.pack("<4I", 0x04505854, 1, 0x01010101, 16))
    # One all-red BC1 block; BC3 prepends a fully opaque alpha block.
    pixels = struct.pack("<HHI", 0xF800, 0x001F, 0)
    if fmt == 9:
        pixels = b"\xff\xff" + bytes(6) + pixels
    if fmt == 2:
        pixels = bytes([255, 48, 17, 128]) * 8 + bytes([13, 97, 252, 212]) * 8
    b.extend(struct.pack("<6I", 0x02505854, 4, 4, fmt, 0, len(pixels)))
    b.extend(pixels)
    return _pack("fake.bin", bytes(b))


class VariantTests(unittest.TestCase):
    def test_rgba8_preserves_alpha_and_flips_rows(self):
        w, h, pixels = decode_sprite(make_fixture(2), "SONG_JK001")
        self.assertEqual((w, h), (4, 4))
        self.assertEqual(pixels, bytes([13, 97, 252, 212]) * 8 + bytes([255, 48, 17, 128]) * 8)

    def test_dxt1_and_dxt5(self):
        for fmt in (6, 9):
            a = make_fixture(fmt)
            info = inspect_farc(a)
            self.assertEqual(info["textures"][0]["levels"][0]["format"], fmt)
            w, h, pix = decode_sprite(a, "SONG_JK001")
            self.assertEqual((w, h), (4, 4))
            self.assertEqual(pix, bytes([255, 0, 0, 255]) * 16)

    def test_opaque_dxt1_black(self):
        # Color0 <= Color1 and selector 3 is opaque black in format 6.
        import pjdios.art_variants as m

        b = make_fixture()
        name, raw = m._unpack(b)
        raw = bytearray(raw)
        raw[-8:] = struct.pack("<HHI", 0, 65535, 0xFFFFFFFF)
        w, h, pix = decode_sprite(_pack(name, bytes(raw)), "SONG_JK001")
        self.assertEqual(pix, bytes([0, 0, 0, 255]) * 16)

    def test_dxt1_alpha_is_rejected(self):
        with self.assertRaises(ValueError):
            inspect_farc(make_fixture(7))

    def test_uv_mismatch_refuses_decode(self):
        a = make_fixture(uv_bad=True)
        self.assertFalse(inspect_farc(a)["sprites"][0]["uv_matches_rect"])
        with self.assertRaises(ValueError):
            decode_sprite(a, "SONG_JK001")

    def test_bad_data(self):
        with self.assertRaises(ValueError):
            inspect_farc(b"invalid")
        with self.assertRaises(ValueError):
            inspect_farc(make_fixture(8))
        from pjdios.cover import _unpack

        name, raw = _unpack(make_fixture(6))
        raw = bytearray(raw)
        struct.pack_into("<I", raw, len(raw) - 12, 15)
        with self.assertRaises(ValueError):
            inspect_farc(_pack(name, bytes(raw)))


if __name__ == "__main__":
    unittest.main()

import struct
import unittest

from pjdios import cover


class CoverTests(unittest.TestCase):
    def test_group_width_boundary(self):
        self.assertFalse(cover.wide_sprites(22))
        self.assertTrue(cover.wide_sprites(23))
        rows = [(1, "last", cover.TEXTURE | (4095 << 16) | 8)]
        self.assertEqual(cover._wide_rows(rows)[0][2], cover.TEXTURE | (4095 << 15) | 8)
        sets = [(i + 1, f"SPR_TEST_{i}", f"s{i}.bin", i) for i in range(4097)]
        wide = [(1, "next", cover.TEXTURE | (4096 << 15) | 9)]
        self.assertEqual(cover._db(cover._serialize(sets, wide), wide=True), (sets, wide))

    def test_db_roundtrip(self):
        sets = [(1, "SPR_A", "spr_a.bin", 0)]
        rows = [(10, "SPR_A_B", 0), (11, "SPRTEX_A_T", 0x10000000)]
        self.assertEqual(cover._db(cover._serialize(sets, rows)), (sets, rows))

    def test_dxt_crop_block_copy(self):
        payload = bytes(range(256))
        block = (
            struct.pack("<4I", 0x04505854, 1, 0x01010101, 16)
            + struct.pack("<6I", 0x02505854, 16, 16, 9, 0, 256)
            + payload
        )
        rect = struct.pack("<II8f", 0, 0, 2 / 16, 2 / 16, 10 / 16, 10 / 16, 2, 2, 8, 8)
        cropped, newrect = cover._crop_dxt5(block, rect)
        self.assertEqual(struct.unpack_from("<II", cropped, 20), (12, 12))
        self.assertEqual(cropped[40:], payload[64:112] + payload[128:176] + payload[192:240])
        self.assertEqual(struct.unpack("<II8f", newrect)[-4:], (2, 2, 8, 8))

    def test_archive_roundtrip(self):
        data = b"synthetic asset" * 100
        self.assertEqual(
            cover._unpack(cover._pack("spr_sel_pv123.bin", data)), ("spr_sel_pv123.bin", data)
        )
        with self.assertRaises(ValueError):
            cover._unpack(b"FArC")


if __name__ == "__main__":
    unittest.main()

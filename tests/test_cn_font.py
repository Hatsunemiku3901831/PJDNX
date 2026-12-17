import gzip
import struct
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from pjdios import cn_font, cover
from pjdios.cn_font import _coverage, _tables


class ChineseFontTests(unittest.TestCase):
    def test_per_table_coverage_preserves_distinct_codepoints(self):
        data = bytearray(256)
        struct.pack_into("<4s4x5I", data, 0, b"FMH3", 3, 16, 32, 64, 96)
        for i, (idx, char) in enumerate(((15, "曖"), (17, "曖"), (18, "暧"))):
            struct.pack_into("<I16xII", data, 32 + i * 32, idx, 1, 128 + i * 8)
            struct.pack_into("<H", data, 128 + i * 8, ord(char))
        result = _coverage({900: set("曖暧"), 901: set("曖样")}, _tables(data))
        self.assertEqual(result["18"]["affected"], [900, 901])
        self.assertEqual(result["15"]["missing"], "暧样")
        self.assertEqual(result["15+18"], {"count": 1, "missing": "样", "affected": [901]})
        self.assertEqual(result["all"], result["15+18"])

    def test_unknown_magic(self):
        with self.assertRaisesRegex(ValueError, "unknown font map"):
            _tables(b"test")

    def test_append_only_and_block_alignment(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        self.enterContext(patch.object(cn_font, "ROMFS", root / "game/romfs"))
        src = root / "game" / cn_font.FONTMAP
        src.parent.mkdir(parents=True)
        raw = bytearray(1024)
        struct.pack_into("<4s4xII", raw, 0, b"FMH3", 20, 32)
        for idx in range(20):
            head = 128 + 32 * idx
            off = 768 + idx * 8
            struct.pack_into("<I", raw, 32 + idx * 4, head)
            struct.pack_into("<I16xII", raw, head, idx, 1, off)
            struct.pack_into("<HHBBBB", raw, off, ord("A"), 1, 0, 0, 0, 18)
        struct.pack_into("<II", raw, 128 + 32 * 18 + 20, 4, 960)
        for i, char in enumerate("甲乙丙丁"):
            struct.pack_into("<HHBBBB", raw, 960 + 8 * i, ord(char), 0, i % 2, i // 2, 1, 34)
        src.write_bytes(bytes(60) + gzip.compress(raw))
        report = {"coverage": {"lyric": {"15": {"missing": "甲乙丙丁啰\u200b"}}}}
        self.enterContext(patch.object(cn_font, "audit", return_value=report))
        result, cells, extras = cn_font._plan(root)
        self.assertEqual(extras, ["啰"])
        self.assertEqual(len(cells), 4)
        self.assertEqual(_tables(result)[18], _tables(raw)[18])
        for idx in (15, 17):
            self.assertEqual(_tables(result)[idx], set("A甲乙丙丁啰\u200b"))
            off = struct.unpack_from("<I", result, 128 + 32 * idx + 24)[0]
            self.assertEqual(result[off:off+8], raw[768+8*idx:776+8*idx])
        occupied = set()
        for sx, sy, x, y in cells:
            self.assertTrue(all(c % 4 == 0 for c in (sx, sy, x, y)))
            self.assertLessEqual(y + 40, 1512)
            occupied.update((x + i, y + j) for i in range(40) for j in range(40))
        self.assertEqual(len(occupied), 4 * 40 * 40)
        path = root / cn_font.FONTMAP
        path.parent.mkdir(parents=True)
        self.assertEqual(cn_font.apply(root), {str(cn_font.FONTMAP)})
        self.assertEqual(cover._unpack(path.read_bytes()), ("fontmap.bin", result))
        report["coverage"]["lyric"]["15"]["missing"] += "未"
        with self.assertRaisesRegex(ValueError, "unreviewed"):
            cn_font.files(root)

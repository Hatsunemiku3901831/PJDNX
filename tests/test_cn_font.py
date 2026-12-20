import struct
import unittest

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

"""Only synthetic input. No dependency on a game directory or the full batch."""

import struct
import unittest
from html.parser import HTMLParser

from pjdios.check_catalog import thumbnail_convention
from pjdios.cover import _sheet
from pjdios.report import table_row


class RowTags(HTMLParser):
    def __init__(self):
        super().__init__()
        self.tags = []

    def handle_starttag(self, tag, attrs):
        self.tags.append(tag)


class ReadbackTests(unittest.TestCase):
    def test_source_conventions_and_canonical_output(self):
        rect = (134, 70, 128, 64)
        for uv, version in (
            ((134, 70, 262, 134), "jp-corners"),
            (rect, "pc-size"),
            ((1072, 560, 1024, 512), "pc-size-8x"),
            ((1072, 560, 2096, 1072), "pc-corners-8x"),
        ):
            self.assertEqual(thumbnail_convention(uv, rect), version)
            if version != "jp-corners":
                with self.assertRaises(ValueError):
                    thumbnail_convention(uv, rect, True)
        with self.assertRaises(ValueError):
            thumbnail_convention((0, 0, 12, 12), rect)

    def test_bc3_sheet_block_position(self):
        rect = struct.pack("<II8f", 1, 0, 0, 0, 1, 1, 2, 2, 128, 64)
        tiles = []
        for i in range(83):
            block = struct.pack(
                "<10I", 0x04505854, 1, 0x01010101, 16, 0x02505854, 132, 68, 9, 0, 132 * 68
            )
            tiles.append((block + bytes([i + 1]) * (132 * 68), rect))
        buf, rects = _sheet(tiles, 4)
        self.assertEqual(struct.unpack_from("<II", buf, 20), (2048, 1024))
        for i, item in enumerate(rects):
            tex, _, u, v, U, V, x, y, w, h = struct.unpack("<II8f", item)
            self.assertEqual(tex, 4)
            self.assertEqual((u * 2048, v * 1024, U * 2048, V * 1024), (x, y, x + w, y + h))
            for j in range(17):
                offset = 40 + int(((1024 - (y - 2) - 68) // 4 + j) * 2048 + (x - 2)) * 4
                self.assertEqual(buf[offset : offset + 528], bytes([i + 1]) * 528)
        with self.assertRaises(ValueError):
            _sheet(tiles * 3, 4)

    def test_untrusted_names_are_text(self):
        malicious = '"><script>alert(1)</script>'
        row = table_row(
            {
                "slot": 977,
                "pack": malicious,
                "pv": 777,
                "title": malicious,
                "names": [malicious],
                "note": malicious,
                "hints": [malicious],
                "active": malicious,
            }
        )
        reader = RowTags()
        reader.feed(row)
        self.assertNotIn("script", reader.tags)
        self.assertEqual(reader.tags.count("td"), 6)

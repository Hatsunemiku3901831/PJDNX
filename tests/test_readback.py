"""Only synthetic input. No dependency on a game directory or the full batch."""

import unittest
from html.parser import HTMLParser

from pjdios.check_catalog import thumbnail_convention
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

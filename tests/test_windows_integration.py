"""Synthetic regressions for explicit experiments and the supported Windows scope."""

import struct
import unittest

from pjdios.adaptations import remove_duplicate
from pjdios.backdrop import ADDED, add_still
from pjdios.eden import RELATED_MODS
from pjdios.fixed import RULES, analyze_charts
from pjdios.module_probe import farc, properties
from pjdios.module_tables import archive, merge_rows, strings
from pjdios.songs.catalog import _validate
from pjdios.timeline import inline, timeline


def chart():
    events = [
        0x14050921,
        1,
        0,
        14,
        1,
        4,
        0,
        0,
        25,
        58,
        1200,
        1,
        123456,
        6,
        1,
        240000,
        90000,
        0,
        300000,
        500,
        1,
        24,
        7,
        -1,
        1,
        200000,
        24,
        -1,
        -1,
        32,
        0,
    ]
    return struct.pack(f"<{len(events)}i", *events)


class WindowsScope(unittest.TestCase):
    def test_only_core_dependencies(self):
        self.assertEqual(
            set(RELATED_MODS),
            {
                "! MegaMixThumbnailManager",
                "ExPatch",
                "LyricsPatch",
                "MissingEditMotionsOPD",
                "ModuleIDPatch",
                "SongIDPatch",
                "SongLimitPatch",
            },
        )
        self.assertEqual(RULES["judgment"], "unchanged")
        self.assertEqual(RULES["mode"], "standard")
        self.assertFalse(RULES["autoplay"])

    def test_restore_sprite_chart(self):
        raw = chart()
        projected, report = add_still(raw)
        where = report["insert"]
        self.assertEqual(projected[where : where + 16], ADDED)
        self.assertEqual(projected[:where] + projected[where + 16 :], raw)
        with self.assertRaises(ValueError):
            add_still(projected)
        stats = timeline(projected)
        self.assertEqual(stats["counts"], [0, 1, 0])
        self.assertEqual(stats["lyrics"], [[123456, 7, 4294967295], [200000, -1, 4294967295]])
        self.assertNotIn("</script>", inline({"title": "</script>"}))

    def test_conflict_source_scope(self):
        first = b"pv_1003.difficulty.easy.length=1\n"
        second = b"pv_1003.difficulty.easy.length=0\n"
        before = b"#\n" * 45 + first + b"#\n" * 6 + second
        self.assertEqual(remove_duplicate(before), before.replace(first, b""))
        with self.assertRaises(ValueError):
            remove_duplicate(first + second)
        with self.assertRaises(ValueError):
            remove_duplicate(before + first)

    def test_no_silently_wider_limits(self):
        long = {"lyric.007": "abc" * 26}
        with self.assertRaisesRegex(ValueError, "JP lyric"):
            analyze_charts(long, {}, "synthetic")
        long["lyric.007"] = "x" * 256
        with self.assertRaisesRegex(ValueError, "JP lyric"):
            analyze_charts(long, {}, "synthetic", long_lyrics=True)
        with self.assertRaisesRegex(ValueError, "JP lyric"):
            analyze_charts({"lyric.150": "x"}, {}, "synthetic", long_lyrics=True)
        sample = {
            "difficulty.hard.length": "1",
            "difficulty.hard.0.script_file_name": "chart.dsc",
            "difficulty.hard.0.script_format": "0x14050921",
            "difficulty.hard.0.edition": "0",
            "lyric.007": "ok",
        }

        class File:
            def read_bytes(self):
                return add_still(chart())[0]

        for mode in ({"controls": True}, {"geometry": True}):
            with self.assertRaisesRegex(ValueError, "revision"):
                analyze_charts(sample, {"chart.dsc": File()}, "test", **mode)

    def test_preserve_blank_strings(self):
        blob = struct.pack("<4I", 16, 16, 16, 22) + b"BLANK\0kept\0"
        new = strings(blob, {1: "One", 2: "Two"})
        self.assertEqual(new[16 : len(blob)], blob[16:])
        self.assertEqual(struct.unpack_from("<I", new, 0)[0], 16)
        with self.assertRaises(ValueError):
            strings(blob, {3: "No"})

    def test_byte_sorted_tables_and_archives(self):
        raw = (
            b"# prefix\n"
            + b"".join(f"item.{i}.no={i}\n".encode() for i in range(10))
            + b"item.length=10\n"
        )
        merged = merge_rows(raw, [("item", "length", [{"no": "87"}])])
        self.assertTrue(merged.index(b"item.10.") < merged.index(b"item.2."))
        self.assertEqual(properties(merged)["item.length"], "11")
        payload = {"a.txt": merged, "b.txt": b"untouched"}
        self.assertEqual(farc(archive(payload)), payload)
        with self.assertRaises(ValueError):
            merge_rows(raw, [("item", "length", [{"no": "90\nnew=key"}])])

    def test_wrong_role_fails(self):
        with self.assertRaisesRegex(ValueError, "unbound costume"):
            _validate(
                {
                    "performer.0.chara": "NER",
                    "performer.0.costume": "451",
                    "performer.0.pv_costume": "451",
                },
                "test",
            )

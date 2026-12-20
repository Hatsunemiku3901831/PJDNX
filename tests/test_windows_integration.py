"""Synthetic regressions for explicit experiments and the supported Windows scope."""

import struct
import unittest

from pjdios.adaptations import remove_duplicate
from pjdios.backdrop import ADDED, add_still
from pjdios.eden import RELATED_MODS
from pjdios.fixed import RULES
from pjdios.module_tables import strings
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

    def test_preserve_blank_strings(self):
        blob = struct.pack("<4I", 16, 16, 16, 22) + b"BLANK\0kept\0"
        new = strings(blob, {1: "One", 2: "Two"})
        self.assertEqual(new[16 : len(blob)], blob[16:])
        self.assertEqual(struct.unpack_from("<I", new, 0)[0], 16)
        with self.assertRaises(ValueError):
            strings(blob, {3: "No"})

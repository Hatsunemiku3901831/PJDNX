"""No real inputs required. Verify that declared cover adaptations cannot change the game notes."""

import struct
import unittest

from pjdios.backdrop import add_still
from pjdios.binding import bind_roster, binding_text, catalog_header, score_policy
from pjdios.fixed import fingerprint
from pjdios.provenance import compare_chart
from pjdios.songs.pvlist import _pack


def chart(index=12, button=1):
    sequence = [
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
        1000,
        1,
        50000,
        6,
        button,
        180000,
        100000,
        1000,
        200000,
        500,
        2,
        24,
        index,
        -1,
        1,
        300000,
        32,
        0,
    ]
    return struct.pack(f"<{len(sequence)}i", *sequence)


class ParityTests(unittest.TestCase):
    def test_rebuild_score_identity_from_catalog_and_original_menu(self):
        raw = _pack(b"pv_list.0.id=9\npv_list.1.id=4\npv_list.data_list.length=2\n")
        hard = dict(difficulty="hard", edition=0, revision="b" * 64)
        extra = dict(difficulty="extreme", edition=1, revision="a" * 64)
        revision = fingerprint([("extreme", 1, "a" * 64), ("hard", 0, "b" * 64)])
        row = dict(key="sample/pv-10", slot=813, charts={"b": hard, "a": extra})
        entry = dict(key=row["key"], slot=row["slot"], revision=revision)
        report = dict(gmBefore=2, gmAfter=3, entries=[entry])
        base, songs = bind_roster([row], report, raw)
        self.assertEqual(base, [4, 9])
        self.assertEqual(songs, [(813, "sample/pv-10", revision)])
        text = binding_text(base, [(1, -2, 30, 4, [6, 7])], 8, 9)
        header = catalog_header("test-manifest", "test-object", "rule", songs)
        self.assertIn(f'{{ 813, "sample/pv-10", "{revision}" }}', header)
        self.assertNotIn("observers", header)
        self.assertNotIn("sample/pv-10", text)
        self.assertIn("{ 1, -2, 30, 4, { 0x00000006u, 0x00000007u } }", text)
        extra["edition"] = 0
        with self.assertRaisesRegex(ValueError, "invalid identity or revision"):
            bind_roster([row], report, raw)

    def test_reject_new_score_slot_clashing_with_original(self):
        raw = _pack(b"pv_list.0.id=5\npv_list.data_list.length=1\n")
        row = dict(key="sample/pv-5", slot=5, charts={})
        report = dict(gmBefore=1, gmAfter=2, entries=[dict(row, revision=fingerprint([]))])
        with self.assertRaisesRegex(ValueError, "wrong joined song list"):
            bind_roster([row], report, raw)

    def test_reindex_only(self):
        a = {12: {"lyric": b"first", "lyric_en": b"x"}}
        b = {13: {"lyric": b"first", "lyric_en": b"x"}}
        self.assertEqual(compare_chart(1286, chart(), chart(13), a, b), "lyric-indices")
        with self.assertRaises(ValueError):
            compare_chart(1286, chart(), chart(13, 0), a, b)
        with self.assertRaises(ValueError):
            compare_chart(1286, chart(), chart(13), a, {13: {"lyric": b"first"}})

    def test_movie_start_and_untouched_buttons(self):
        base = chart()
        still, _ = add_still(base)
        self.assertEqual(compare_chart(1231, base, still), "movie-start-only")
        with self.assertRaises(ValueError):
            compare_chart(1231, chart(button=0), still)
        with self.assertRaises(ValueError):
            compare_chart(900, base, still)

    def test_score_identity_ignores_graphics_and_rejects_modified_rules(self):
        values = dict(
            mode="standard", judgment="unchanged", autoplay=False, offlineTestOnly=True, scoreHook=False
        )
        self.assertEqual(score_policy(values), score_policy(dict(values, testBackground="static-cover")))
        for changed in (dict(mode="other"), dict(autoplay=True), dict(judgment="other")):
            with self.assertRaises(ValueError):
                score_policy(values | changed)

import struct
import unittest

from pjdios.lyrics import analyze_lyrics, convert_lyrics, simulate_lyrics

PATH = "rom/script/pv_101_test.dsc"


def database(lines):
    entries = [
        "difficulty.easy.length=1",
        "difficulty.easy.0.script_file_name=" + PATH,
        "difficulty.hard.length=0",
        "difficulty.hard.0.script_file_name=ignored.dsc",
        *lines,
        "song_name=lyric.150",
    ]
    return b"".join(f"pv_101.{row}\r\n".encode() for row in entries)


def chart(*ids, lyric_op=24):
    # Same-tick events, signed colors and a note containing unrelated words.
    words = [0x14050921, 1, 0, 25, 58, 1200, 6, 1, 120000, 86000, 150, 220000, 500, -2]
    for i, index in enumerate(ids):
        words.extend((1, 10000 * (i // 2), lyric_op, index, -1234 if i == 1 else -1))
    words.extend((1, 10000000, 32, 0))
    return struct.pack(f"<{len(words)}i", *words)


class LyricsTests(unittest.TestCase):
    def test_reindex_preserves_full_language_tuple_and_events(self):
        db = database(
            [
                "lyric.001=一",
                "lyric.150=一",
                "lyric.177=一",
                "lyric_en.001=one",
                "lyric_en.150=A",
                "lyric_en.177=one",
            ]
        )
        original = chart(150, 177, 1, 0, 150)
        raw, charts, report = convert_lyrics(db, 101, {PATH: original})
        self.assertEqual(report["mapping"], {1: 1, 150: 2, 177: 1})
        self.assertIn(b"lyric_en.002=A\r\n", raw)
        self.assertIn(b"song_name=lyric.150\r\n", raw)
        self.assertEqual(charts[PATH], chart(2, 1, 1, 0, 2))
        self.assertTrue(report["event_equivalence"])
        self.assertEqual(
            report["charts"][PATH]["trace_sha256"],
            analyze_lyrics(raw, 101, charts)["charts"][PATH]["trace_sha256"],
        )

    def test_native_length_utf8_and_unmodified_index_zero(self):
        db = database(["lyric.000=zero", "lyric.149=" + "歌" * 25])
        charts = {PATH: chart(0, 149)}
        raw, output, report = convert_lyrics(db, 101, charts)
        self.assertEqual((raw, output), (db, charts))
        self.assertEqual(report["used"], [0, 149])

    def test_long_line_is_never_shortened(self):
        db = database(["lyric.150=" + "x" * 74 + "歌", "lyric_ro.150=" + "y" * 76])
        charts = {PATH: chart(150, 150, 0)}
        with self.assertRaisesRegex(ValueError, "75-byte"):
            convert_lyrics(db, 101, charts)
        result = simulate_lyrics(db, 101, charts)
        self.assertEqual(result["buffer_experiment"]["capacity_including_nul"], 78)
        self.assertEqual(
            result["buffer_experiment"]["redirected_language_events"], {"lyric": 2, "lyric_ro": 2}
        )
        self.assertEqual([v["would_split_utf8"] for v in result["overlong"]], [True, False])

    def test_150_distinct_and_missing_references_fail(self):
        db = database([f"lyric.{n:03d}=text{n}" for n in range(1, 151)])
        with self.assertRaisesRegex(ValueError, "149 distinct"):
            convert_lyrics(db, 101, {PATH: chart(*range(1, 151))})
        with self.assertRaisesRegex(ValueError, "unresolved"):
            convert_lyrics(database(["lyric.001=A"]), 101, {PATH: chart(150)})

    def test_rejects_uncertain_or_incomplete_inputs(self):
        good = database(["lyric.001=A"])
        for db, charts in (
            (good, {}),
            (good, {PATH: chart(1, lyric_op=34)}),
            (good, {PATH: chart(1)[:-1]}),
            (good, {PATH: chart(1), "extra": chart(1)}),
            (database(["lyric.001=a\\nb"]), {PATH: chart(1)}),
            (database(["lyric.001=A", "lyric.001=A"]), {PATH: chart(1)}),
            (good.replace(b"=A", b"=\xff"), {PATH: chart(1)}),
        ):
            with self.subTest(size=len(db), paths=sorted(charts)), self.assertRaises(ValueError):
                convert_lyrics(db, 101, charts)

    def test_all_active_charts_and_no_normalization(self):
        db = database(["lyric.001=é", "lyric.150=e\u0301", "lyric.151=unused"])
        db = db.replace(b"hard.length=0", b"hard.length=1").replace(
            b"ignored.dsc", b"rom/script/hard.dsc"
        )
        with self.assertRaisesRegex(ValueError, "missing active chart"):
            convert_lyrics(db, 101, {PATH: chart(1)})
        raw, charts, report = convert_lyrics(
            db, 101, {PATH: chart(1), "rom/script/hard.dsc": chart(150)}
        )
        self.assertIn(b"lyric.003=unused", raw)
        self.assertEqual(report["distinct_tuples"], 3)
        self.assertEqual(charts["rom/script/hard.dsc"], chart(2))

    def test_no_cross_song_chart_rewrite(self):
        db = (
            database(["lyric.150=test"]) + f"pv_200.difficulty.easy.0.script_file_name={PATH}\n".encode()
        )
        with self.assertRaisesRegex(ValueError, "shares a chart"):
            convert_lyrics(db, 101, {PATH: chart(150)})

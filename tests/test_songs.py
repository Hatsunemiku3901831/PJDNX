import struct
import tempfile
import unittest
from pathlib import Path

from pjdios.songs import extract_song, inspect_dsc, merge_catalog, reserved_ids
from pjdios.songs.catalog import DATABASE, FIELD, LIST
from pjdios.songs.pvlist import _pack, list_ids, unpack_list


def chart(*words):
    return struct.pack(f"<{len(words) + 1}i", 0x14050921, *words)


STREAM = (1, 0, 25, 67, 1, 68, 1, 58, 1200, 6, 1, 120000, 86000, -360, 220000, 500, -2, 1, 100000, 32, 0)


class DscTests(unittest.TestCase):
    def test_timestamps_and_mismatch(self):
        info = inspect_dsc(chart(*STREAM), 0x15122517, movie_only=True)
        self.assertEqual((info["music_ticks"], info["movie_ticks"], info["end_ticks"]), (0, [0], 100000))
        self.assertEqual(info["targets"], 1)
        self.assertIn("script_format", info["review"][0])
        self.assertEqual(inspect_dsc(chart(*STREAM), 0x14050921, movie_only=True)["review"], [])

    def test_reject_broken_scripts_at_offset(self):
        for data in (
            chart(1, 0, 111),
            chart(6, 0),
            chart(1, 2, 1, 1),
            chart(*STREAM[:-1]),
            chart(*STREAM, 0),
            chart(*STREAM)[:-1],
            chart(0),
            chart(-1),
        ):
            with self.subTest(data=data), self.assertRaisesRegex(ValueError, "demo.dsc .*0x"):
                inspect_dsc(data, source="demo.dsc")

    def test_review_unobserved_target_and_lyric(self):
        info = inspect_dsc(chart(24, 7, 0x123, *STREAM[:10], 17, *STREAM[11:]))
        self.assertEqual(info["lyric_ids"], [7])
        self.assertEqual(len(info["review"]), 2)

    def test_opaque_color_clear_and_native_reader_limit(self):
        info = inspect_dsc(chart(24, 7, -123, 24, -1, -1, *STREAM))
        self.assertEqual((info["lyric_ids"], info["review"]), ([7], []))
        for ms in (330, 4000):
            self.assertFalse(inspect_dsc(chart(58, ms, *STREAM))["review"])
        with self.assertRaisesRegex(ValueError, "180000"):
            inspect_dsc(bytes(180004))


SONG = b"""pv_111.difficulty.easy.0.edition=0
pv_111.difficulty.easy.0.level=PV_LV_01_0
pv_111.difficulty.easy.0.script_file_name=rom/script/pv_111_easy.dsc
pv_111.difficulty.easy.0.script_format=0x14050921
pv_111.difficulty.easy.0.version=1
pv_111.difficulty.easy.length=1
pv_111.movie_file_name=rom/movie/pv_111.usm
pv_111.song_file_name=rom/sound/song/pv_111.ogg
pv_111.song_name=Demo pv_111=A"""


class CatalogTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir=Path(__file__).parent)
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.dlc = self.root / "dlc"
        self.dlc.mkdir()
        self.rom = self.root / "romfs"
        self.base = b"# comment\r\npv_005.new_key=A\npv_005.new_key=B"
        self.rows = b"# synthetic\npv_list.0.id=8\npv_list.0.unknown=A\npv_list.0.unknown=B\n"
        for name, data in (
            (DATABASE, self.base),
            (FIELD, b"pv_006.unknown=1"),
            (LIST, _pack(self.rows + b"pv_list.data_list.length=1\n")),
        ):
            path = self.rom / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        (self.dlc / "sample_pv_db.txt").write_bytes(b"pv_007.bpm=130\n")
        (self.rom / "pv_009_easy.dsc").write_bytes(chart(*STREAM))
        self.one, self.refs = extract_song(SONG, 111, 10)
        self.two, _ = extract_song(SONG, 111, 11)

    def test_merge_and_lossless_prefix(self):
        self.assertEqual(reserved_ids(self.rom, self.dlc), set(range(5, 10)))
        self.assertIn(b"pv_010.song_name=Demo pv_111=A", self.one)
        self.assertEqual(self.refs["rom/movie/pv_111.usm"], "rom/movie/pv_010.mp4")
        out = merge_catalog(
            self.rom, self.dlc, [self.one, self.two], [b"pv_010.field.length=0"], include_list=True
        )
        self.assertEqual(out[DATABASE], b"\r\n".join([self.base, self.one, self.two]))
        self.assertEqual(out[FIELD], b"pv_006.unknown=1\npv_010.field.length=0")
        raw = unpack_list(out[LIST])
        self.assertTrue(raw.startswith(self.rows))
        self.assertEqual(list_ids(raw), {8, 10, 11})
        self.assertIn(b"pv_list.2.easy.0.edition=0\n", raw)
        self.assertEqual((self.rom / DATABASE).read_bytes(), self.base)
        self.assertEqual(set(merge_catalog(self.rom, self.dlc, [self.one])), {DATABASE})

    def test_reject_reserved_duplicate_and_field_conflicts(self):
        for parts in ([extract_song(SONG, 111, 7)[0]], [self.one, self.one], [SONG]):
            with self.assertRaises(ValueError):
                merge_catalog(self.rom, self.dlc, parts)
        for field in (b"pv_010.field.01.stage=FOO", b"pv_011.field.length=0"):
            with self.assertRaises(ValueError):
                merge_catalog(self.rom, self.dlc, [self.one], [field])
        self.assertEqual((self.rom / DATABASE).read_bytes(), self.base)

    def test_low_pv_insert_and_unordered_input(self):
        low, _ = extract_song(SONG, 111, 4)
        rows = low.splitlines()
        fragment = b"\n".join(rows[::-1]) + b"\n"
        out = merge_catalog(self.rom, self.dlc, [self.two, fragment, self.one])
        result = out[DATABASE]
        self.assertIn(low + b"\npv_005.new_key=A\npv_005.new_key=B", result)
        self.assertTrue(result.endswith(self.one + b"\r\n" + self.two))
        invalid, _ = extract_song(SONG, 111, 1000)
        with self.assertRaisesRegex(ValueError, "enumeration"):
            merge_catalog(self.rom, self.dlc, [invalid])

    def test_strict_extraction(self):
        for bad in (
            SONG.replace(b"rom/movie", b"../movie"),
            SONG.replace(b"length=1", b"length=2"),
            SONG + b"\npv_111.song_name=Other",
            SONG + b"\npv_111.mdata.flag=2",
            SONG + b"\npv_111.motion.01=PV111",
            SONG.replace(b".dsc", b".csv"),
        ):
            with self.assertRaises(ValueError):
                extract_song(bad, 111, 10)
        multi = b"pv_001.song_name=unrelated\n" + SONG.replace(b"\n", b"\r\n")
        single, _ = extract_song(multi, 111, 10)
        self.assertEqual(single, self.one.replace(b"\n", b"\r\n"))

    def test_reject_corrupt_legacy_member(self):
        good = (self.rom / LIST).read_bytes()
        for bad in (good[:-1], good + b"x", b"FARC" + good[4:], good[:-1] + b"\xff"):
            with self.assertRaises(ValueError):
                unpack_list(bad)
        with self.assertRaises(ValueError):
            list_ids(self.rows + b"pv_list.data_list.length=2\n")

"""Synthetic contracts for the Windows packer and locked input boundary."""

import os
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import patch

from pjdios import fixed
from pjdios.common import PRIVATE, digest, inventory, read, save, stage
from pjdios.eden import parse_catalog
from pjdios.songs import extract_song, merge_catalog
from pjdios.songs.catalog import DATABASE, FIELD, LIST, _parse, alternate_files
from pjdios.songs.pvlist import _pack, list_ids, unpack_list

BASE = b"""pv_010.difficulty.easy.0.edition=0
pv_010.difficulty.easy.0.level=PV_LV_02_5
pv_010.difficulty.easy.0.script_file_name=rom/script/pv_010_easy.dsc
pv_010.difficulty.easy.0.script_format=0x14050921
pv_010.difficulty.easy.0.version=1
pv_010.difficulty.easy.length=1
pv_010.movie_file_name=rom/movie/pv_010.mp4
pv_010.song_file_name=rom/sound/song/pv_010.ogg
pv_010.song_name=Test
"""


class FixedTests(unittest.TestCase):
    def setUp(self):
        PRIVATE.mkdir(exist_ok=True)
        d = tempfile.TemporaryDirectory(dir=PRIVATE)
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        self.dest = self.root / "products/MOD"

    def test_unchosen_sources_irrelevant_and_unselected_files_rejected(self):
        with redirect_stdout(StringIO()):
            a = fixed.build(fixed.baseline(), self.dest, root=self.root)
            save(self.root / "source/ignore.json", {"unused": True})
            b = fixed.build(fixed.baseline(), self.dest, root=self.root)
        self.assertEqual(a, b)
        self.assertFalse((self.dest / "romfs").exists())
        (self.dest / "other").write_bytes(b"unselected")
        with self.assertRaisesRegex(ValueError, "payload changed"):
            fixed.validate_output(self.dest)

    def test_invalid_selections_fail_without_overwriting(self):
        with redirect_stdout(StringIO()):
            fixed.build(fixed.baseline(), self.dest)
        stamp = digest(self.dest / "manifest.json")
        for choices in (
            [],
            [{"id": "a", "slot": 5}, {"id": "a", "slot": 6}],
            [{"id": "a", "slot": 5}, {"id": "b", "slot": 5}],
        ):
            with self.assertRaises(ValueError):
                fixed.build(
                    dict(fixed.baseline(), purpose="static-cover-test", packs=choices), self.dest
                )
        fixed.validate_output(self.dest, stamp)
        with self.assertRaisesRegex(ValueError, "manifest changed"):
            fixed.validate_output(self.dest, "0" * 64)

    def test_damaged_declarations_and_paths(self):
        path = self.root / "malformed.json"
        for raw in (b'{"id":"a","id":"b"}', b'{"x":Infinity}'):
            path.write_bytes(raw)
            with self.assertRaises(ValueError):
                read(path)
        for name in (
            "C:/p",
            "../r",
            "charts/../x.dsc",
            "audio/test.exe",
            "charts/B.DSC",
            "movie/file.mp4:code",
            r"art\payload.dll",
            "art/X.farc",
            "audio/x.dll.ogg",
        ):
            with self.subTest(name=name), self.assertRaises(ValueError):
                fixed.safe_file(name)
        self.assertEqual(fixed.safe_file("charts/pv_990_hard.dsc"), "charts")
        with self.assertRaisesRegex(ValueError, "invalid selection"):
            fixed.load_pack(self.root, {"id": "../a", "lock": "", "slot": 5})

    def test_staging_rollback_and_links(self):
        with stage(self.dest) as tmp:
            (tmp / "version").write_text("original")
        with self.assertRaises(RuntimeError), stage(self.dest) as tmp:
            (tmp / "version").write_text("changed")
            raise RuntimeError("failed revalidation")
        self.assertEqual((self.dest / "version").read_text(), "original")
        rename = Path.rename

        def fail_publish(path, target):
            if path.name == "new":
                raise OSError("publish failed")
            return rename(path, target)

        with (
            patch.object(Path, "rename", fail_publish),
            self.assertRaisesRegex(OSError, "publish failed"),
        ):
            with stage(self.dest) as tmp:
                (tmp / "version").write_text("broken")
        self.assertEqual((self.dest / "version").read_text(), "original")
        with self.assertRaises(ValueError), stage(self.root / ".." / "unsafe"):
            pass
        try:
            os.symlink(self.dest / "version", self.dest / "symlink")
        except OSError:
            return  # Windows account may lack link creation privileges.
        with self.assertRaises(ValueError):
            list(inventory(self.dest))

    def test_inactive_metadata_rekeyed_without_materializing_ghost_dsc(self):
        data = (
            BASE
            + b"""pv_010.difficulty.hard.0.script_file_name=rom/script/pv_010_hard.dsc
pv_010.difficulty.hard.0.script_format=0x15122517
pv_010.difficulty.hard.length=0
pv_010.mdata.flag=1
"""
        )
        part, refs = extract_song(data, 10, 716)
        self.assertIn(b"pv_716_hard.dsc", part)
        self.assertIn(b"pv_716.mdata.flag=1", part)
        self.assertNotIn("rom/script/pv_010_hard.dsc", refs)
        with self.assertRaisesRegex(ValueError, "script_format"):
            extract_song(data.replace(b"15122517", b"17000000"), 10, 716)

    def test_alternate_paths(self):
        data = (
            BASE
            + b"""pv_010.another_song.0.name=Original
pv_010.another_song.1.name=Test version
pv_010.another_song.1.song_file_name=rom/sound/song/pv_010_test.ogg
pv_010.another_song.length=2
"""
        )
        part, refs = extract_song(data, 10, 300)
        target = "rom/sound/song/pv_300_test.ogg"
        self.assertEqual(refs["rom/sound/song/pv_010_test.ogg"], target)
        self.assertEqual(alternate_files(_parse(part, "test")[0][300]), [target])
        for bad in (
            data.replace(b"010_test", b"001_test"),
            data.replace(b"length=2", b"length=3"),
            data.replace(b"1.song_file_name", b"1.name_en"),
        ):
            with self.assertRaises(ValueError):
                extract_song(bad, 10, 300)

    def test_diagnostics_have_local_scope_only_when_owner_known(self):
        _, _, bad = parse_catalog(b"pv_123.bad\npv_no_id\n", self.root)
        self.assertEqual(bad[0]["pv"], 123)
        self.assertNotIn("pv", bad[1])

    def test_more_than_300_list_records(self):
        rom = self.root / "romfs"
        dlc = self.root / "dlc"
        dlc.mkdir()
        for rel, content in (
            (DATABASE, BASE),
            (FIELD, b"pv_010.field.length=0\n"),
            (LIST, _pack(b"pv_list.0.id=10\npv_list.data_list.length=1\n")),
        ):
            f = rom / rel
            f.parent.mkdir(exist_ok=True, parents=True)
            f.write_bytes(content)
        extra = list(range(330, 680))
        db = [extract_song(BASE, 10, target)[0] for target in extra]
        out = merge_catalog(rom, dlc, db, include_list=True)
        self.assertEqual(out, merge_catalog(rom, dlc, reversed(db), include_list=True))
        self.assertEqual(list_ids(unpack_list(out[LIST])), {10, *extra})
        self.assertEqual(len(_parse(out[DATABASE], "merged")[0]), 351)
        self.assertEqual((rom / DATABASE).read_bytes(), BASE)

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from pjdios import cn_art, cover
from pjdios.cn_art import CN, DB, JP, TMB


class ChineseArtTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.mod = self.root / "MOD"
        self.original = self.root / "game" / CN
        self.enterContext(patch.object(cn_art, "ROMFS", self.root / "game/romfs"))
        self.enterContext(patch.object(cn_art, "_thumbnail_labels", return_value=["900"]))
        sets = [(i, f"SPR_{i}", f"spr_{i}.bin", i) for i in range(3916)]
        sets[3915] = (3915, "SPR_SEL_PVTMB", "spr_sel_pvtmb.bin", 3915)
        base = cover._serialize(sets, [])
        self.enterContext(patch.object(cover, "DB_SHA", cover._hash(base)))
        self.enterContext(patch.object(cn_art, "ARCHIVE_SHA", cover._hash(b"original")))
        for folder in (self.original, self.root / "game" / JP):
            folder.mkdir(parents=True)
            (folder / DB).write_bytes(base)
            (folder / TMB).write_bytes(b"original")
        sets.append((3916, "SPR_SEL_PV900", "spr_sel_pv900.bin", 3916))
        rows = [
            (0, "SPRTEX_SEL_PVTMB_MERGE_D5COMP_4", ((3915 | 0x1000) << 16) | 4),
            (1, "SPR_SEL_PVTMB_900", (3915 << 16) | 258),
        ]
        for j, kind in enumerate(("BG", "JK", "LOGO")):
            rows.append((j + 2, f"SPR_SEL_PV900_SONG_{kind}900", (3916 << 16) | j))
        source = self.mod / JP
        source.mkdir(parents=True)
        (source / DB).write_bytes(cover._serialize(sets, rows))
        (source / TMB).write_bytes(b"extended")
        (source / "spr_sel_pv900.farc").write_bytes(b"cover")

    def test_only_shared_resources(self):
        self.assertEqual(cn_art.apply(self.mod), cn_art.CN_FILES)
        self.assertEqual({p.name for p in (self.mod / CN).iterdir()}, {DB, TMB})
        for name in (DB, TMB):
            self.assertEqual((self.mod / CN / name).read_bytes(), (self.mod / JP / name).read_bytes())
        with self.assertRaisesRegex(ValueError, "existing CN"):
            cn_art.apply(self.mod)

    def test_different_localized_original(self):
        (self.original / TMB).write_bytes(b"localized")
        with self.assertRaisesRegex(ValueError, "base differs"):
            cn_art.apply(self.mod)
        self.assertFalse((self.mod / CN).exists())

    def test_shadowed_cover(self):
        (self.original / "spr_sel_pv900.farc").touch()
        with self.assertRaisesRegex(ValueError, "shadowed"):
            cn_art.apply(self.mod)

    def test_wrong_thumbnail_index(self):
        path = self.mod / JP / DB
        sets, rows = cover._db(path.read_bytes())
        rows[1] = (1, "SPR_SEL_PVTMB_900", 3915 << 16)
        path.write_bytes(cover._serialize(sets, rows))
        with self.assertRaisesRegex(ValueError, "thumbnail reference"):
            cn_art.apply(self.mod)

import json
import tempfile
import unittest
from hashlib import sha256
from pathlib import Path

from pjdios import eden


class EdenInventoryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=Path(__file__).parent)
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.mods = self.root / "mods"
        self.dml = self.root / "config.toml"
        self.target = self.root / "target"
        self.index = self.root / "index.json"
        self.dml.write_text(
            'enabled=true\npriority=["EdenSyntheticPack", "EdenProject_Core"]', encoding="utf-8"
        )

    def create_file(self, path, data):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    def create_baseline(self, marker):
        path = "game/romfs/rom_switch/rom/pv_db.txt"
        self.create_file(self.target / path, marker)
        index = {
            "titleId": "0100F3100DA46000",
            "gameVersion": "1.0.8",
            "dlc": [f"0100F3100DA470{i:02X}" for i in range(1, 21)],
            "files": [{"path": path, "bytes": len(marker), "sha256": sha256(marker).hexdigest()}],
        }
        self.index.write_text(json.dumps(index), encoding="utf-8")
        return self.target / path

    def create_package(self, name, database, dlls="[]"):
        root = self.mods / name
        self.create_file(root / "config.toml", f'enabled=true\ninclude=["."]\ndll={dlls}\n'.encode())
        self.create_file(root / eden.PV_DB, database)
        return root

    def test_tracks_declared_slots_and_keeps_movie_alias_unverified(self):
        self.create_baseline(b"pv_001.song_name=Baseline\n")
        folder = self.create_package(
            "EdenSyntheticPack",
            b"""\
pv_101.song_name_en=Synthetic sample
pv_101.difficulty.easy.length=1
pv_101.difficulty.easy.0.script_file_name=rom/script/easy.dsc
pv_101.difficulty.easy.0.script_format=0x15122517
pv_101.difficulty.hard.length=0
pv_101.difficulty.hard.0.script_file_name=rom/script/hard.dsc
pv_101.movie_pv_type=ONLY
pv_101.movie_file_name=rom/movie/sample.mp4
pv_101.song_file_name=rom/sound/sample.ogg
""",
        )
        for relative, data in {
            "rom/script/easy.dsc": b"\x21\x09\x05\x14",
            "rom/script/hard.dsc": b"DSC0",
            "rom/movie/sample.usm": b"CRID",
            "rom/sound/sample.ogg": b"OggS",
            "rom/2d/spr_sel_pv101.farc": b"FArC",
        }.items():
            self.create_file(folder / relative, data)
        self.create_package("Unrelated pack", b"pv_101.song_name=Synthetic alternate\n")
        result = eden.build_report(self.mods, self.dml, self.target, self.index)
        [entry] = result["records"]
        [slot] = entry["active_chart_slots"]
        self.assertEqual(slot["difficulty"], "easy")
        self.assertEqual(slot["little_endian_header"], "0x14050921")
        self.assertEqual(slot["declared_format"], "0x15122517")
        self.assertEqual(
            entry["path_references"]["movie_file_name"]["status"], "same-stem USM, alias unverified"
        )
        [candidate] = result["sample_candidates"]
        self.assertEqual(candidate["external_steam_owners"][0]["package"], "Unrelated pack")
        self.assertEqual(result["result"], "static-evidence-only")

    def test_records_duplicate_owners_and_refuses_a_tampered_baseline(self):
        base = self.create_baseline("pv_200.song_name=Ｓａｍｐｌｅ\n".encode())
        self.create_package(
            "EdenProject_Core", b"pv_200.song_name=Sample\npv_200.bpm=10\npv_200.bpm=20\n"
        )
        self.create_package("EdenSyntheticPack", b"pv_200.song_name=Sample\npv_200.bpm=10\n")
        result = eden.build_report(self.mods, self.dml, self.target, self.index)
        [collision] = result["eden_pv_duplicates"]
        self.assertFalse(collision["same_property_map"])
        self.assertEqual(collision["owners"], ["EdenProject_Core", "EdenSyntheticPack"])
        self.assertEqual(result["records"][0]["target_exact_title_hits"][0]["pv"], 200)
        duplicate = result["local_eden_packages"][0]["pv_database"]["findings"][0]
        self.assertEqual(duplicate["previous_line"], 2)
        self.assertTrue(duplicate["different_values"])
        base.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "identity differs"):
            eden.build_report(self.mods, self.dml, self.target, self.index)

    def test_unsafe_reference_is_recorded_without_opening_it(self):
        reference = eden.find_reference(self.root, {}, "song_file_name", ("rom/../../external.ogg", 42))
        self.assertEqual(reference["status"], "unsafe")
        self.assertEqual(reference["line"], 42)


if __name__ == "__main__":
    unittest.main()

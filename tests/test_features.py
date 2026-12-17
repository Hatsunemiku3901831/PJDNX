"""Functional host tests with no private JP or Eden data."""

from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from pjdios import binding, cn_art, cn_font, cover, edan_mods, eden_preset, features, fixed, mac_product
from pjdios.common import INDEX_HASH, ROOT, digest, save
from pjdios import ios, module_ids, song_import
from pjdios.songs import pvlist
from pjdios.songs.catalog import _parse, extract_song
from tests.test_songs import SONG


class FunctionalMods(unittest.TestCase):
    def test_function_mod_dependencies_do_not_load_plugins(self):
        folder = Path(self.enterContext(TemporaryDirectory()))
        config = folder / "config.toml"
        config.write_text('dependencies = ["SongIDPatch", "SongLimitPatch", "ModuleIDPatch", "High Frame Rate"]')
        self.assertEqual(song_import._sources(folder)[1], [folder])
        config.write_text('dependencies = ["SongIDPatch", "Unknown"]')
        with self.assertRaisesRegex(ValueError, "Unknown"):
            song_import._sources(folder)
        config.write_text('dll = ["SongIDPatch.dll"]')
        with self.assertRaisesRegex(ValueError, "PC 插件"):
            song_import._sources(folder)

    def test_source_ids_and_character_scoped_costumes(self):
        data = SONG.replace(b"pv_111", b"pv_9999") + (
            b"\npv_9999.performer.0.chara=LUK\npv_9999.performer.0.costume=10451"
            b"\npv_9999.performer.0.pv_costume=10451\npv_9999.performer.1.chara=NER"
            b"\npv_9999.performer.1.pv_costume=10461\n")
        song = _parse(data, "sample")[0][9999]
        refs = module_ids.costume_bindings(song, "sample")
        self.assertEqual(refs["performer.0.costume"]["module"], 769)
        self.assertEqual(refs["performer.1.pv_costume"]["module"], 770)
        part, paths = extract_song(data, 9999, 983, bindings=refs)
        out = _parse(part, "sample")[0][983]
        self.assertEqual(out["performer.0.costume"], "451")
        self.assertEqual(out["performer.0.pv_costume"], "451")
        self.assertEqual(out["performer.1.pv_costume"], "461")
        self.assertNotIn("performer.1.costume", out)
        self.assertEqual(out["song_name"], "Demo pv_9999=A")
        self.assertEqual(paths["rom/script/pv_9999_easy.dsc"], "rom/script/pv_983_easy.dsc")
        with self.assertRaisesRegex(ValueError, "SAK"):
            module_ids.costume_bindings(song | {"performer.1.chara": "SAK"}, "sample")
        with self.assertRaisesRegex(ValueError, "不一致"):
            module_ids.costume_bindings(song | {"performer.0.costume": "10461"}, "sample")

    def test_module_previews_count_once_per_product(self):
        actor = {"performer.0.chara": "MIK", "performer.0.pv_costume": "9886"}
        pending = {f"song-{n}": ("fixture", SimpleNamespace(pv=n, song=actor)) for n in range(1000, 1167)}
        with (patch.object(fixed, "validate_base"), patch.object(cover, "art_limits", return_value=(set(), 500)),
              patch.object(edan_mods, "reserved_ids", return_value=set())):
            for preset, last, previews in (("jp", 166, 4), ("eden144", 22, 0)):
                for count, bits in ((last, 12), (last + 1, 13)):
                    plan = edan_mods.plan(dict(list(pending.items())[:count]), [], preset=preset)
                    self.assertEqual(len(plan["moduleBindings"]), count)
                    self.assertEqual(plan["spriteSetBits"], bits)
                    expansion = mac_product.EdanExpansion(Path("."), "", (None,) * count, preset == "jp", previews)
                    self.assertEqual(expansion.wide, bits == 13)

    def test_ensemble_presentation_and_controls(self):
        header = ios.build_header("a" * 64, {"purpose": "fixture"}, 1, True)
        self.assertIn(fixed.fingerprint(features.MODS), header)
        self.assertNotIn("PJD_DM_PRESENT", ios.build_header("b" * 64, {"purpose": "fixture"}, 2, False))
        frame = dict(version="1.4.7", vsync=True, framerate=120)
        self.assertEqual(features.presentation(frame), dict(DM_PRESENT_HZ=120, DM_PRESENT_LINK=2,
                         DM_PRESENT_INTERVAL="display", DM_PRESENT_FIFO=1, DM_FPS_TARGET=0, DM_FRAMEGEN=0))
        for key, value in features.PRESENTATION.items():
            self.assertIn(f'#define PJD_{key} "{value}"', header)
        self.assertEqual(features.presentation(dict(frame, framerate=60))["DM_PRESENT_LINK"], 1)
        for key, value in (("vsync", False), ("framerate", 0), ("framerate", 144)):
            with self.assertRaises(ValueError):
                features.presentation(frame | {key: value})

    def test_jp_plan_uses_only_explicit_songs(self):
        pending = {"custom": ("fixture", SimpleNamespace(pv=1234, song={}))}
        with (patch.object(fixed, "validate_base"), patch.object(cover, "art_limits", return_value=({983}, 20)),
              patch.object(edan_mods, "reserved_ids", return_value={984}),
              patch.object(eden_preset, "packs", side_effect=AssertionError("unexpected Eden roster"))):
            plan = edan_mods.plan(pending, [])
            self.assertEqual(plan["parent"], INDEX_HASH)
            self.assertEqual(plan["songs"], [dict(id="custom", source="fixture", original=1234, slot=985)])
            self.assertEqual(edan_mods.plan(pending, plan["songs"]), plan)
            empty = edan_mods.plan({}, plan["songs"])
            self.assertEqual(empty["customSongs"], 0)
            self.assertEqual(empty["previousSongs"], plan["songs"])
            self.assertIn("PJD_HAS_MOD 1", ios.build_header("sha", {"purpose": "jp"}, 0, True))

    def test_eden_archive_headers_match_the_locked_preset(self):
        raw = b"synthetic member"
        for archive in (pvlist._pack(raw), cover._pack("sprite.bin", raw)):
            start = archive.index(b"\x1f\x8b\x08")
            self.assertEqual(archive[start:start + 10], bytes.fromhex("1f8b080000000000020a"))
            self.assertEqual(cover._unpack(archive)[1], raw)

    def test_optional_preset_has_no_payload(self):
        rows = eden_preset.packs()
        self.assertEqual(len({r["id"] for r in rows}), 144)
        self.assertEqual(len({r["slot"] for r in rows}), 144)
        for row in rows:
            self.assertEqual(set(row), {"slot", "id", "lock"})
            self.assertRegex(row["lock"], r"^[a-f0-9]{64}$")
        with (patch.object(fixed, "validate_base"), patch.object(cover, "art_limits", return_value=(set(), 500)),
              patch.object(edan_mods, "reserved_ids", return_value=set())):
            self.assertEqual(edan_mods.plan({}, [], preset="eden144")["parent"], eden_preset.MANIFEST)
            with self.assertRaisesRegex(ValueError, "身份冲突"):
                edan_mods.plan({rows[0]["id"]: None}, [], preset="eden144")

    def test_reader_width_depends_on_actual_base(self):
        for jp, last in ((True, 170), (False, 22)):
            self.assertFalse(cover.wide_sprites(last, from_jp=jp))
            self.assertTrue(cover.wide_sprites(last + 1, from_jp=jp))

    def test_short_lyrics_do_not_disable_host_features(self):
        tmp = Path(self.enterContext(TemporaryDirectory()))
        active = dict(fixed.RULES, requires=[], offlineTestOnly=True)
        source = {"extension": {"base": "jp"}, "files": {
            str(cn_art.JP / name): {"bytes": 1, "sha256": "sample"} for name in (cn_art.DB, cn_art.TMB)}}
        save(tmp / "manifest.json", source)
        with patch.object(cn_font, "files", return_value={}):
            rules, doc = mac_product.localized("ensemble", source, active, expanded=tmp)
        self.assertTrue(features.HOOKS.items() <= rules.items())
        self.assertNotIn(str(cn_font.FONTMAP), doc["files"])
        self.assertEqual(binding.score_policy(active), binding.score_policy(rules, deployed=True))
        self.assertRaises(ValueError, binding.score_policy, dict(rules, autoplay=True), deployed=True)
        self.assertEqual(doc["apple"]["parent"], digest(tmp / "manifest.json"))
        for name in features.CORE:
            self.assertTrue((ROOT / "native" / name).is_file(), name)

    def test_session_binds_one_song_without_historical_reports(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        mod = root / "MOD"
        song = dict(slot=983, key="fixture/pv-7",
                    charts={"script": dict(difficulty="hard", edition=0, revision="a" * 64)})
        active = dict(fixed.RULES, offlineTestOnly=True) | features.HOOKS
        save(mod / "catalog/songs.json", [song])
        save(mod / "rules/active.json", active)
        for base in (root / "game", mod):
            table = base / "romfs" / binding.LIST
            table.parent.mkdir(parents=True)
            table.write_bytes(b"fixture")
        index = root / "index.json"
        save(index, dict(files=[dict(path="game/romfs/" + binding.LIST, sha256=digest(table))]))
        save(mod / "manifest.json", dict(files=fixed.payload_files(mod), rules=fixed.fingerprint(active)))
        with (patch.object(binding, "ROMFS", root / "game/romfs"), patch.object(binding, "INDEX", index),
              patch.object(binding, "INDEX_HASH", digest(index)),
              patch("pjdios.check_catalog.check_menu", return_value=({}, 221)) as check):
            stamp = digest(mod / "manifest.json")
            rows, songs, _ = binding.deployment_catalog(mod, stamp)
            self.assertEqual(rows, [song])
            self.assertEqual(songs, [binding.song_identity(song)])
            check.assert_called_once_with(b"fixture", b"fixture", {983})
            save(mod / "catalog/songs.json", [])
            with self.assertRaisesRegex(ValueError, "changed catalog"):
                binding.deployment_catalog(mod, stamp)


class NativeFrameClock(unittest.TestCase):
    """Only PJDIOS instructions, a synthetic timer and simulated task memory."""

    def test_fractional_animation_and_logic_ticks(self):
        import struct
        from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM
        from unicorn.arm64_const import UC_ARM64_REG_X19, UC_ARM64_REG_S0, UC_ARM64_REG_S1

        cpu = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
        cpu.mem_map(0x1fe000, 0x2000)
        state = 0x300000
        cpu.mem_map(state, 0x1000)
        cpu.reg_write(UC_ARM64_REG_X19, state)
        from runpy import run_path
        for off, code, _ in run_path(str(ROOT / "features/high-frame-rate/hooks.py"))["FRAME_CODE"]:
            cpu.mem_write(off, bytes.fromhex(code))
        # The intervening JP code writes the raw sample and the capped step.
        # Simulate just the latter store here, without including guest bytes.
        cpu.emu_start(0x1fedd4, 0x1fee44, count=1)
        cpu.mem_write(state + 12, struct.pack("<f", 1))

        def frame(seconds):
            cpu.reg_write(UC_ARM64_REG_S0, struct.unpack("<I", struct.pack("<f", seconds * 60))[0])
            cpu.emu_start(0x1ff090, 0x1ff0a0)
            step = struct.pack("<I", cpu.reg_read(UC_ARM64_REG_S1))
            cpu.mem_write(state + 0x130, step)
            cpu.emu_start(0x1ff0b4, 0x1ff0d0, count=32)
            return struct.unpack("<f", step)[0], struct.unpack("<i", cpu.mem_read(state + 20, 4))[0]

        for hz in (120, 60, 80, 120):
            steps, ticks = zip(*(frame(1 / hz) for _ in range(hz)))
            self.assertAlmostEqual(sum(steps), 60)
            self.assertEqual(sum(ticks), 60)
            if hz == 120:
                self.assertEqual(ticks, (0, 1) * 60)
        cpu.mem_write(state + 2, b"\x01")
        cpu.mem_write(state + 20, bytes(4))
        self.assertEqual(frame(1 / 60), (1, 0))
        cpu.mem_write(state + 2, b"\x00")
        cpu.mem_write(state + 12, bytes(4))
        self.assertEqual(frame(1 / 60), (1, 0))
        cpu.mem_write(state + 12, struct.pack("<f", 1))
        self.assertEqual(frame(1), (10, 10))

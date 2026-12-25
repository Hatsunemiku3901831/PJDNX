"""Mac-only diagnostics, tested with synthetic input and no host process."""
import os
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from pjdios import chart_access, cn_art, cn_font, cover, embed, mac_product, mac_run, mac_session
from pjdios.common import MAC_PIN, MODULES, digest, save


class MacRunTests(unittest.TestCase):
    def test_diagnostic_environment(self):
        values = dict(DM_ROMFS="/game", DM_ROMFS_OVERLAY="/layer", PJD_MANIFEST="fixture")
        plan = dict(state="ready", message=None, environment=values, mounted=[])
        with patch.dict(os.environ, DM_NETWORK="online", DM_ROMFS_OVERLAY="mods",
                        DM_SAVE_SYNC="cloud", DM_WINDOW="1", DM_PROGRAM="another"), \
                patch.object(mac_run, "measured_build", return_value=bytes(32)), \
                patch.object(mac_run, "digest", return_value="object"):
            env = mac_run.environment(Path("/home"), Path("/run"), plan)
        self.assertEqual(env["DM_NETWORK"], "off")
        self.assertEqual(env["DM_LANG"], "zh-Hans")
        self.assertTrue({"DM_SAVE_SYNC", "DM_WINDOW", "DM_PROGRAM"}.isdisjoint(env))
        self.assertEqual(env["DM_SAVE"], "/home/Documents/save")
        self.assertEqual(env["DM_TEMP"], "/home/Documents/temp")
        self.assertEqual(env["HOME"], "/run")
        self.assertEqual(env["DM_MSL_DIR"], str(mac_run.GFX / "mac"))
        for key, value in values.items():
            self.assertEqual(env[key], value)

    def test_not_ready_stops(self):
        runs = Path(self.enterContext(TemporaryDirectory()))
        plan = dict(state="empty", message="还没有导入游戏。", environment={}, mounted=[])
        with patch.object(mac_run, "RUNS", runs), patch.object(mac_run, "host_identity", return_value={}), \
                patch.object(mac_run, "read", return_value={}), patch.object(mac_run.modkit, "call", return_value=plan):
            with self.assertRaises(SystemExit) as error:
                mac_run.run(Path("/home"), 120)
        self.assertEqual(str(error.exception), "empty：还没有导入游戏。")
        self.assertEqual(list(runs.iterdir()), [])

    def test_observers_rejected_before_boot(self):
        arm = Path(self.enterContext(TemporaryDirectory()))
        (arm / "modules.o").write_bytes(b"test")
        tables = {}
        modules = {}
        for role in MODULES:
            part = arm / f"{role}.patched.bin"
            part.write_bytes(role.encode())
            modules[role] = dict(sha256=digest(part), cuts=0)
            for kind in ("fixups", "gates", "cuts", "obs"):
                table = arm / f"{role}.{kind}.tsv"
                table.write_text("")
                tables[table.name] = digest(table)
        report = dict(upstream=MAC_PIN, object=digest(arm / "modules.o"), modules=modules,
                      tables=tables, observers=0)
        save(arm / "report.json", report)
        self.assertEqual(mac_session.check_rewrite(arm, "selected"), report)
        with self.assertRaisesRegex(ValueError, "observers"):
            mac_session.check_rewrite(arm, "ensemble")
        gates = arm / "main.gates.tsv"
        gates.write_text("-0x100\tobs\t274\t0x100\n")
        with self.assertRaisesRegex(ValueError, "changed guest table"):
            mac_session.check_rewrite(arm, "baseline")
        tables[gates.name] = digest(gates)
        save(arm / "report.json", report)
        with self.assertRaisesRegex(ValueError, "observers"):
            mac_session.check_rewrite(arm, "baseline")

    def test_apple_payload_is_derived_from_fixed_rules(self):
        source = {"files": {str(cn_art.JP / name): {"bytes": 4, "sha256": "test"}
                            for name in (cn_art.DB, cn_art.TMB)}}
        active = dict(mode="standard", judgment="unchanged", autoplay=False, scoreHook=False,
                      requires=[mac_product.LONG_LYRIC], offlineTestOnly=True)
        with patch.object(cn_font, "files", return_value={str(cn_font.FONTMAP): b"new"}):
            rules, apple = mac_product.localized("ensemble", source, active)
            control, _ = mac_product.localized("selected", source, active)
        self.assertEqual(len(source["files"]), 2)
        self.assertEqual(len(apple["files"]), 6 + len(cover.SPRITES["copies"]))
        self.assertEqual(rules["language"], "zh-Hans")
        self.assertEqual(rules["scoreHook"], "jp108-records-v1")
        self.assertEqual(rules["lyricHook"], mac_product.LONG_LYRIC)
        self.assertEqual(rules["chartAccess"], "jp108-expatch-2.2-all-volatile-v1")
        self.assertNotIn("chartAccess", control)
        self.assertIs(control["scoreHook"], False)
        self.assertIs(active["scoreHook"], False)
        for change in (dict(mode="practice"), dict(autoplay=True), dict(judgment="changed"),
                       dict(scoreHook=True), dict(requires=[]), dict(offlineTestOnly=False)):
            with self.subTest(change=change), self.assertRaises(ValueError):
                mac_product.localized("ensemble", source, dict(active, **change))

    def test_all_real_ex_editions_without_hard_prerequisite(self):
        def row(key, *charts):
            return dict(key=key, charts={i: dict(difficulty=d, edition=e)
                                         for i, (d, e) in enumerate(charts)})
        ex = ("extreme", 0)
        extra = ("extreme", 1)
        records = [row("single", ex), row("both", extra, ex),
                   row("ordinary", ("hard", 0), ex, extra), row("new", extra),
                   row("easy", ("easy", 0))]
        masks = chart_access.extra_masks(records)
        self.assertEqual(masks, {"single": 1, "both": 3, "ordinary": 3, "new": 2, "easy": 0})
        self.assertEqual(chart_access.coverage(masks), (3, 3))
        for charts in ([], [ex, ex], [ex, ("extreme", 2)]):
            with self.subTest(charts=charts), self.assertRaisesRegex(ValueError, "unknown-song"):
                chart_access.extra_masks([row("unknown-song", *charts)])

    def test_measured_apple_sections(self):
        # Synthetic Mach-O load commands, one 16 KiB page per guest section.
        labels = [p for role in MODULES for p in
                  (("__TEXT", f"__dm{role}x0"), (f"__DM{role}W", "__img"), ("__TEXT", f"__dm{role}x1"))]
        size = 72 + 80 * len(labels)
        offset = 32 + size + 24
        obj = bytearray(offset + len(labels) * embed.PAGE + 3)
        struct.pack_into("<8I", obj, 0, 0xFEEDFACF, 0x0100000C, 0, 1, 2, size+24, 0, 0)
        struct.pack_into("<II56xI", obj, 32, 0x19, size, len(labels))
        struct.pack_into("<III", obj, 32+size, 0x32, 24, 2)
        for i, (seg, sec) in enumerate(labels):
            pos = i * embed.PAGE
            struct.pack_into("<16s16sQQII", obj, 104+80*i, sec.encode(), seg.encode(),
                             pos, embed.PAGE, offset + pos, 14)
            obj[offset + pos] = i
        parts = embed.sections(bytes(obj))
        header = mac_session.object_header(obj, parts, bytes(32))
        self.assertEqual(header.count('    {"'), 15)
        self.assertIn("pjd_suffix", header)
        with self.assertRaisesRegex(ValueError, "non-contiguous"):
            mac_session.object_header(obj, dict(reversed(list(parts.items()))), bytes(32))
        with self.assertRaisesRegex(ValueError, "Mach-O"):
            embed.sections(obj, linked=True)
        struct.pack_into("<I", obj, 12, 2)
        self.assertEqual(embed.sections(obj, linked=True), parts)
        obj[offset] ^= 1
        self.assertNotEqual(embed.sections(obj, linked=True), parts)

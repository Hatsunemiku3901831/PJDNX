"""Mac-only diagnostics, tested with synthetic input and no host process."""
import os
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from pjdios import embed, mac_app, mac_run, mac_session
from pjdios.common import MAC_PIN, MODULES, digest, save


class MacRunTests(unittest.TestCase):
    def test_diagnostic_environment(self):
        with patch.object(mac_session, "measured_build", return_value=bytes(32)), \
                patch.object(mac_app, "digest", return_value="object"):
            header = mac_app.environment_header()
        self.assertIn('@"DM_NETWORK": @"off"', header)
        self.assertIn('@"DM_LANG": @"zh-Hans"', header)
        self.assertIn('@"DM_PRESENT_LINK": @"0"', header)
        self.assertIn('@"DM_PRESENT_DEPTH": @"3"', header)
        self.assertIn('@"PJD_OBJECT": @"object"', header)

    def test_changed_mac_source_stops_run(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        app = root / "app/游戏.app"
        host = app / "Contents" / mac_app.HOST
        host.parent.mkdir(parents=True)
        host.touch()
        source = root / "native/apple/devmods/mac/entry.m"
        source.parent.mkdir(parents=True)
        (root / "native/modkit").mkdir()
        (root / "native/modkit/Package.swift").touch()
        source.write_text("int a;")
        with patch.object(mac_app, "ROOT", root), patch.object(mac_app, "APP", app), \
                patch.object(mac_app.mac_run, "host_identity", return_value={}):
            save(app.parent / "build.json", mac_app.identity(app))
            source.write_text("int b;")
            with self.assertRaisesRegex(ValueError, "重编"):
                mac_run.run(root, 120)

    def test_not_ready_stops(self):
        runs = Path(self.enterContext(TemporaryDirectory()))
        with patch.dict(os.environ, DM_NETWORK="online", DM_WINDOW="1", DM_SAVE_SYNC="cloud"), \
                patch.object(mac_run, "RUNS", runs), patch.object(mac_app, "check_current"), \
                patch.object(mac_run, "verified_inputs", return_value="shader"), \
                patch.object(mac_run, "digest", return_value="host"), patch.object(mac_run.subprocess, "Popen") as popen:
            popen.return_value.__enter__.return_value.wait.return_value = 3
            self.assertEqual(mac_run.run(Path("/fixed"), 120), 3)
        self.assertEqual(popen.call_args.args[0], [
            "/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)",
            mac_app.APP / "Contents/MacOS/DIVA"])
        env = popen.call_args.kwargs["env"]
        self.assertEqual(env["PJD_HOME"], "/fixed")
        self.assertEqual(env["HOME"], str(popen.call_args.kwargs["cwd"]))
        self.assertTrue({"DM_SAVE_SYNC", "DM_WINDOW", "DM_AUDIO", "DM_NETWORK", "DM_SAVE"}.isdisjoint(env))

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
        with self.assertRaisesRegex(ValueError, "observers"):
            mac_session.check_rewrite(arm)
        gates = arm / "main.gates.tsv"
        gates.write_text("-0x100\tobs\t274\t0x100\n")
        with self.assertRaisesRegex(ValueError, "changed guest table"):
            mac_session.check_rewrite(arm)
        tables[gates.name] = digest(gates)
        save(arm / "report.json", report)
        with self.assertRaisesRegex(ValueError, "observers"):
            mac_session.check_rewrite(arm)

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

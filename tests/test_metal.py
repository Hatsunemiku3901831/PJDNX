import json
import os
import struct
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from pjdios import metal


class MetalTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.view = Path(temp.name)
        self.jobs = {"stage": "vs"}
        self.ref = dict(dm_ctl="stage", chain=metal.CHAIN, stage="vs", drv_unfillable=[],
                        chain_metal="xcrun -sdk iphoneos metal", bindings=[{"kind": "tex"}],
                        pull={"entry": "custom"})
        for tag in ("b", "bp"):
            (self.view / f"stage_{tag}.metallib").write_bytes(b"MTLBfake")

    def verify(self, sdk="iphoneos"):
        (self.view / "stage_b.json").write_text(json.dumps(self.ref))
        return metal.verify_library(self.view, self.jobs, sdk)

    def test_read_reflected_variant(self):
        self.assertEqual(self.verify(), ({"b": 1, "bp": 1}, {"tex": 1}))

    def test_missing_pulling_library(self):
        (self.view / "stage_bp.metallib").unlink()
        with self.assertRaises(FileNotFoundError):
            self.verify()

    def test_source_or_wrong_platform_cannot_ship(self):
        with self.assertRaisesRegex(ValueError, "macosx"):
            self.verify("macosx")
        (self.view / "stage_b.metallib").write_bytes(b"source")
        with self.assertRaisesRegex(ValueError, "invalid library"):
            self.verify()

    def test_wrong_key_and_lost_entry(self):
        self.ref["dm_ctl"] = "other"
        with self.assertRaisesRegex(ValueError, "wrong reflection"):
            self.verify()
        self.ref.update(dm_ctl="stage", entries_lost=["early"])
        with self.assertRaisesRegex(ValueError, "lost inputs"):
            self.verify()

    @patch.dict(os.environ, DMSH_SOURCE_ONLY="1", XLATE="other", SPIRV_CROSS="other", DM_ALLOW_OTHER_METAL="1")
    def test_ignore_shell_overrides(self):
        env = metal.environment(self.view)
        self.assertTrue({"DMSH_SOURCE_ONLY", "DM_ALLOW_OTHER_METAL"}.isdisjoint(env))
        self.assertEqual(Path(env["XLATE"]), metal.TOOLS / "dmsh_xlate_bin/dmsh_xlate")
        self.assertEqual(Path(env["SPIRV_CROSS"]), metal.TOOLS / "spirv_cross_bin/spirv-cross")
        self.assertEqual(env["DM_GAMES_DIR"], str(self.view))


def fixture(stage="vs", c1=0, early=0, depth=False, key=123):
    prefix = b"BTCDBTCD" + struct.pack(">Q", key) + bytes(0x28)
    code = bytearray(0x100 + c1)
    struct.pack_into("<I", code, 0, 0x12345678)
    struct.pack_into("<I", code, 0x30, 1 | (1 << 10) if stage == "vs" else 2 | (5 << 10))
    struct.pack_into("<I", code, 0x7C, 2 if depth else 0)
    ctl = bytearray(0x730)
    struct.pack_into("<I", ctl, 0, 0x98761234)
    struct.pack_into("<II", ctl, 0x700, 0x100, len(code))
    ctl[0x718] = early
    return prefix + code + ctl


class ProbeTests(unittest.TestCase):
    def test_single_program_extraction_and_c1(self):
        rows = list(metal.records(fixture() + fixture(c1=256, key=124), "vs"))
        self.assertEqual(len(rows), 2)
        job, code = rows[1]
        self.assertEqual(job["key"], "000000000000007c")
        self.assertEqual(job["c1"], "00" * 256)
        self.assertEqual(len(code), 0x200 - 0x30)
        self.assertTrue(job["no_facts"])

    def test_fragment_depth(self):
        for depth in (True, False):
            [(job, _)] = metal.records(fixture("ps", early=1, depth=depth), "ps")
            self.assertEqual(job.get("early_fragment_tests", False), not depth)

    def test_reject_stage_bounds_transform_feedback(self):
        tf = bytearray(fixture())
        tf[0x38 + 0x100 + 0x6DC] = 1
        for data in (b"bad", fixture()[:-100], fixture("ps"), fixture(c1=13), tf):
            with self.assertRaises(ValueError):
                list(metal.records(data, "vs"))

    def test_input_pin(self):
        with TemporaryDirectory(dir=Path(__file__).parent) as tmp:
            (Path(tmp) / "pkg").mkdir()
            (Path(tmp) / "pkg/ps_shader.bin").write_bytes(fixture("ps"))
            with self.assertRaisesRegex(ValueError, "unexpected JP shader input"):
                metal.checked_inputs(Path(tmp))

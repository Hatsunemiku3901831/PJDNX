import json
import os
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

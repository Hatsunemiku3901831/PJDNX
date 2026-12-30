from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios.common import ROOT, hook_rows


class StageRateTests(unittest.TestCase):
    def test_only_scene_setters(self):
        rows = hook_rows("observe", "stage-rate")
        self.assertEqual([event for _, event, _, _ in rows], [784, 1040, 1296, 1552])

    def test_stage_gate(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = root / "stage"
        subprocess.run(["clang", "-I", ROOT / "features/stage-rate/native", ROOT / "tests/devmods/stage.c",
                        "-o", program], check=True)
        self.assertEqual(subprocess.check_output([program], text=True),
                         "00 00 00 00\n"
                         "11 11 11 11\n")

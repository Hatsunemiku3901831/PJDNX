from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios.common import ROOT


class StageRateTests(unittest.TestCase):
    def test_stage_gate(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = root / "stage"
        subprocess.run(["clang", "-I", ROOT / "features/stage-rate/native", ROOT / "tests/devmods/stage.c",
                        "-o", program], check=True)
        self.assertEqual(subprocess.check_output([program], text=True),
                         "1032055a00000001 7\n22 00 00 00 00\n"
                         "10327d5a00000001 1\n02 11 11 11 11\n")

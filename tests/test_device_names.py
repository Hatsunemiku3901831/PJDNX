from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios.common import ROOT


class DeviceNamesTests(unittest.TestCase):
    def test_names(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = root / "names"
        subprocess.run(["clang", "-I", ROOT / "native/apple/devmods/host", ROOT / "tests/devmods/names.c",
                        "-o", program], check=True)
        table = root / "tables/names.tsv"
        table.parent.mkdir()

        def check(expected, *pairs):
            self.assertEqual(subprocess.check_output([program, root, *pairs], text=True), expected)

        check("error -1\n")
        first = "1\t0\t星光衣装\n"
        table.write_text(first + "2\t0\t星光发饰\n")
        check("names 2\n星光衣装\n星光发饰\n-\n-\n", "1:0", "2:0", "1:1", "2:1536")
        table.write_text("")
        check("names 0\n")
        for bad in ("3\t1\tA\n", "1\t\tA\n", "1\t1\t\n", "2\t1536\tA\n", "2\t1\tA"):
            table.write_text(first + bad)
            check("error 2\n")

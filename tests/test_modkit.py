import subprocess
import sys
import unittest

from pjdios import modkit
from pjdios.common import ROOT


class ModKitTests(unittest.TestCase):
    def test_version(self):
        self.assertEqual(set(modkit.call("version")), {"tables", "kit", "zlib"})

    def test_unknown_operation(self):
        with self.assertRaisesRegex(ValueError, "^unknown operation nosuch$"):
            modkit.call("nosuch")

    def test_tables(self):
        subprocess.run([sys.executable, "-B", ROOT / "tools/dump_tables.py", "--check"], check=True)

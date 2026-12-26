import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from pjdios import ios


class AppContentsTests(unittest.TestCase):
    def setUp(self):
        self.app = Path(self.enterContext(TemporaryDirectory()))
        self.enterContext(patch.object(ios, "licenses", return_value="sample\n"))
        for rel in ios.CONTENTS:
            path = self.app / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"x")
        (self.app / "dm/licenses.txt").write_bytes(b"sample\n")
        (self.app / "DmIOS").write_bytes(b"test executable")

    def test_unsigned(self):
        ios.check_contents(self.app, signed=False)

    def test_extra_file(self):
        (self.app / "romfs.img").touch()
        with self.assertRaisesRegex(ValueError, "romfs.img"):
            ios.check_contents(self.app, signed=False)

    def test_missing_table(self):
        (self.app / "dm/shader_map.tsv").unlink()
        with self.assertRaisesRegex(ValueError, "dm/shader_map.tsv"):
            ios.check_contents(self.app, signed=False)

    def test_local_path(self):
        (self.app / "dm/launcher.json").write_bytes(b"/Users/a/b")
        with self.assertRaisesRegex(ValueError, "dm/launcher.json"):
            ios.check_contents(self.app, signed=False)

    def test_size_limit(self):
        with patch.object(ios, "LIMIT", 10), self.assertRaisesRegex(ValueError, "DmIOS"):
            ios.check_contents(self.app, signed=False)

    def test_signed(self):
        (self.app / "_CodeSignature").mkdir()
        (self.app / "_CodeSignature/CodeResources").touch()
        (self.app / "embedded.mobileprovision").write_bytes(b"/Users/a/b")
        ios.check_contents(self.app, signed=True)

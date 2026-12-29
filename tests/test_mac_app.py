import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from pjdios import mac_app


class MacAppTests(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        self.app = root / "游戏.app"
        self.inside = self.app / "Contents"
        source = root / "original"
        source.write_bytes(b"x")
        self.enterContext(patch.object(mac_app, "SOURCES", dict.fromkeys(mac_app.SOURCES, source)))
        self.enterContext(patch.object(mac_app.ios, "licenses", return_value="x"))
        for rel in mac_app.CONTENTS:
            path = self.inside / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"x")

    def test_extra_file(self):
        (self.inside / "romfs.img").touch()
        with self.assertRaisesRegex(ValueError, "romfs.img"):
            mac_app.check_contents(self.app, False)

    def test_missing_file(self):
        (self.inside / mac_app.KIT).unlink()
        with self.assertRaisesRegex(ValueError, "Helpers/pjdmod"):
            mac_app.check_contents(self.app, False)

    def test_local_path(self):
        (self.inside / "Resources/msl" / mac_app.LIBRARY).write_bytes(b"/Users/a")
        with self.assertRaisesRegex(ValueError, "含本机路径"):
            mac_app.check_contents(self.app, False)

    def test_changed_table(self):
        (self.inside / "Resources/dm/shader_map.tsv").write_bytes(b"y")
        with self.assertRaisesRegex(ValueError, "shader_map.tsv 和来源不同"):
            mac_app.check_contents(self.app, False)

    def test_manager_info(self):
        with patch.object(mac_app.modkit, "call", return_value={"kit": "test"}):
            game = mac_app.info()
            manager = mac_app.manager_info()
        self.assertEqual(manager["CFBundleIdentifier"], game["CFBundleIdentifier"] + ".manager")
        self.assertEqual(manager["CFBundleDisplayName"], game["CFBundleDisplayName"] + " 管理器")
        for bundle in (game, manager):
            self.assertEqual(bundle["CFBundleName"], bundle["CFBundleDisplayName"])
        self.assertEqual(manager["CFBundleExecutable"], "DIVAManager")
        self.assertEqual(manager["PJDPackage"], mac_app.PACKAGE)
        self.assertEqual(manager["LSApplicationCategoryType"], "public.app-category.utilities")
        for key in ("CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion", "PJDKit"):
            self.assertEqual(manager[key], game[key])
        self.assertNotIn("LSSupportsGameMode", manager)
        self.assertNotIn("GCSupportedGameControllers", manager)
        self.assertEqual(manager["CFBundleDocumentTypes"][0]["LSHandlerRank"], "Alternate")

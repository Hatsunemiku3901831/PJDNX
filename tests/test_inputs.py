import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

from pjdios import inputs


class ImportTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.folders = [self.root / name for name in ("exe", "rom", "z", "x", "y")]
        self.locks = {}
        self.enterContext(patch.object(inputs, "DLC", ("a", "b", "c")))
        with ThreadPoolExecutor(2) as pool:
            for folder, prefix, raw in zip(self.folders, ("code/updated/exefs", "game/romfs",
                    "dlc/a/romfs", "dlc/b/romfs", "dlc/c/romfs"), ("1", "2", "3", "4", "4")):
                folder.mkdir()
                (folder / "file").write_text(raw)
                self.locks[prefix] = inputs.scan(folder, pool)[1]

    def test_identification_and_duplicate_payloads(self):
        exe, rom, a, b, c = self.folders
        roots, files = inputs.identify(exe, rom, [b, a, c], self.locks)
        self.assertEqual(roots["dlc/a/romfs"], str(a.resolve()))
        self.assertEqual(len(files), 5)
        with self.assertRaisesRegex(ValueError, "重复"):
            inputs.identify(exe, rom, [b, a, b], self.locks)
        with self.assertRaisesRegex(ValueError, "缺少"):
            inputs.identify(exe, rom, [a, b], self.locks)

    def test_unknown_or_redirected_mount(self):
        exe, rom, a, b, c = self.folders
        (a / "file").write_text("changed")
        with self.assertRaisesRegex(ValueError, "DLC"):
            inputs.identify(exe, rom, [a, b, c], self.locks)
        (rom / "link").symlink_to(a)
        with self.assertRaisesRegex(ValueError, "symlink"):
            inputs.identify(exe, rom, [a, b, c], self.locks)

    def test_bad_piece_keeps_last_import(self):
        from pjdios import common

        private = self.root / "private"
        target = private / "jp108"
        target.mkdir(parents=True)
        (target / "inputs.json").write_text("previous")
        atlas = self.root / "wrong.bin"
        atlas.write_bytes(b"fixture")
        with patch.object(inputs, "JP", target), patch.object(common, "PRIVATE", private):
            with self.assertRaisesRegex(ValueError, "wrong.bin"):
                inputs.import_inputs(*self.folders[:2], self.folders[2:], atlas, self.root)
        self.assertEqual((target / "inputs.json").read_text(), "previous")

    def test_virtual_paths(self):
        from pjdios import common

        exe, rom, a, b, c = self.folders
        roots = dict(zip(self.locks, self.folders))
        with patch.object(common, "MOUNTS", roots):
            self.assertEqual(common.source("game/romfs/file"), rom / "file")
            self.assertEqual(common.source("code/updated/exefs/file"), exe / "file")
            self.assertEqual(common.source("dlc/b/romfs/file"), b / "file")
            with self.assertRaisesRegex(ValueError, "未挂载"):
                common.source("dlc/z/romfs/file")

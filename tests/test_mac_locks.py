import fcntl
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios.common import ROOT


class MacLockTests(unittest.TestCase):
    def test_release_and_mount(self):
        place = Path(self.enterContext(TemporaryDirectory()))
        documents = place / "Data/Documents"
        documents.mkdir(parents=True)
        program = place / "locks"
        mac = ROOT / "native/apple/devmods/mac"
        host = ROOT / "native/runtime/dm/host"
        subprocess.run(["clang", "-fobjc-arc", "-framework", "Foundation", "-I", mac, "-I", host,
                        ROOT / "tests/mac/locks.m", mac / "PJDSession.m", host / "save_sync.c", "-o", program],
                       check=True)
        exclusive = fcntl.LOCK_EX | fcntl.LOCK_NB
        with subprocess.Popen([program, place], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as game:
            self.assertEqual(game.stdout.readline(), "released\n")
            with (place / "library.lock").open() as library, (documents / "save.lock").open() as save:
                fcntl.flock(library, exclusive)
                fcntl.flock(save, exclusive)
            print(file=game.stdin, flush=True)
            self.assertEqual(game.stdout.readline(), "mounted\n")
            with (documents / "save.lock").open() as save, self.assertRaises(BlockingIOError):
                fcntl.flock(save, exclusive)
            print(file=game.stdin, flush=True)
            self.assertEqual(game.wait(), 0)

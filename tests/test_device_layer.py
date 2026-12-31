"""验证设备启动入口和宿主的两张运行时表。"""

from pathlib import Path
import plistlib
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios import ios
from pjdios.common import PACKAGE, ROOT

SOURCES = ROOT / "native/apple/devmods"
FIXTURES = ROOT / "tests/devmods"


class DeviceLayerTests(unittest.TestCase):
    def test_boot(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        app = root / "Fixture.app"
        program = app / "Contents/MacOS/boot"
        program.parent.mkdir(parents=True)
        info = dict(CFBundleExecutable="boot", CFBundleIdentifier="local.pjdios.bootcheck", DMLanguage="zh-Hans")
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        (root / "PJDBuild.h").write_text(ios.build_header())
        subprocess.run(["clang", "-fobjc-arc", "-framework", "Foundation", "-I", root,
                        FIXTURES / "boot.m", SOURCES.parent / "PJDA1.m", "-o", program], check=True)
        env = dict(DM_ROMFS_OVERLAY="x", DM_SAVE="x", DM_CHEATS="x", DM_NETWORK="online")
        for ready, extra in [(0, {}), (1, {"FIXTURE_READY": "1"})]:
            run = subprocess.run([program], env=env | extra, text=True, capture_output=True, check=True)
            self.assertEqual(run.stdout.splitlines(), [
                f"modkit {PACKAGE}", "measure", "device", f"ready {ready}",
                "DM_ROMFS_OVERLAY=(null)", "DM_SAVE=(null)", "DM_CHEATS=(null)",
                "DM_NETWORK=off", "DM_USER=1", "DM_LANG=zh-Hans",
            ])

    def test_tables(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = root / "read"
        subprocess.run(["clang", "-I", ROOT / "features/song-limit/native", "-I", SOURCES / "host",
                        "-I", SOURCES / "nvn", FIXTURES / "tables.c", "-o", program], check=True)
        tables = root / "tables"
        tables.mkdir()
        roster, font = tables / "roster.tsv", tables / "font.tsv"
        first = f"983\td/pv-1234\t{'d' * 64}\t1\n"
        roster.write_text(first + f"4095\te/pv-4567\t{'e' * 64}\t3\n")
        expected = ("songs 5\n5 a/pv-1 a 3\n7 b/pv-2 b 0\n9 c/pv-3 c 2\n"
                    f"983 d/pv-1234 {'d' * 64} 1\n4095 e/pv-4567 {'e' * 64} 3\n")

        def check(output):
            self.assertEqual(subprocess.check_output([program, root], text=True), output)

        font.write_text("cell\t20\t32\t100\t40\nextra\t2197\n")
        check(expected + "font 1 1\ncell 20 32 100 40\nextra 2197\n")
        font.write_bytes(b"")
        check(expected + "font 0 0\n")
        font.write_text("cell\t20\t32\t100\t40\nextra\tzzzz\n")
        check("font error 2\n")
        font.write_bytes(b"")
        roster.write_text(first + "984\tbad\n")
        check("roster error 2\n")
        roster.write_text(first + f"4096\te/pv-4567\t{'e' * 64}\t3\n")
        check("roster error 2\n")

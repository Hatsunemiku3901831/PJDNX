"""验证设备层启动核对和宿主的两张运行时表。"""

from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios.common import ROOT, digest, save
from pjdios.fixed import record

SOURCES = ROOT / "native/apple/devmods"
FIXTURES = ROOT / "tests/devmods"


class DeviceLayerTests(unittest.TestCase):
    def test_layer(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = root / "layer"
        subprocess.run(["clang", "-fobjc-arc", "-I", SOURCES / "ios", FIXTURES / "layer.m",
                        SOURCES / "ios/PJDLayer.m", "-framework", "Foundation", "-o", program], check=True)
        mods, base = root / "Mods", "b" * 64
        current = mods / "current"
        layer = mods / "Layers/test"
        manifest = layer / "layer.json"
        file = layer / "romfs/example"
        file.parent.mkdir(parents=True)
        file.write_bytes(b"song")
        doc = dict(format="pjdios-device-layer/1", base=base, files={"romfs/example": record(file)})

        def check(expected):
            self.assertEqual(subprocess.check_output([program, mods, base], text=True), expected + "\n")

        def install(data):
            save(manifest, data)
            save(current, dict(layer="test", manifest=digest(manifest)))

        check("none")
        install(doc)
        check(f"layer {layer}")
        save(current, {"layer": "test"})
        check("rejected current 无法读取")
        save(current, dict(layer="test", manifest="0" * 64))
        check("rejected layer.json 与记录的摘要不符")
        install(dict(doc, format="unknown"))
        check("rejected 设备层的格式不符")
        install(dict(doc, base="c" * 64))
        check("rejected 设备层与安装包不匹配")
        install(doc)
        file.write_bytes(b"edit")
        check("rejected 文件不符：romfs/example")
        file.write_bytes(b"song")
        (layer / "extra").touch()
        check("rejected 多余的文件：extra")

    def test_tables(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = root / "read"
        subprocess.run(["clang", "-I", ROOT / "features/song-limit/native", "-I", SOURCES / "host",
                        "-I", SOURCES / "nvn", FIXTURES / "tables.c", "-o", program], check=True)
        tables = root / "tables"
        tables.mkdir()
        roster, font = tables / "roster.tsv", tables / "font.tsv"
        first = f"983\td/pv-1234\t{'d' * 64}\t1\n"
        roster.write_text(first + f"984\te/pv-4567\t{'e' * 64}\t3\n")
        expected = ("songs 5\n5 a/pv-1 a 3\n7 b/pv-2 b 0\n9 c/pv-3 c 2\n"
                    f"983 d/pv-1234 {'d' * 64} 1\n984 e/pv-4567 {'e' * 64} 3\n")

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

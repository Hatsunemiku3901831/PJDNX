"""验证设备层启动核对和宿主的两张运行时表。"""

from pathlib import Path
import plistlib
import subprocess
from tempfile import TemporaryDirectory
import unittest

from pjdios import ios, mac_inputs
from pjdios.common import ROOT, TITLE, VERSION, digest, save
from pjdios.fixed import record

SOURCES = ROOT / "native/apple/devmods"
FIXTURES = ROOT / "tests/devmods"


def compile_layer(root):
    program = root / "layer"
    subprocess.run(["clang", "-fobjc-arc", "-I", SOURCES / "ios", FIXTURES / "layer.m",
                    SOURCES / "ios/PJDLayer.m", "-framework", "Foundation", "-o", program], check=True)
    return program


def make_layers(mods, base):
    def install(name):
        layer = mods / "Layers" / name
        file = layer / "romfs/example"
        file.parent.mkdir(parents=True)
        file.write_bytes(name.encode())
        manifest = layer / "layer.json"
        save(manifest, dict(format="pjdios-device-layer/1", base=base, files={"romfs/example": record(file)}))
        return dict(layer=name, manifest=digest(manifest))

    return dict(install("songs"), scenes=install("scenes"),
                costumes=install("costumes"), resources=install("resources"))


class DeviceLayerTests(unittest.TestCase):
    def test_layer(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = compile_layer(root)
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

    def test_layers(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        program = compile_layer(root)
        mods, base = root / "Mods", "b" * 64
        current, layers = mods / "current", mods / "Layers"
        parts = make_layers(mods, base)

        def check(expected):
            self.assertEqual(subprocess.check_output([program, mods, base], text=True), expected + "\n")

        save(current, dict(costumes=parts["costumes"]))
        check(f"costumes {layers}/costumes")
        save(current, parts)
        check(f"layer {layers}/songs\nscenes {layers}/scenes\ncostumes {layers}/costumes\nresources {layers}/resources")
        manifest = layers / "costumes/layer.json"
        original = manifest.read_bytes()
        manifest.write_bytes(original + b" ")
        check("rejected 衣装层：layer.json 与记录的摘要不符")
        manifest.write_bytes(original)
        resource = layers / "resources/romfs/example"
        resource.write_bytes(b"edit")
        check("rejected 资源层：文件不符：romfs/example")
        resource.write_bytes(b"resources")
        (layers / "songs/romfs/example").write_bytes(b"edit")
        check("rejected 文件不符：romfs/example")
        save(current, dict(costumes=dict(layer="costumes")))
        check("rejected 衣装层：current 无法读取")

    def test_boot(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        app, home = root / "Fixture.app", root / "home"
        program = app / "Contents/MacOS/boot"
        program.parent.mkdir(parents=True)
        info = dict(CFBundleExecutable="boot", CFBundleIdentifier="local.pjdios.bootcheck", DMLanguage="zh-Hans")
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        rom = app / "MOD/romfs"
        rom.mkdir(parents=True)
        (rom / "base").write_bytes(b"base")
        manifest = app / "MOD/manifest.json"
        save(manifest, dict(format="a1-fixed/1", target=dict(title=TITLE, version=VERSION), purpose="fixture",
                            files={"romfs/base": record(rom / "base")}))
        (app / "aoc").mkdir()
        for name in mac_inputs.AOC:
            (app / "aoc" / name).touch()
        base = digest(manifest)
        (root / "PJDBuild.h").write_text(ios.build_header(base, {"purpose": "fixture"}, 0, True))
        subprocess.run(["clang", "-fobjc-arc", "-DPJD_DEVMODS=1", "-framework", "Foundation",
                        "-I", root, "-I", SOURCES / "ios", FIXTURES / "boot.m", SOURCES.parent / "PJDA1.m",
                        SOURCES / "ios/PJDLayer.m", "-o", program], check=True)
        home.mkdir()
        env = dict(PATH="/usr/bin:/bin", HOME=str(home), CFFIXED_USER_HOME=str(home))

        def boot():
            run = subprocess.run([program, home, app], env=env, text=True, capture_output=True, check=True)
            values = dict(line.split("=", 1) for line in run.stdout.splitlines())
            overlay = [Path(p).resolve() for p in values.pop("DM_ROMFS_OVERLAY").split(":")]
            return overlay, {k: Path(p).resolve() if p != "(null)" else None for k, p in values.items()}

        empty = dict(PJD_DEVICE_LAYER=None, PJD_DEVICE_SCENES=None, PJD_DEVICE_COSTUMES=None, PJD_DEVICE_RESOURCES=None)
        self.assertEqual(boot(), ([rom.resolve()], empty))
        mods = home / "Library/Application Support/Mods"
        current, layers = mods / "current", mods / "Layers"
        parts = make_layers(mods, base)
        save(current, parts)
        songs, scenes, costumes, resources = (layers / name for name in ("songs", "scenes", "costumes", "resources"))
        overlay = [(layer / "romfs").resolve() for layer in (resources, costumes, scenes, songs)] + [rom.resolve()]
        self.assertEqual(boot(), (overlay, dict(PJD_DEVICE_LAYER=songs.resolve(), PJD_DEVICE_SCENES=scenes.resolve(),
                                               PJD_DEVICE_COSTUMES=costumes.resolve(),
                                               PJD_DEVICE_RESOURCES=resources.resolve())))
        save(current, dict(costumes=parts["costumes"]))
        self.assertIsNone(boot()[1]["PJD_DEVICE_LAYER"])
        save(current, parts)
        (scenes / "romfs/example").write_bytes(b"edit")
        self.assertEqual(boot(), ([rom.resolve()], empty))
        self.assertEqual((mods / "boot-error.txt").read_text(), "场景层：文件不符：romfs/example")
        (scenes / "romfs/example").write_bytes(b"scenes")
        (resources / "romfs/example").write_bytes(b"edit")
        self.assertEqual(boot(), ([rom.resolve()], empty))
        self.assertEqual((mods / "boot-error.txt").read_text(), "资源层：文件不符：romfs/example")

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

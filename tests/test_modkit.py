import subprocess
import sys
import tomllib
import unittest

from pjdios import common, cover, eden, fixed, modkit
from pjdios.common import ROOT


class ModKitTests(unittest.TestCase):
    def test_version(self):
        self.assertEqual(set(modkit.call("version")), {"tables", "zlib"})

    def test_unknown_operation(self):
        with self.assertRaisesRegex(ValueError, "^unknown operation nosuch$"):
            modkit.call("nosuch")

    def test_tables(self):
        subprocess.run([sys.executable, "-B", ROOT / "tools/dump_tables.py", "--check"], check=True)

    def test_fingerprint(self):
        value = {"空": [{}, []], "かな": {"A": True, "a": False, "😀": None}, "引号": '"\\/',
                 "控制": "".join(map(chr, range(32))) + "\x7f\u2028", "数": [0, -1, 2**53+1, 2**63-1, -(2**63)]}
        self.assertEqual(modkit.call("fingerprint", {"value": value})["sha256"], fixed.fingerprint(value))

    def test_floats(self):
        value = [1.0, 0.1, 1e-05, 0.0001, 1e15, 1e16, 1e21, 1e22, 123456789.123,
                 1.5e300, 5e-324, -0.0, 2.5, 0.30000000000000004]
        self.assertEqual(modkit.call("fingerprint", {"value": value})["sha256"], fixed.fingerprint(value))

    def test_strict_json(self):
        with modkit.scratch() as root:
            path = root / "input.json"
            for text in ('{"x":0,"x":1}', 'NaN', 'Infinity'):
                path.write_text(text)
                with self.assertRaises(ValueError) as py:
                    common.read(path)
                with self.assertRaises(ValueError) as swift:
                    modkit.call("json-canonical", {"in": str(path), "out": str(root / "out")})
                self.assertEqual(str(swift.exception), str(py.exception))

    def test_relative(self):
        for path in ("a/b", "a\\b", "../a", "a//b", "a/./b", "C:/a", "a/b:c", "a\0b", ""):
            try:
                expected = eden.safe_relative(path)
            except ValueError as error:
                with self.assertRaises(ValueError) as swift:
                    modkit.call("safe-relative", {"path": path})
                self.assertEqual(str(swift.exception), str(error))
            else:
                self.assertEqual(modkit.call("safe-relative", {"path": path})["path"], expected)

    def test_links(self):
        with modkit.scratch() as root:
            (root / "link").symlink_to(root)
            with self.assertRaises(ValueError) as py:
                list(common.inventory(root))
            with self.assertRaises(ValueError) as swift:
                modkit.call("inventory", {"root": str(root)})
            self.assertEqual(str(swift.exception), str(py.exception))

    def test_farc(self):
        raw = b"synthetic member"
        packed = cover._pack("sprite.bin", raw)
        self.assertEqual(packed[35:45], bytes.fromhex("1f8b080000000000020a"))
        self.assertEqual(packed[35:], common.farc_gzip(raw))
        self.assertEqual(cover._unpack(packed), ("sprite.bin", raw))
        with self.assertRaises(ValueError):
            cover._unpack(b"FArC")

    def test_toml(self):
        with modkit.scratch() as root:
            path = root / "config.toml"
            for dll in ('"demo.dll"', '["demo.dll"]'):
                text = f'enabled=true\ndll={dll}\ninclude=["."]\nname="中文"'
                path.write_text(text, encoding="utf-8-sig")
                self.assertEqual(modkit.call("toml", {"in": str(path)})["value"], tomllib.loads(text))

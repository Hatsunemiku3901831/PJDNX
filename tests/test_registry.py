import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from pjdios import features, mac_arm
from pjdios.common import TITLE, VERSION, hook_rows, save


class RegistryTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))

    def add(self, key, **overrides):
        folder = self.root / key
        folder.mkdir()
        doc = dict(id=key, name=key, version="1", kind="function", target=dict(title=TITLE, versions=[VERSION]),
                   provides={}, replaces=[], requires=[], conflicts=[], gates=[], params={}, sources={}, env={})
        save(folder / "feature.json", doc | overrides)
        return folder

    def registry(self):
        docs = features.discover(self.root)
        return features.Registry(docs, {k: {} for k in docs}, 12)

    def test_drop_in_adapter(self):
        folder = self.add("fixture", provides={"Example": "1"}, env={"DM_DEMO": 1},
                          sources={"demo.h": "dm/host/demo.h"}, gates=[31])
        (folder / "demo.h").write_text("/* fixture */")
        (folder / "hooks.py").write_text("""
def observers(main_text, ctx):
    return [(4, 31, '00000000', 'fixture observer')]

def cuts(main_text, ctx):
    return [(0, '00000000', '01010101', 'fixture cut')]

def content(mod, ctx):
    ctx['demo'] = ctx['phase']

def host_sources(mod, ctx):
    return {'dm/host/generated.h': ctx['demo']}

def check(app, ctx):
    ctx['proof']['checked'] = True
""")
        reg = self.registry()
        self.assertEqual(reg.mods, {"Example": {"version": "1"}})
        self.assertEqual(reg.env, {"DM_DEMO": 1})
        self.assertEqual([len(x) for x in reg.arm(bytes(8))], [1, 1])
        ctx = reg.content(None, "catalog", ios=False)
        self.assertEqual(reg.host_sources(None, ctx), {"dm/host/demo.h": "/* fixture */",
                                                      "dm/host/generated.h": "catalog"})
        proof = {}
        reg.check(None, b"", proof)
        self.assertTrue(proof["checked"])
        with self.assertRaisesRegex(ValueError, "未登记"):
            mac_arm.expected(reg)
        with self.assertRaisesRegex(ValueError, "original bytes"):
            reg.arm(b"other123")

    def test_gate_conflict(self):
        self.add("one", gates=[17])
        self.add("two", gates=[17])
        with self.assertRaisesRegex(ValueError, "duplicate gate"):
            self.registry()

    def test_overlap(self):
        for key in ("first", "second"):
            (self.add(key) / "hooks.py").write_text(
                "def cuts(main_text, ctx): return [(0, '00000000', '01010101', 'cut')]")
        with self.assertRaisesRegex(ValueError, "overlap"):
            self.registry().arm(bytes(4))

    def test_requires_and_conflicts(self):
        self.add("one", requires=["two"])
        with self.assertRaisesRegex(ValueError, "missing dependencies"):
            self.registry()
        self.add("two", conflicts=["one"])
        with self.assertRaisesRegex(ValueError, "conflicts"):
            self.registry()

    def test_wrong_build(self):
        self.add("one", target=dict(title=TITLE, versions=[]))
        with self.assertRaisesRegex(ValueError, "不支持"):
            self.registry()

    def test_dml_diagnostics(self):
        with patch.object(features, "MODS", {}):
            with self.assertRaisesRegex(ValueError, "未启用.*song-id"):
                features.dependency("SongIDPatch")
        with self.assertRaisesRegex(ValueError, "Missing.*song-limit"):
            features.dependency("Missing")
        self.assertIn("song-id", features.dll_message(["SongIDPatch.dll"], "sample"))

    def test_content_and_parameters(self):
        self.add("test-width", kind="content", when={"spriteSetBits": 13})
        docs = features.discover(self.root)
        self.assertFalse(features.Registry(docs, {}, 12).active)
        self.assertIn("test-width", features.Registry(docs, {}, 13).active)
        with self.assertRaisesRegex(ValueError, "自动启用"):
            self.registry()
        with self.assertRaisesRegex(ValueError, "vsync"):
            features.presentation(dict(version="1.4.7", vsync=1, framerate=120))

    def test_device_content(self):
        folder = self.add("names", kind="content", when={"device": True}, gates=[19])
        (folder / "hooks.py").write_text(
            "def observers(main_text, ctx): return [(0, 275, '00000000', 'name')]")
        docs = features.discover(self.root)
        wide = features.Registry(docs, {}, 13)
        device = features.Registry(docs, {}, 13, device=True)
        self.assertFalse(features.Registry(docs, {}, 12).active)
        self.assertFalse(wide.active)
        self.assertIn("names", device.active)
        self.assertEqual(device.arm(bytes(4))[0], [(0, 275, "00000000", "name")])
        self.assertNotEqual(device.fingerprint(), wide.fingerprint())
        self.add("invalid", kind="content", when={"device": False})
        with self.assertRaisesRegex(ValueError, "device true"):
            features.discover(self.root)

    def test_motion_step_only_with_whole_ticks(self):
        docs = {key: features.AVAILABLE[key] for key in ("high-frame-rate", "motion-step")}
        frame = {"vsync": True, "framerate": 60}
        enabled = {"high-frame-rate": frame, "motion-step": {}}
        self.assertEqual(features.Registry(docs, enabled, 12).arm(b""), ([], []))

        frame["framerate"] = 120
        registry = features.Registry(docs, enabled, 12)
        rows = hook_rows("cut", "motion-step")
        self.assertEqual(len(rows), 3)
        text = bytearray(max(at for at, *_ in rows) + 4)
        for at, before, *_ in rows:
            text[at:at + 4] = bytes.fromhex(before)
        cuts = registry.arm(text)[1]
        self.assertEqual(cuts[-3:], [(at, before, "00102e1e", why) for at, before, _, why in rows])

    def test_locked_combinations(self):
        self.assertEqual(mac_arm.destination(features.DEVICE), mac_arm.DEVICE)
        for registry, key in (
            (features.REGISTRIES[12], "0b88ac2adb060ea2f17bd35579642c199760d89921d8482348eba03e6a03e182"),
            (features.REGISTRIES[13], "b75028c02baf2660107c4113b87fd435460cae8bfac51509b431e3fe7add4e20"),
            (features.DEVICE, "134a65d13d2b1ccffc3294e7052d6182cd0dff5268c25b5c05b1a7cf1ef3f26c"),
        ):
            self.assertEqual(registry.fingerprint(), key)
            mac_arm.expected(registry)

    def test_clang_compatibility_does_not_relax_image_digest(self):
        locks = {"roles": {}, "clang": "reference"}
        stamp = dict(main="original", object="pinned")
        report = dict(modules=dict(main=dict(sha256="original")), clang="other", object="changed")
        with patch.object(mac_arm, "LOCKS", locks):
            mac_arm.verify_lock(report, stamp)
            with self.assertRaisesRegex(ValueError, "object"):
                mac_arm.verify_lock(report | dict(clang="reference"), stamp)
            with self.assertRaisesRegex(ValueError, "main.patched.bin"):
                mac_arm.verify_lock(report, stamp | dict(main="unexpected"))

    def test_versioned_dependency(self):
        features.dependency("SongLimitPatch 1.1")
        with self.assertRaisesRegex(ValueError, "SongLimitPatch 2.0"):
            features.dependency("SongLimitPatch 2.0")

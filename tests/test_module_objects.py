import os
import struct
import unittest

from pjdios.module_objects import _append_objects, _append_textures, _obj, _tex


def fixture_obj():
    b = bytearray(b"\0" * 20)

    def s(v):
        p = len(b)
        b.extend(v.encode() + b"\0")
        return p

    name, obj, tex, arc, mesh = map(s, ["OLD", "old_obj.bin", "old_tex.bin", "old.farc", "OLD_MESH"])
    so = len(b)
    b.extend(struct.pack("<9I", name, 10, obj, tex, arc, 0, 0, 0, 0))
    mo = len(b)
    b.extend(struct.pack("<HHI", 4, 10, mesh))
    struct.pack_into("<5I", b, 0, 1, 10, so, 1, mo)
    return bytes(b)


def fixture_tex():
    b = bytearray(b"\0" * 8)
    p = len(b)
    b.extend(b"OLD_TEX\0")
    off = len(b)
    b.extend(struct.pack("<II", 4, p))
    struct.pack_into("<II", b, 0, 1, off)
    return bytes(b)


class MergeTests(unittest.TestCase):
    def test_object_readback_and_alias(self):
        old = fixture_obj()
        new = _append_objects(
            old,
            [(11, "NEW", "new_obj.bin", "new_tex.bin", "new.farc", [(7, "NEW_MESH"), (7, "NEW_ALIAS")])],
        )
        before = _obj(old)
        after = _obj(new)
        self.assertEqual(after[1][0], before[1][0])
        self.assertEqual(after[2][0], before[2][0])
        self.assertEqual(after[2][1:], [(7, 11, "NEW_MESH"), (7, 11, "NEW_ALIAS")])
        self.assertEqual(new[20 : len(old)], old[20:])

    def test_collision_rejected(self):
        old = fixture_obj()
        for ident, name, mesh in [
            (10, "NEW", "NEW_MESH"),
            (11, "old", "NEW_MESH"),
            (11, "NEW", "old_mesh"),
        ]:
            with self.subTest(ident=ident, name=name, mesh=mesh), self.assertRaises(ValueError):
                _append_objects(old, [(ident, name, "o", "t", "a", [(1, mesh)])])
        for value in [[(4, "NEW")], [(5, "old_tex")], [(5, "A"), (5, "B")]]:
            with self.assertRaises(ValueError):
                _append_textures(fixture_tex(), value)

    def test_texture_preservation(self):
        old = fixture_tex()
        new = _append_textures(old, [(9, "NEW_TEX")])
        self.assertEqual(_tex(new), [(4, "OLD_TEX"), (9, "NEW_TEX")])
        self.assertEqual(new[8 : len(old)], old[8:])

    def test_bad_offsets(self):
        with self.assertRaises(ValueError):
            _obj(b"\0" * 20)
        with self.assertRaises(ValueError):
            _tex(b"\0" * 8)

    @unittest.skipUnless(os.environ.get("PJD_MODULE_OBJECTS_REAL") == "1", "private input opt-in")
    def test_real_inputs(self):
        from pjdios.common import NS
        from pjdios.module_objects import _P, merge_objects

        output, report = merge_objects()
        base = NS / "game/romfs/rom_switch/rom/objset"
        old = _obj((base / "obj_db.bin").read_bytes())
        new = _obj(output[_P + "obj_db.bin"])
        oldtex = _tex((base / "tex_db.bin").read_bytes())
        newtex = _tex(output[_P + "tex_db.bin"])
        self.assertEqual(new[1][: len(old[1])], old[1])
        self.assertEqual(new[2][: len(old[2])], old[2])
        self.assertEqual(newtex[: len(oldtex)], oldtex)
        self.assertEqual(
            (
                len(output),
                len(new[1]) - len(old[1]),
                len(new[2]) - len(old[2]),
                len(newtex) - len(oldtex),
            ),
            (14, 12, 67, 184),
        )
        self.assertEqual(len(report["shared_textures"]), 23)
        self.assertEqual(len(report["face_pairs"]), 12)
        self.assertEqual(sum(p == 3824 and i in (140, 161) for i, p, _ in new[2]), 4)


if __name__ == "__main__":
    unittest.main()

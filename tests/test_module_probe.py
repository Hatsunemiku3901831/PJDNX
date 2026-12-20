import gzip
import struct
import unittest

from pjdios.module_probe import module_rows, object_db, properties


def make_farc(entries, compressed=True):
    signature = b"FArC" if compressed else b"FArc"
    entry_fmt = ">3I" if compressed else ">2I"
    offset = 12 + sum(len(k) + 1 + struct.calcsize(entry_fmt) for k in entries)
    header = signature + struct.pack(">2I", offset - 8, 1)
    contents = b""
    for key, raw in entries.items():
        stored = gzip.compress(raw, mtime=0) if compressed else raw
        fields = (
            (offset + len(contents), len(stored), len(raw))
            if compressed
            else (offset + len(contents), len(stored))
        )
        header += key.encode() + b"\0" + struct.pack(entry_fmt, *fields)
        contents += stored
    return header + contents


class ModuleProbeTest(unittest.TestCase):
    def test_same_costume_label_across_characters(self):
        rows = properties(
            b"module.2.chara=NERU\nmodule.2.cos=COS_10461\nmodule.7.chara=SAKINE\nmodule.7.cos=COS_10461\n"
        )
        self.assertEqual(
            [(row["index"], row["chara"]) for row in module_rows(rows)], [(2, "NERU"), (7, "SAKINE")]
        )

    def test_object_alias_resolves_archive_and_mesh(self):
        blob = bytearray(64)
        struct.pack_into("<5I", blob, 0, 1, 91, 20, 1, 56)
        offsets = []
        for name in (b"FACE_ALIAS", b"other_obj.bin", b"other_tex.bin", b"other.farc", b"FACE_MESH"):
            offsets.append(len(blob))
            blob.extend(name + b"\0")
        name, obj, tex, arc, mesh = offsets
        struct.pack_into("<5I", blob, 20, name, 91, obj, tex, arc)
        struct.pack_into("<HHI", blob, 56, 7, 91, mesh)
        hit = object_db(bytes(blob), {"FACE_ALIAS"})["FACE_ALIAS"]
        self.assertEqual(hit["archive"], "other.farc")
        self.assertEqual(hit["objects"], [{"id": 7, "name": "FACE_MESH"}])
        self.assertEqual(object_db(bytes(blob), set(), {91}), {"FACE_ALIAS": hit})


if __name__ == "__main__":
    unittest.main()

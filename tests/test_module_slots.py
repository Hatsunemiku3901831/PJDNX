import struct
import unittest

from pjdios.module_slots import (
    append_text_rows,
    object_index,
    plain_string_array,
    plan_name_update,
)


def string_fixture(slots=2000, entries=None):
    pool = bytearray(b"BLANK\0")
    offsets = [4 * slots] * slots
    for index, value in (entries or {}).items():
        offsets[index] += len(pool)
        pool.extend(value.encode("utf-8") + b"\0")
    return struct.pack(f"<{slots}I", *offsets) + pool


class ModuleSlotsTest(unittest.TestCase):
    def test_name_dry_run_preserves_the_shared_blank(self):
        source = string_fixture(entries={850: "Original module", 881: "Original glasses"})
        report = plan_name_update(source, {769: "GUMI", 770: "IA"}, {0}, {743: "IA hair"})
        self.assertEqual([r["index"] for r in report["changes"]], [989, 990, 1624])
        self.assertEqual({r["old_pointer"] for r in report["changes"]}, {8000})
        self.assertEqual({r["old_alias_count"] for r in report["changes"]}, {1998})
        self.assertEqual(report["source"]["bytes"], len(source))
        offsets, names = plain_string_array(source)
        self.assertEqual(names[offsets[881]], "Original glasses")
        self.assertEqual(names[offsets[989]], "BLANK")

    def test_name_checks_other_numeric_namespace_and_range(self):
        source = string_fixture()
        with self.assertRaisesRegex(ValueError, "used by customize"):
            plan_name_update(source, {769: "GUMI"}, {108})
        with self.assertRaisesRegex(ValueError, "module ID outside"):
            plan_name_update(source, {2004: "IA"}, set())
        with self.assertRaisesRegex(ValueError, "name slot outside"):
            plan_name_update(source, {}, set(), {1286: "IA hair"})
        with self.assertRaisesRegex(ValueError, "customize name collision"):
            plan_name_update(source, {769: "GUMI"}, set(), {108: "Glasses"})

    def test_nonblank_or_invalid_string_table_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "slot occupied"):
            plan_name_update(string_fixture(entries={989: "Existing"}), {769: "GUMI"}, set())
        with self.assertRaisesRegex(ValueError, "string offset"):
            string_array = bytearray(string_fixture())
            struct.pack_into("<I", string_array, 4, 1)
            plain_string_array(string_array)

    def test_object_name_aliases_remain_distinct(self):
        blob = bytearray(108)
        struct.pack_into("<5I", blob, 0, 2, 92, 20, 2, 92)
        names = {}
        for s in (b"SAME", b"mesh", b"file.farc"):
            names[s] = len(blob)
            blob.extend(s + b"\0")
        for i, id_value in enumerate((91, 92)):
            struct.pack_into(
                "<5I", blob, 20 + 36 * i, names[b"SAME"], id_value, 0, 0, names[b"file.farc"]
            )
            struct.pack_into("<HHI", blob, 92 + 8 * i, 7 + i, id_value, names[b"mesh"])
        groups, ids = object_index(bytes(blob))
        self.assertEqual([e["id"] for e in groups["SAME"]], [91, 92])
        self.assertEqual(ids[92][0]["meshes"], {"mesh": [8]})

    def test_additive_table_simulation(self):
        source = {"cos.length": "1", "cos.0.id": "5", "cos.0.item.0": "30", "unrelated": "kept"}
        table = append_text_rows(source, [("cos", "cos.length", "id", [{"id": "8", "item.0": "40"}])])
        self.assertEqual(table["appended"], [{"group": "cos", "row": 1, "id": "8"}])
        self.assertEqual(table["original_keys_checked"], 3)
        self.assertEqual(source["cos.length"], "1")
        with self.assertRaisesRegex(ValueError, "duplicate cos ID"):
            append_text_rows(source, [("cos", "cos.length", "id", [{"id": "5"}])])


if __name__ == "__main__":
    unittest.main()

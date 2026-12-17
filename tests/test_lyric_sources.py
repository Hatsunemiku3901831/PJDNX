import hashlib
import json
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from pjdios import lyric_sources as ls


def chart(index=1):
    words = [
        0x14050921,
        1,
        0,
        25,
        58,
        1200,
        6,
        1,
        120000,
        86000,
        150,
        220000,
        500,
        -2,
        1,
        100,
        24,
        index,
        -1,
        1,
        200,
        24,
        0,
        -1,
        1,
        1000,
        32,
        0,
    ]
    return struct.pack(f"<{len(words)}i", *words)


class SourceTests(unittest.TestCase):
    def test_exact_bytes_and_escape(self):
        data = b"pv_001.lyric.001= a \xe6\xad\x8c \r\npv_001.lyric_en.001=a\\nb\n"
        rows, issues = ls.parse_bytes(data)
        self.assertEqual(issues, {})
        self.assertEqual(rows[1]["lyric.001"][0][1], b" a \xe6\xad\x8c ")
        report = ls.describe_fields(rows[1])
        item = next(x for x in report if x["language"] == "lyric_en")
        self.assertEqual(item["escapes"][0]["sequence_hex"], "5c6e")
        self.assertEqual(item["sha256"], hashlib.sha256(b"a\\nb").hexdigest())

    def test_malformed_and_duplicate(self):
        rows, issues = ls.parse_bytes(b"pv_001.lyric.047text\npv_001.lyric.001=A\npv_001.lyric.001=B\n")
        self.assertEqual(issues[1][0]["suspected_index"], 47)
        self.assertEqual(len(rows[1]["lyric.001"]), 2)
        result = ls._compare(ls.describe_fields(rows[1]), [], {1}, rows[1], {})
        self.assertEqual(result["ambiguous"], [{"language": "lyric", "index": 1}])

    def test_comparison_checks_bytes_not_just_hash(self):
        a, _ = ls.parse_bytes(b"pv_001.lyric.001=AAA\n")
        b, _ = ls.parse_bytes(b"pv_001.lyric.001=BBB\n")
        x, y = ls.describe_fields(a[1]), ls.describe_fields(b[1])
        y[0]["sha256"] = x[0]["sha256"]
        result = ls._compare(x, y, {1}, a[1], b[1])
        self.assertEqual(len(result["different"]), 1)

    def test_scoped_nonjp_escape_and_external_conflict(self):
        base = Path("private/lyric-sources")
        base.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=base) as tmp:
            root = Path(tmp)
            pack = root / "mods/EdenFakePack"
            (pack / "rom/script").mkdir(parents=True)
            db = (
                b"pv_001.difficulty.easy.length=1\n"
                b"pv_001.difficulty.easy.0.script_file_name=rom/script/pv_001_easy.dsc\n"
                b"pv_001.lyric.001=valid\n"
                b"pv_001.lyric_en.001=one\\ntwo\n"
            )
            (pack / "rom/mod_pv_db.txt").write_bytes(db)
            (pack / "rom/script/pv_001_easy.dsc").write_bytes(chart())
            private = root / "private"
            (private / "eden").mkdir(parents=True)
            (private / "eden/inventory.json").write_text(
                json.dumps(
                    {
                        "local_eden_packages": [
                            {"package": "EdenFakePack", "pv_database": {"sha256": ls.sha(db)}}
                        ]
                    }
                )
            )
            probe = root / "probe.json"
            meta = {
                "catalogs": [{"pack": "EdenFakePack", "pv": 1, "source_sha256": ls.sha(db)}],
                "external": {},
            }
            probe.write_text(json.dumps(meta))
            with patch.object(ls, "EDEN_PACKS", ("EdenFakePack",)), patch.object(ls, "PRIVATE", private):
                first = ls.audit(root / "mods", probe)["songs"][0]
                self.assertTrue(first["nonjp_only_escapes"])
                self.assertTrue(first["assessment"].startswith("inline Japanese"))
                ext = b"pv_001.lyric.001=different\n"
                (pack / "rom/lyrics.txt").write_bytes(ext)
                meta["external"]["EdenFakePack"] = {"sha256": ls.sha(ext)}
                probe.write_text(json.dumps(meta))
                second = ls.audit(root / "mods", probe)["songs"][0]
                self.assertTrue(second["assessment"].startswith("requires"))
                self.assertEqual(second["referenced_external_jp_different_or_only"][0]["index"], 1)
                (pack / "rom/lyrics.txt").unlink()
                db2 = db + b"pv_001.lyric.150=also_valid\n"
                (pack / "rom/mod_pv_db.txt").write_bytes(db2)
                (pack / "rom/script/pv_001_easy.dsc").write_bytes(chart(150))
                (private / "eden/inventory.json").write_text(
                    json.dumps(
                        {
                            "local_eden_packages": [
                                {"package": "EdenFakePack", "pv_database": {"sha256": ls.sha(db2)}}
                            ]
                        }
                    )
                )
                meta["external"] = {}
                meta["catalogs"][0]["source_sha256"] = ls.sha(db2)
                probe.write_text(json.dumps(meta))
                third = ls.audit(root / "mods", probe)["songs"][0]
                self.assertEqual(third["used_jp_ids_out_of_range"], [150])
                self.assertTrue(third["assessment"].startswith("requires"))


if __name__ == "__main__":
    unittest.main()

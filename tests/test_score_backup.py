import contextlib
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from pjdios import score_backup as sb


class ScoreBackupTests(unittest.TestCase):
    def setUp(self):
        sb.ROOT.mkdir(parents=True, exist_ok=True)
        self.tmp = tempfile.TemporaryDirectory(prefix="fixture.", dir=sb.ROOT)
        self.root = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def make_db(self, name="source.db"):
        p = self.root / name
        with contextlib.closing(sqlite3.connect(p)) as db:
            db.execute(sb.SCHEMA)
            for i in range(3):
                db.execute(
                    "INSERT INTO extension_jp108 VALUES(?,?,?,?,?)",
                    (f"SYNTHETIC_SECRET_{i}", "PRIVATE_REVISION", "PRIVATE_RULE", i, bytes([i]) * 4592),
                )
            db.commit()
        return p

    def test_backup_restore_and_no_disclosure(self):
        source = self.make_db()
        target = self.root / "backup.db"
        restore = self.root / "restore.db"
        before = source.read_bytes()
        expected = {
            "format": "extension-jp108/1",
            "integrity": "ok",
            "records": 3,
            "modes": {"standard": 1, "practice": 1, "autoplay": 1},
        }
        self.assertEqual(sb.inspect(source), expected)
        self.assertEqual(sb.copy_new(source, target), expected)
        self.assertEqual(sb.copy_new(target, restore), expected)
        self.assertEqual(source.read_bytes(), before)
        with (
            contextlib.closing(sqlite3.connect(source)) as a,
            contextlib.closing(sqlite3.connect(restore)) as b,
        ):
            self.assertEqual(
                a.execute("SELECT * FROM extension_jp108 ORDER BY song").fetchall(),
                b.execute("SELECT * FROM extension_jp108 ORDER BY song").fetchall(),
            )
        summary = json.dumps(sb.inspect(restore))
        for text in ("SYNTHETIC_SECRET", "PRIVATE_REVISION", "PRIVATE_RULE"):
            self.assertNotIn(text, summary)

    def test_existing_target_never_overwritten(self):
        source = self.make_db()
        dest = self.root / "exists.db"
        dest.write_bytes(b"original")
        with self.assertRaisesRegex(ValueError, "already exists"):
            sb.copy_new(source, dest)
        self.assertEqual(dest.read_bytes(), b"original")

    def test_schema_invalid_and_extra_objects(self):
        source = self.make_db()
        with contextlib.closing(sqlite3.connect(source)) as db:
            db.execute("CREATE TABLE unrelated(x)")
            db.commit()
        with self.assertRaisesRegex(ValueError, "schema"):
            sb.inspect(source)
        with self.assertRaises(ValueError):
            sb.copy_new(source, self.root / "reject.db")
        self.assertFalse((self.root / "reject.db").exists())
        self.assertNotEqual(
            sb._normalize("CHECK(typeof(data)='b lob')"), sb._normalize("CHECK(typeof(data)='blob')")
        )

    def test_invalid_records(self):
        for field, value in (("song", ""), ("revision", ""), ("rules", "x\0y"), ("mode", 3)):
            source = self.make_db(field + ".db")
            with contextlib.closing(sqlite3.connect(source)) as db:
                db.execute(f"UPDATE extension_jp108 SET {field}=? WHERE mode=0", (value,))
                db.commit()
            with self.assertRaisesRegex(ValueError, "invalid extension record"):
                sb.inspect(source)
        p = self.make_db("bad-payload.db")
        with contextlib.closing(sqlite3.connect(p)) as db:
            db.execute("PRAGMA ignore_check_constraints=ON")
            db.execute("UPDATE extension_jp108 SET data=x'1234' WHERE mode=0")
            db.commit()
        with self.assertRaises(ValueError):
            sb.inspect(p)

    def test_bad_file_and_sidecars(self):
        source = self.make_db()
        side = Path(str(source) + "-wal")
        side.write_bytes(b"fixture")
        with self.assertRaisesRegex(ValueError, "sidecars"):
            sb.inspect(source)
        side.unlink()
        bad = self.root / "bad.db"
        bad.write_bytes(b"broken")
        with self.assertRaises(sqlite3.DatabaseError):
            sb.inspect(bad)
        with self.assertRaises(ValueError):
            sb.inspect(self.root / "absent.db")

    def test_failed_verification_cleans_only_new_target(self):
        source = self.make_db()
        dest = self.root / "partial.db"
        original = sb._inspect
        calls = 0

        def check(db):
            nonlocal calls
            calls += 1
            if calls == 2:
                raise ValueError("injected")
            return original(db)

        with patch.object(sb, "_inspect", side_effect=check):
            with self.assertRaisesRegex(ValueError, "injected"):
                sb.copy_new(source, dest)
        self.assertFalse(dest.exists())
        self.assertEqual(sb.inspect(source)["records"], 3)

    def test_live_wal_rejected(self):
        source = self.make_db("wal.db")
        with contextlib.closing(sqlite3.connect(source)) as db:
            self.assertEqual(db.execute("PRAGMA journal_mode=WAL").fetchone()[0].lower(), "wal")
            db.execute(
                "INSERT INTO extension_jp108 VALUES(?,?,?,?,?)", ("new", "rev", "rule", 0, b"n" * 4592)
            )
            db.commit()
            self.assertTrue(Path(str(source) + "-wal").exists())
            with self.assertRaisesRegex(ValueError, "sidecars"):
                sb.inspect(source)

    def test_changed_source_failure_removes_new_output(self):
        source = self.make_db()
        dest = self.root / "changed.db"
        with patch.object(sb, "_confirm_source", side_effect=ValueError("changed")):
            with self.assertRaisesRegex(ValueError, "changed"):
                sb.copy_new(source, dest)
        self.assertFalse(dest.exists())

    def test_destination_outside_root_rejected(self):
        source = self.make_db()
        with self.assertRaisesRegex(ValueError, "inside"):
            sb.copy_new(source, sb.ROOT.parent / "not-allowed.db")


if __name__ == "__main__":
    unittest.main()

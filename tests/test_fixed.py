"""Synthetic contracts for the Windows packer and locked input boundary."""

import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from pjdios.common import PRIVATE, inventory, stage
from pjdios.eden import parse_catalog


class FixedTests(unittest.TestCase):
    def setUp(self):
        PRIVATE.mkdir(exist_ok=True)
        d = tempfile.TemporaryDirectory(dir=PRIVATE)
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        self.dest = self.root / "products/MOD"

    def test_staging_rollback_and_links(self):
        with stage(self.dest) as tmp:
            (tmp / "version").write_text("original")
        with self.assertRaises(RuntimeError), stage(self.dest) as tmp:
            (tmp / "version").write_text("changed")
            raise RuntimeError("failed revalidation")
        self.assertEqual((self.dest / "version").read_text(), "original")
        rename = Path.rename

        def fail_publish(path, target):
            if path.name == "new":
                raise OSError("publish failed")
            return rename(path, target)

        with (
            patch.object(Path, "rename", fail_publish),
            self.assertRaisesRegex(OSError, "publish failed"),
        ):
            with stage(self.dest) as tmp:
                (tmp / "version").write_text("broken")
        self.assertEqual((self.dest / "version").read_text(), "original")
        with self.assertRaises(ValueError), stage(self.root / ".." / "unsafe"):
            pass
        try:
            os.symlink(self.dest / "version", self.dest / "symlink")
        except OSError:
            return  # Windows account may lack link creation privileges.
        with self.assertRaises(ValueError):
            list(inventory(self.dest))

    def test_diagnostics_have_local_scope_only_when_owner_known(self):
        _, _, bad = parse_catalog(b"pv_123.bad\npv_no_id\n", self.root)
        self.assertEqual(bad[0]["pv"], 123)
        self.assertNotIn("pv", bad[1])

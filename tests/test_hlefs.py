"""Merged RomFS listing expectations using small synthetic observations."""

import unittest

from tests.hlefs.merged import verify_visible


class MountedView(unittest.TestCase):
    def setUp(self):
        self.base = {"rom:/dir/table": ("image", 3, "old"), "aoc1:/table": ("image", 5, "dlc")}
        self.mod = {"rom:/dir/table": ("overlay", 4, "new"), "rom:/dir/song": ("overlay", 8, "chart")}
        self.files = [
            "overlay\t4\tnew\trom:/dir/table",
            "overlay\t8\tchart\trom:/dir/song",
            "dir\t2\t-\trom:/dir",
            "dir\t1\t-\trom:/",
            "image\t5\tdlc\taoc1:/table",
            "dir\t1\t-\taoc1:/",
        ]

    def test_override_not_counted_twice_or_applied_to_other_mount(self):
        r = verify_visible(self.files, self.base, self.mod)
        self.assertEqual((r["mounts"], r["files"], r["directories"], r["bytes"]), (2, 3, 3, 17))
        self.assertEqual(r["overrides"], ["rom:/dir/table"])
        self.assertEqual((r["imageFiles"], r["overlayFiles"]), (1, 2))

    def test_fallback_or_right_bytes_wrong_mount(self):
        for bad in ["image\t3\told\trom:/dir/table", "image\t4\tnew\trom:/dir/table"]:
            with self.assertRaisesRegex(ValueError, "FS mismatch"):
                verify_visible([bad, *self.files[1:]], self.base, self.mod)

    def test_pagination_and_counts(self):
        with self.assertRaisesRegex(ValueError, "duplicate"):
            verify_visible([*self.files, self.files[0]], self.base, self.mod)
        with self.assertRaisesRegex(ValueError, "missing"):
            verify_visible(self.files[1:], self.base, self.mod)
        with self.assertRaisesRegex(ValueError, "directory tree"):
            verify_visible(self.files[:-1], self.base, self.mod)
        self.files[2] = "dir\t3\t-\trom:/dir"
        with self.assertRaisesRegex(ValueError, "directory tree"):
            verify_visible(self.files, self.base, self.mod)

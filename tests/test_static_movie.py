import unittest
from fractions import Fraction
from pathlib import Path
from unittest.mock import patch

from pjdios import static_movie as sm


class StaticTests(unittest.TestCase):
    def test_duration_ceil(self):
        self.assertEqual(sm._frames(Fraction(1, 3), 20000), 10)
        self.assertEqual(sm._frames(Fraction(1, 3), 100001), 31)
        with self.assertRaises(ValueError):
            sm._frames(Fraction(1), 0)

    def test_bad_archive(self):
        with patch.object(Path, "read_bytes", return_value=b"bad"):
            with self.assertRaises(ValueError):
                sm._cover(Path("bad"))

    def test_failure_does_not_stage(self):
        with (
            patch.object(sm, "_cover", side_effect=ValueError("bad")),
            patch.object(sm, "stage") as stage,
        ):
            with self.assertRaises(ValueError):
                sm.prepare(Path("bad"), Path("x"), 100, sm.PRIVATE / "media" / "fixture")
            stage.assert_not_called()


if __name__ == "__main__":
    unittest.main()

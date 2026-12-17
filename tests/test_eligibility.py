import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from pjdios import eligibility as e


class EligibilityTests(unittest.TestCase):
    def test_active_respects_length(self):
        song = {
            "difficulty.easy.length": "0",
            "difficulty.easy.0.script_file_name": "rom/script/a.dsc",
            "difficulty.hard.length": "1",
            "difficulty.hard.0.script_file_name": "rom/script/b.dsc",
        }
        active = e._active(song)
        self.assertNotIn("difficulty.easy.0.script_file_name", active)
        self.assertIn("difficulty.hard.0.script_file_name", active)

    def test_zero_with_metadata_or_file_never_safe(self):
        (e.PRIVATE / "eligibility").mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=e.PRIVATE / "eligibility") as t:
            root = Path(t)
            (root / "rom/script").mkdir(parents=True)
            s = {"difficulty.easy.length": "0", "difficulty.easy.0.level": "PV_LV_03_0"}
            self.assertFalse(e._zero(s, root, 123)[0]["safe_remove"])
            (root / "rom/script/pv_123_easy.dsc").write_bytes(b"fixture")
            s["difficulty.easy.0.level"] = "0"
            self.assertFalse(e._zero(s, root, 123)[0]["safe_remove"])

    def test_rejection_group(self):
        self.assertEqual(
            e._category("x: unsupported field or dependency another_song.3.name=a"),
            "unsupported field: another_song.#.name",
        )


if __name__ == "__main__":
    unittest.main()

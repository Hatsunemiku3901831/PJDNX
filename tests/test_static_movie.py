import unittest
from fractions import Fraction
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

from PIL import Image

from pjdios import static_movie as sm
from pjdios.common import MACOS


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

    def test_generated_fixture(self):
        (sm.PRIVATE / "media").mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=sm.PRIVATE / "media") as folder:
            base = Path(folder)
            ogg = base / "test.ogg"
            dest = base / "out"
            cover = base / "cover.farc"
            cover.write_bytes(b"synthetic")
            # Homebrew FFmpeg provides the native stereo Vorbis encoder.
            encoder = (
                ["-ac", "2", "-c:a", "vorbis", "-strict", "experimental"]
                if MACOS else ["-c:a", "libvorbis"]
            )
            sm._run(
                sm.FFMPEG,
                [
                    "-v",
                    "error",
                    "-f",
                    "lavfi",
                    "-i",
                    "sine=frequency=440:duration=1",
                    *encoder,
                    ogg,
                ],
            )
            with patch.object(
                sm, "_cover", return_value=(Image.new("RGBA", (8, 8), (255, 0, 0, 255)), "SONG_JK_TEST")
            ):
                result = sm.prepare(cover, ogg, 105000, dest)
            self.assertEqual(result["frames"], 32)
            self.assertEqual(sm.verify(dest / "movie.mp4", ogg, 105000)["frames"], 32)
            original = (dest / "movie.mp4").read_bytes()
            with patch.object(sm, "_cover", side_effect=ValueError("bad")):
                with self.assertRaises(ValueError):
                    sm.prepare(cover, ogg, 105000, dest)
            self.assertEqual((dest / "movie.mp4").read_bytes(), original)


if __name__ == "__main__":
    unittest.main()

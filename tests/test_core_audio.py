"""Synthetic Core/JP pairs. No game inputs are used."""

import unittest

from pjdios.core_audio import add_voices, check_rows

BASE = (
    b"# keep\r\npv_010.bpm=120\r\npv_010.song_file_name=rom/sound/song/pv_010.ogg\r\n"
    b"pv_010.song_name=Ten\r\npv_010.song_name_en=Ten\r\npv_011.unknown=a=b\r\n"
)
ALT = {
    "another_song.length": "2",
    "another_song.0.name": "Ten",
    "another_song.0.name_en": "Ten",
    "another_song.1.name": "Ten reprise",
    "another_song.1.song_file_name": "rom/sound/song/pv_010_alt.ogg",
}
ENTRY = (10, "pv_010_alt.ogg", ALT)


class CoreAudio(unittest.TestCase):
    def test_roundtrip_only_additions(self):
        result, addition = add_voices(BASE, [ENTRY])
        self.assertEqual(len(addition), len(ALT))
        self.assertTrue(result.startswith(b"# keep\r\npv_010.another_song.0.name="))
        self.assertTrue(result.endswith(BASE[8:]))
        with self.assertRaises(ValueError):
            add_voices(result, [ENTRY])

    def test_identity_and_path(self):
        for k, v in [
            ("another_song.0.name", "Other"),
            ("another_song.length", "3"),
            ("another_song.1.song_file_name", "rom/sound/song/pv_011_alt.ogg"),
            ("bpm", "121"),
            ("motion.01", "agent"),
        ]:
            with self.subTest(k=k), self.assertRaises(ValueError):
                add_voices(BASE, [(10, ENTRY[1], {**ALT, k: v})])

    def test_dropped_extra_and_modified_data(self):
        combined, rows = add_voices(BASE, [ENTRY])
        for damaged in (
            combined.replace(b"bpm=120", b"bpm=121"),
            combined.replace(b"length=2", b"length=3"),
            combined + b"pv_010.another_song.length=2\n",
        ):
            with self.assertRaises(ValueError):
                check_rows(damaged, BASE, rows)

    def test_offset_measurements(self):
        try:
            import numpy as np
        except ImportError:
            self.skipTest("needs local analysis environment")
        from pjdios.voice_probe import lags

        a = np.random.default_rng(5).random((5500, 4))
        for shift in (0, -1, 32, -20):
            results = lags(a, np.roll(a, shift, axis=0))
            self.assertEqual([m["lagMs"] for m in results], [10 * shift] * 5)
            self.assertTrue(all(m["correlation"] > 0.8 for m in results))
        silence = np.zeros_like(a)
        self.assertTrue(all(x["correlation"] == 0 for x in lags(silence, silence)))

import unittest

import numpy as np

from pjdios.echo_alignment import features, windows


class AlignmentTests(unittest.TestCase):
    def setUp(self):
        self.rng = np.random.default_rng(607)
        self.signal = self.rng.normal(size=(10000, 4))

    def test_known_delay_and_unrelated(self):
        shifted = np.concatenate((np.zeros((37, 4)), self.signal[:-37]))
        result = windows(self.signal, shifted, count=5)
        self.assertTrue(all(w["lag_ms"] == 370 and w["correlation"] > 0.99 for w in result["windows"]))
        unrelated = windows(self.signal, self.rng.normal(size=self.signal.shape), count=5)
        self.assertTrue(all(w["correlation"] < 0.22 for w in unrelated["windows"]))

    def test_repeated_beat_is_ambiguous(self):
        beat = self.rng.normal(size=(50, 4))
        x = np.tile(beat, (200, 1))
        result = windows(x, x, count=5)
        self.assertTrue(all(w["ambiguous_peak"] for w in result["windows"]))
        self.assertIsNone(result["lag_slope_ms_per_second"])

    def test_drift_is_visible(self):
        axis = np.arange(len(self.signal))
        warped = np.stack([np.interp(axis * 0.995, axis, self.signal[:, i]) for i in range(4)], axis=1)
        result = windows(self.signal, warped, count=5)
        self.assertGreater(result["lag_slope_ms_per_second"], 3)
        self.assertGreater(result["lag_spread_ms"], 200)

    def test_stereo_side_rejects_different_centered_signal(self):
        backing = self.rng.normal(size=240000).astype(np.float32) * 0.1
        vocal1 = self.rng.normal(size=240000).astype(np.float32) * 0.2
        vocal2 = self.rng.normal(size=240000).astype(np.float32) * 0.2
        base = np.stack((vocal1 + backing, vocal1 - backing), axis=1)
        alt = np.stack((vocal2 + backing, vocal2 - backing), axis=1)
        result = windows(features(base)["side"], features(alt)["side"], count=5)
        self.assertTrue(all(w["lag_ms"] == 0 and w["correlation"] > 0.99 for w in result["windows"]))


if __name__ == "__main__":
    unittest.main()

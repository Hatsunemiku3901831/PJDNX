import hashlib
import struct
import unittest
from unittest.mock import patch

from pjdios.module_ids import MOVIE_ACTORS, bind_movie_actor
from pjdios.songs import inspect_dsc


def stream(extra=()):
    words = [
        0x14050921,
        1,
        0,
        25,
        1,
        45000,
        67,
        1,
        68,
        1,
        1,
        15500,
        *extra,
        1,
        85000,
        58,
        1200,
        6,
        1,
        180000,
        140000,
        1000,
        220000,
        500,
        1,
        1,
        330000,
        32,
        0,
    ]
    return struct.pack(f"<{len(words)}i", *words)


class ReviewedSongs(unittest.TestCase):
    def test_empty_time_requires_exact_bytes(self):
        chart = stream()
        with self.assertRaisesRegex(ValueError, "decreasing TIME"):
            inspect_dsc(chart, reviewed_time=True)
        with patch("pjdios.rewind_review.PINS", {"test": hashlib.sha256(chart).hexdigest()}):
            with self.assertRaisesRegex(ValueError, "decreasing TIME"):
                inspect_dsc(chart)
            info = inspect_dsc(chart, reviewed_time=True, movie_only=True)
            self.assertEqual(info["movie_ticks"], [45000])
            self.assertEqual(info["targets"], 1)
            with self.assertRaisesRegex(ValueError, "decreasing TIME"):
                inspect_dsc(stream((24, 1, -1)), reviewed_time=True)

    def test_empty_time_never_with_gameplay(self):
        other = stream((24, 1, -1))
        with patch("pjdios.rewind_review.PINS", {"test": hashlib.sha256(other).hexdigest()}):
            with self.assertRaisesRegex(ValueError, "decreasing TIME"):
                inspect_dsc(other, reviewed_time=True)

    def test_movie_role_matters_and_no_forced_costume(self):
        song = dict(key=MOVIE_ACTORS[865][0], slot=865)
        base = b"pv_865.performer.1.chara=LUK\r\npv_865.performer.1.pv_costume=10451\r\n"
        self.assertEqual(bind_movie_actor(base, song), base.replace(b"10451", b"451"))
        for changed in (base.replace(b"LUK", b"RIN"), base + b"pv_865.performer.1.costume=10451\n"):
            with self.assertRaisesRegex(ValueError, "unreviewed movie actor"):
                bind_movie_actor(changed, song)

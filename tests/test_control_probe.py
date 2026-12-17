import struct
import unittest

from pjdios.control_probe import FORMAT_MAX, GROUPS, inspect_control

NOTE = (6, 1, 240000, 140000, 45000, 220000, 500, -2)


def fixture(*body):
    words = (0x14050921, 1, 0, 25, 67, 1, 68, 1, 58, 1200, *NOTE, *body, 1, 900000, 32, 0)
    return struct.pack(f"<{len(words)}i", *words)


class ControlProbeTests(unittest.TestCase):
    def test_distinct_format_and_header(self):
        info = inspect_control(fixture(), FORMAT_MAX, "hard")
        self.assertEqual(info["finding"], "max-declaration")
        self.assertEqual(info["header"], "0x14050921")
        self.assertIn("differs", info["movie_review"][0])

    def test_mask_and_control_order(self):
        values = []
        for n, group in enumerate(GROUPS):
            values.extend((1, 300000 + 10000 * n))
            for mask, code in group:
                values.extend((26, mask, code))
        chart = fixture(*values)
        info = inspect_control(chart, 0x15122517, "normal")
        self.assertEqual(info["finding"], "mode-normal-pair")
        self.assertEqual(
            [(r["mask"], r["mode"]) for r in info["modes"] if r["normal_bit"]], [(2, 1), (2, 3)]
        )
        self.assertEqual(inspect_control(chart, 0x15122517, "easy")["finding"], "other-mode")
        values[-1] = 9
        self.assertEqual(
            inspect_control(fixture(*values), 0x15122517, "normal")["finding"], "other-mode"
        )

    def test_empty_rewind_is_not_repaired(self):
        data = fixture(1, 90000, 1, 20000, 1, 110000, *NOTE)
        info = inspect_control(data, 0x15122517, "hard")
        self.assertEqual(info["finding"], "empty-rewind")
        self.assertEqual(info["time_issues"][0]["ops"], [])
        self.assertIn("decreasing", info["movie_review"][0])

    def test_time_before_prior_high_watermark_stays_occupied(self):
        data = fixture(1, 90000, 1, 20000, 1, 80000, 24, 2, -1, *NOTE)
        info = inspect_control(data, 0x15122517, "hard")
        self.assertEqual(info["finding"], "occupied-rewind")
        self.assertEqual(info["time_issues"][1]["behind_ticks"], 10000)
        self.assertEqual([item[1] for item in info["time_issues"][1]["ops"]], [24, 6])

    def test_negative_events_and_invalid_stream(self):
        info = inspect_control(fixture(1, -1, *NOTE), 0x15122517, "normal")
        self.assertEqual(info["finding"], "negative-time")
        self.assertEqual(info["time_issues"][0]["tick"], -1)
        for bad in (fixture()[:-4], fixture(107), fixture() + bytes(4), b""):
            with self.assertRaises(ValueError):
                inspect_control(bad, 0x15122517, "normal")

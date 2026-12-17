import struct
import unittest

from pjdios.scene_probe import KEEP, NAMES, REVIEW, SCENE, dry_run

NOTE = (6, 1, 240000, 140000, -90000, 220000, 500, -2)
INTRO = (1, 0, 37, 0, 14, 2, 25, 58, 1250)
FINISH = (1, 200000, 32, 0)


def fixture(*body):
    words = (0x14050921, *INTRO, *body, *FINISH)
    return struct.pack(f"<{len(words)}i", *words)


class SceneTests(unittest.TestCase):
    def test_projection_keeps_timing_lyrics_and_target_runs(self):
        data = fixture(1, 10000, 44, 0, 24, 1, -1, 1, 10000, *NOTE, *NOTE, 1, 11000, 24, 0, -1)
        report = dry_run(data)
        self.assertEqual(report["status"], "chart-dry-run")
        self.assertTrue(report["time_and_commands_equal"])
        self.assertEqual(report["protected_events"][1], 5)
        self.assertEqual(report["protected_events"][24], 2)
        self.assertEqual(report["protected_events"][6], 2)
        self.assertEqual(report["info"]["music_ticks"], 0)
        self.assertNotEqual(report["simulated_sha256"], report["source_sha256"])

    def test_must_not_join_previously_separate_targets(self):
        report = dry_run(fixture(*NOTE, 37, 1, *NOTE))
        self.assertEqual(report["status"], "hold")
        self.assertIn("consecutive TARGET", report["issues"][0])

    def test_non_movie_controls_survive_but_hold(self):
        report = dry_run(fixture(26, 17, 1, 28, 120, 3, *NOTE, 83, 1000, 0))
        self.assertTrue(report["time_and_commands_equal"])
        self.assertEqual(report["status"], "hold")
        for op in (26, 28, 83):
            self.assertEqual(report["protected_events"][op], 1)

    def test_unresolved_or_original_movie_commands_stop_projection(self):
        for event in ((65, 1), (73, 3), (67, 1), (68, 2), (106, 0, 0), (84, 1)):
            with self.subTest(op=event[0]):
                report = dry_run(fixture(*event, *NOTE))
                self.assertEqual(report["status"], "hold")
                self.assertNotIn("simulated_sha256", report)
                self.assertIn(event[0], report["first_offsets"])

    def test_unrecognized_and_decreasing_time_fail(self):
        for data in (fixture(107), fixture(1, 400, 1, 300), fixture(*NOTE)[:-4]):
            with self.assertRaises(ValueError):
                dry_run(data)

    def test_no_ambiguous_rules_and_key_semantics(self):
        self.assertEqual(len(NAMES), len(KEEP) + len(SCENE) + len(REVIEW))
        self.assertTrue({0, 1, 6, 24, 25, 26, 28, 32, 58, 65, 73, 83} <= KEEP.keys())
        self.assertEqual(
            dry_run(fixture(*NOTE))["protected_sha256"],
            dry_run(fixture(44, 0, *NOTE))["protected_sha256"],
        )
        self.assertNotEqual(
            dry_run(fixture(*NOTE))["protected_sha256"],
            dry_run(fixture(1, 1, *NOTE))["protected_sha256"],
        )

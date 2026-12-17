import unittest

from pjdios.lyric_gaps import _missing_context, candidate_consensus, timeline


class GapTests(unittest.TestCase):
    def test_nonzero_missing_is_not_clear_or_empty(self):
        row = {"lyric.002": [(3, b"")], "lyric.003": [(4, b"text")]}
        events = [(4, 10, 0, 7), (16, 20, 1, -1), (28, 25, 2, 2), (40, 50, 3, 3), (52, 60, 0, 7)]
        result = timeline(events, row)
        self.assertEqual(
            [v["status"] for v in result], ["clear", "missing", "empty", "present", "clear"]
        )
        self.assertEqual(result[1]["previous_delta_ticks"], 10)
        self.assertEqual(result[1]["next_delta_ticks"], 5)
        self.assertTrue(result[3]["last_nonzero"])
        self.assertEqual([g["event"]["id"] for g in _missing_context(result)], [1, 2])

    def test_equal_and_nonmonotonic_times_keep_order(self):
        result = timeline([(4, 50, 9, 1), (16, 50, 9, 2), (28, 40, 0, 1)], {})
        self.assertEqual([v["color"] for v in result], [1, 2, 1])
        self.assertEqual(result[1]["previous_delta_ticks"], 0)
        self.assertEqual(result[1]["next_delta_ticks"], -10)
        self.assertTrue(result[1]["last_nonzero"])

    def test_duplicate_is_not_guessed(self):
        result = timeline([(4, 0, 1, 0)], {"lyric.001": [(1, b"a"), (2, b"b")]})
        self.assertEqual(result[0]["status"], "duplicate")

    def test_candidates_require_complete_consensus(self):
        self.assertEqual(candidate_consensus([]), "no_indexed_candidate")
        self.assertEqual(
            candidate_consensus([{"has_missing_key": False}, {"has_missing_key": False}]),
            "all_have_no_missing_keys",
        )
        self.assertEqual(
            candidate_consensus([{"has_missing_key": True}, {"has_missing_key": False}]), "disagree"
        )
        self.assertEqual(
            candidate_consensus([{"has_missing_key": False}, {"error": "bad DSC"}]), "incomplete"
        )


if __name__ == "__main__":
    unittest.main()

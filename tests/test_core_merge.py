import unittest

from pjdios.core_merge import _classify, compare_fields, merge_record, parse_fields


class CoreMergeTests(unittest.TestCase):
    def test_lossless_duplicate_parsing(self):
        src = b"pv_001.song_name=A\npv_001.song_name=B\npv_001.bpm=100\n"
        data, errors = parse_fields(src, "fixture")
        self.assertEqual(errors, [])
        comp = compare_fields(data[1], {"bpm": [{"value": "100", "line": 1}]})
        self.assertIn("song_name", comp["ambiguous"])
        self.assertEqual([x["value"] for x in comp["ambiguous"]["song_name"]["left"]], ["A", "B"])
        self.assertIn("bpm", comp["identical"])

    def test_field_buckets(self):
        def v(x):
            return [{"value": x, "line": 1}]

        a = {"equal": v("v"), "only_a": v("x"), "diff": v("left")}
        b = {"equal": v("v"), "only_b": v("y"), "diff": v("right")}
        diff = compare_fields(a, b)
        for bucket, key in [
            ("identical", "equal"),
            ("left_only", "only_a"),
            ("right_only", "only_b"),
            ("conflict", "diff"),
        ]:
            self.assertIn(key, diff[bucket])

    def test_unapproved_write_rejected_without_mutation(self):
        base = {"title": "A", "mode": "standard"}
        with self.assertRaises(ValueError):
            merge_record(base, {"title": "B"})
        with self.assertRaises(ValueError):
            merge_record(base, {"new": "v"})
        with self.assertRaises(ValueError):
            merge_record(base, {"title": "C"}, overrides={"title": ("A", "B")})
        self.assertEqual(base, {"title": "A", "mode": "standard"})
        out = merge_record(
            base, {"title": "B", "new": "v"}, allowed_additions={"new"}, overrides={"title": ("A", "B")}
        )
        self.assertEqual(out, {"title": "B", "mode": "standard", "new": "v"})

    def test_titles_never_assume_different_work(self):
        self.assertEqual(
            _classify({"song_name": ["Alpha"]}, [{"song_name": ["Beta"]}]),
            "title differs or translated; unresolved",
        )
        self.assertEqual(
            _classify({"song_name": ["Hello / extra"]}, [{"song_name": ["Hello"]}]),
            "same title component, identity candidate",
        )


if __name__ == "__main__":
    unittest.main()

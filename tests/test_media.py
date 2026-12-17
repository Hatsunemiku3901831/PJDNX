import unittest
from decimal import Decimal

from pjdios import media


class MediaTests(unittest.TestCase):
    def test_timeline_comparison(self):
        media._compare([Decimal("0"), Decimal("0.04")], [Decimal("0"), Decimal("0.040001")])
        with self.assertRaises(ValueError):
            media._compare([Decimal("0")], [Decimal("0.04")])
        with self.assertRaises(ValueError):
            media._compare([Decimal("0")], [])

    def test_nonmonotonic(self):
        with self.assertRaises(ValueError):
            media._timeline(
                {"frames": [{"best_effort_timestamp_time": "0"}, {"best_effort_timestamp_time": "0"}]}
            )


if __name__ == "__main__":
    unittest.main()

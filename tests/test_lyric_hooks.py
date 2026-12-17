import struct
import unittest

from pjdios import lyric_hooks as lyric
from pjdios import score_hooks as score


def synthetic_gate():
    # Construct a miniature front-patch layout. No real executable bytes.
    layout = {"PATCH_OFF": "-0x200", "FILE_IMAGE_LEN": "0x100"}
    site, entry, ret = 0x10, -0x180, -0x160
    rows = [[hex(ret), "obs", "273", hex(site)]]
    word = 0xD503201F
    plan = [(site, 273, f"{word:08x}", "fixture")]
    image = bytearray(0x200)
    struct.pack_into("<I", image, site, 0x14000000 | (((entry - site) // 4) & 0x3FFFFFF))
    struct.pack_into("<I", image, 0x180, 0xA9BF7BFD)
    struct.pack_into(
        "<4I", image, 0x19C, 0xD63F03C0, 0xA8C17BFD, word, 0x14000000 | ((site + 4 - (ret + 8)) // 4)
    )
    return image, layout, rows, plan


class LyricHookTests(unittest.TestCase):
    def test_distinct_observers(self):
        combined = lyric.sites() + score.sites()
        self.assertEqual(len({s[0] for s in combined}), 22)
        self.assertEqual(len({s[1] for s in combined}), 22)
        self.assertEqual([s[1] & 255 for s in lyric.sites()], [17] * 7)
        self.assertEqual([s[1] >> 8 for s in lyric.sites()], list(range(1, 8)))

    def test_front_patch_roundtrip(self):
        [record] = lyric.check_replay(*synthetic_gate())
        self.assertEqual((record["entry"], record["resume"]), ("-0x180", "0x14"))

    def test_changed_replay_branches_and_saves(self):
        for offset in (0x10, 0x180, 0x19C, 0x1A0, 0x1A4, 0x1A8):
            image, layout, rows, plan = synthetic_gate()
            image[offset] ^= 1
            with self.subTest(offset=offset), self.assertRaises(ValueError):
                lyric.check_replay(image, layout, rows, plan)

    def test_wrong_or_missing_event(self):
        image, layout, rows, plan = synthetic_gate()
        rows[0][2] = "274"
        for invalid in ([], rows, rows * 2):
            with self.assertRaises(ValueError):
                lyric.check_replay(image, layout, invalid, plan)

    def test_no_event_collapse_for_repeated_or_zero_id(self):
        events = [(8, 0, 1, -1), (24, 0, 1, -2), (40, 1, 0, -1)]
        report = lyric.long_events(events, {1, 0})
        self.assertEqual([e["ticks"] for e in report], [0, 0, 1])
        self.assertEqual([e["color"] for e in report], [-1, -2, -1])
        self.assertEqual([e["next_index"] for e in report], [1, 0, None])
        self.assertEqual([e["operand"] for e in report], [8, 24, 40])

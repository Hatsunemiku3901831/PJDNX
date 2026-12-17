import struct
import unittest

from pjdios.score_hooks import GATE, direct_calls, sites, verify_words


class HookTests(unittest.TestCase):
    def test_calls_forward_backward_and_decoys(self):
        code = struct.pack("<5I", 0x94000002, 0xD503201F, 0xD65F03C0, 0x97FFFFFF, 0x17FFFFFE)
        self.assertEqual(list(direct_calls(code, 8)), [0, 12, 16])

    def test_gate_numbers(self):
        plan = sites()
        self.assertEqual(len({row[0] for row in plan}), 15)
        self.assertEqual([oid >> 8 for _, oid, _, _ in plan], list(range(1, 16)))
        self.assertEqual({oid & 255 for _, oid, _, _ in plan}, {GATE})

    def test_no_unverified_image(self):
        with self.assertRaisesRegex(ValueError, "main"):
            verify_words(bytes(0xD0000))

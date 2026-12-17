import unittest

import numpy as np

from pjdios.jacket_check import nearest, signature


class JacketIdentity(unittest.TestCase):
    def test_order_and_wrong_cover(self):
        a = np.zeros((512, 512, 3), dtype=np.uint8)
        a[:256, :, 1] = 180
        b = a[::-1]
        refs = np.stack([signature(a), signature(b)])
        result = nearest(a, [1, 2], refs, 1)
        self.assertEqual(result["mae"], 0)
        self.assertEqual(result["runnerUp"], 2)
        with self.assertRaisesRegex(ValueError, "closest frame"):
            nearest(b, [1, 2], refs, 1)

    def test_ambiguity_and_static_black_rejected(self):
        black = np.zeros((512, 512, 3), np.uint8)
        refs = np.stack([signature(black), signature(black)])
        with self.assertRaisesRegex(ValueError, "ambiguous"):
            nearest(black, [11, 12], refs, 11)

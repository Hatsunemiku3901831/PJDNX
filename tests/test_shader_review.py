import hashlib
import struct
import unittest

from pjdios.shader_review import (
    _asm_pairs,
    _bnsh_source,
    _expected_spirv_type,
    spirv_images,
)


def inst(op, *args):
    return [((len(args) + 1) << 16) | op, *args]


def words(*items):
    return struct.pack(f"<{len(items)}I", *items)


def textwords(s):
    b = s.encode() + b"\0"
    b += bytes((-len(b)) % 4)
    return struct.unpack(f"<{len(b) // 4}I", b)


def sample_spirv():
    w = [0x07230203, 0x10000, 0, 99, 0]
    w += inst(5, 5, *textwords("fp_t_tcb_8"))
    w += inst(25, 1, 2, 1, 0, 0, 0, 1, 0)
    w += inst(27, 3, 1)
    w += inst(32, 4, 0, 3)
    w += inst(59, 4, 5, 0)
    w += inst(71, 5, 33, 7)
    w += inst(71, 5, 34, 0)
    return words(*w)


def sample_bnsh():
    b = bytearray(0x1100)
    b[:8] = b"BNSH\0\0\0\0"
    b[0x60:0x64] = b"grsc"
    struct.pack_into("<IQ", b, 0x7C, 1, 0xC0)
    struct.pack_into("<Q", b, 0xD0, 0x100)
    struct.pack_into("<Q", b, 0x100 + 40, 0x180)
    struct.pack_into("<QQII", b, 0x188, 0x300, 0x1000, 0x80, 0xA00)
    b[0x300:0x304] = b"\x34\x12\x76\x98"
    struct.pack_into("<I", b, 0x320, 0x880)
    text = b"!!NVfp5.0\nLDC.U64 D0.x, buf14[8];\nTXQ R0.xy, {0,0,0,0}, handle(D0.x), 2D;\n\0"
    b[0x300 + 0x848 : 0x300 + 0x848 + len(text)] = text
    code = bytes(b[0x1000:0x1080])
    ctl = bytes(b[0x300:0xD00])
    return bytes(b), hashlib.sha256(ctl[:0x880] + code).hexdigest()[:16], code[0x30:]


class ShaderReviewTests(unittest.TestCase):
    def test_spirv_texture_and_binding(self):
        images = spirv_images(sample_spirv())
        self.assertEqual(len(images), 1)
        self.assertEqual(
            (images[0]["name"], images[0]["set"], images[0]["binding"]), ("fp_t_tcb_8", 0, 7)
        )
        self.assertEqual(images[0]["image"]["dim"], 1)
        self.assertEqual(_expected_spirv_type(3), {"dim": 1, "arrayed": 0, "multisampled": 0})

    def test_malformed_spirv(self):
        with self.assertRaises(ValueError):
            spirv_images(b"no")
        with self.assertRaises(ValueError):
            spirv_images(words(0x07230203, 0x10000, 0, 100, 0, (4 << 16) | 32, 1, 2))

    def test_exact_adjacency_and_dimension(self):
        blob = (
            b"LDC.U64 D0.x, buf14[8];\nTXQ R0, handle(D0.x), 2D;\n"
            b"LDC.U64 D0.x, buf14[16];\nMOV D0.x, D1.x;\nTXQ R0, handle(D0.x), CUBE;\n"
        )
        hits = _asm_pairs(blob, 100)
        self.assertEqual(len(hits), 1)
        self.assertEqual(
            (hits[0]["buf14_byte_offset"], hits[0]["dimension"], hits[0]["load_offset"]), (8, "2D", 100)
        )

    def test_bnsh_identity_bound_to_job(self):
        blob, key, job = sample_bnsh()
        result = _bnsh_source(blob, key, job)
        self.assertEqual(result["pairs"][0]["buf14_byte_offset"], 8)
        with self.assertRaises(ValueError):
            _bnsh_source(blob, key, job + b"x")
        with self.assertRaises(ValueError):
            _bnsh_source(blob, "bad", job)


if __name__ == "__main__":
    unittest.main()

import gzip
import struct
import unittest

from pjdios.garment_physics import classic_farc, parse_plain_farc2, validate_skin
from pjdios.module_probe import farc

UID = "TEST_ITEM"


def fixture():
    members = [
        ("test_item_action.opd", b"synthetic plain", 0),
        ("test_item_move.opd", b"synthetic repeated " * 32, 2),
    ]
    payload = []
    names = []
    for name, raw, flags in members:
        data = gzip.compress(raw, mtime=0) if flags == 2 else raw
        payload.append((data, len(raw), flags))
        names.append(name.encode() + b"\0")
    size = 24 + sum(len(n) + 16 for n in names)
    pos = 8 + size
    out = bytearray(b"FARC" + struct.pack(">7I", size, 2, 0, 16, 1, len(names), 16))
    for name, (data, raw_size, flags) in zip(names, payload):
        out.extend(name + struct.pack(">4I", pos, len(data), raw_size, flags))
        pos += len(data)
    for data, _, _ in payload:
        out.extend(data)
    return bytes(out)


class PhysicsTests(unittest.TestCase):
    def test_repack_preserves_both_member_types(self):
        entries = parse_plain_farc2(fixture(), UID)
        converted = classic_farc(entries)
        decoded = farc(converted, {e["name"] for e in entries})
        self.assertEqual(decoded["test_item_action.opd"], b"synthetic plain")
        self.assertEqual(decoded["test_item_move.opd"], b"synthetic repeated " * 32)

    def test_reject_encryption_and_corruption(self):
        source = bytearray(fixture())
        struct.pack_into(">I", source, 8, 6)
        with self.assertRaises(ValueError):
            parse_plain_farc2(source, UID)
        source = bytearray(fixture())
        source[-1] ^= 1
        with self.assertRaises(ValueError):
            parse_plain_farc2(source, UID)
        source = bytearray(fixture())
        end = source.index(b"\0", 32)
        struct.pack_into(">I", source, end + 13, 4)
        with self.assertRaises(ValueError):
            parse_plain_farc2(source, UID)

    def test_skin_rows(self):
        self.assertEqual(validate_skin(b"# comment\r\na.node.0=0.5\r\nb.name=joint_1\r\n"), 2)
        with self.assertRaises(ValueError):
            validate_skin(b"a=1\na=2\n")
        with self.assertRaises(ValueError):
            validate_skin(b"not_a_pair\n")


if __name__ == "__main__":
    unittest.main()

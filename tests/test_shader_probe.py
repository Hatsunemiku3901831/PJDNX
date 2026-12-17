import struct
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from pjdios import shader_probe as probe


def fixture(stage="vs", c1=0, early=0, depth=False, key=123):
    prefix = b"BTCDBTCD" + struct.pack(">Q", key) + bytes(0x28)
    code = bytearray(0x100 + c1)
    struct.pack_into("<I", code, 0, 0x12345678)
    struct.pack_into("<I", code, 0x30, 1 | (1 << 10) if stage == "vs" else 2 | (5 << 10))
    struct.pack_into("<I", code, 0x7C, 2 if depth else 0)
    ctl = bytearray(0x730)
    struct.pack_into("<I", ctl, 0, 0x98761234)
    struct.pack_into("<II", ctl, 0x700, 0x100, len(code))
    ctl[0x718] = early
    return prefix + code + ctl


class ProbeTests(unittest.TestCase):
    def test_single_program_extraction_and_c1(self):
        rows = list(probe.records(fixture() + fixture(c1=256, key=124), "vs"))
        self.assertEqual(len(rows), 2)
        job, code = rows[1]
        self.assertEqual(job["key"], "000000000000007c")
        self.assertEqual(job["c1"], "00" * 256)
        self.assertEqual(len(code), 0x200 - 0x30)
        self.assertTrue(job["no_facts"])

    def test_fragment_depth(self):
        for depth in (True, False):
            [(job, _)] = probe.records(fixture("ps", early=1, depth=depth), "ps")
            self.assertEqual(job.get("early_fragment_tests", False), not depth)

    def test_early_fragment_attribute(self):
        attr = "[[ early_fragment_tests ]] "
        entry = "fragment main0_out main0() {}"
        job = {"stage": "ps", "early_fragment_tests": True}
        probe.check_entry("fixture", job, attr + entry)
        with self.assertRaisesRegex(ValueError, "unexpected MSL entry"):
            probe.check_entry("fixture", job, entry)

    def test_reject_stage_bounds_transform_feedback(self):
        tf = bytearray(fixture())
        tf[0x38 + 0x100 + 0x6DC] = 1
        for data in (b"bad", fixture()[:-100], fixture("ps"), fixture(c1=13), tf):
            with self.assertRaises(ValueError):
                list(probe.records(data, "vs"))

    def test_wrong_key_and_duplicate_slot(self):
        line = b"vs_shader.bin\t0\tvertex\t000000000000007c\tfixture\n"
        for rows in (line, line * 2):
            with TemporaryDirectory(dir=Path(__file__).parent) as tmp:
                with self.assertRaisesRegex(ValueError, "duplicate"):
                    probe.jobs_for(
                        {"tables/shader_map.tsv": rows, "pkg/vs_shader.bin": fixture()}, Path(tmp)
                    )

    def test_input_pin(self):
        with TemporaryDirectory(dir=Path(__file__).parent) as tmp:
            (Path(tmp) / "pkg").mkdir()
            (Path(tmp) / "pkg/ps_shader.bin").write_bytes(fixture("ps"))
            with self.assertRaisesRegex(ValueError, "unexpected JP shader input"):
                probe.checked_inputs(Path(tmp))

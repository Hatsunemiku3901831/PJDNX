"""Functional host tests with no private JP or Eden data."""

import unittest

from pjdios import features, fixed
from pjdios.common import hook_rows
from pjdios import ios


class FunctionalMods(unittest.TestCase):
    def test_ensemble_presentation_and_controls(self):
        header = ios.build_header("a" * 64, {"purpose": "fixture"}, 1, True)
        self.assertIn(fixed.fingerprint(features.MODS), header)
        self.assertNotIn("PJD_DM_PRESENT", ios.build_header("b" * 64, {"purpose": "fixture"}, 2, False))
        frame = dict(version="1.4.7", vsync=True, framerate=120)
        self.assertEqual(features.presentation(frame), dict(DM_PRESENT_HZ=120, DM_PRESENT_LINK=2,
                         DM_PRESENT_INTERVAL="display", DM_PRESENT_FIFO=1, DM_FPS_TARGET=0, DM_FRAMEGEN=0))
        for key, value in features.PRESENTATION.items():
            self.assertIn(f'#define PJD_{key} "{value}"', header)
        self.assertEqual(features.presentation(dict(frame, framerate=60))["DM_PRESENT_LINK"], 1)
        for key, value in (("vsync", False), ("framerate", 0), ("framerate", 144)):
            with self.assertRaises(ValueError):
                features.presentation(frame | {key: value})


class NativeFrameClock(unittest.TestCase):
    """Only PJDIOS instructions, a synthetic timer and simulated task memory."""

    def test_fractional_animation_and_logic_ticks(self):
        import struct
        from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM
        from unicorn.arm64_const import UC_ARM64_REG_X19, UC_ARM64_REG_S0, UC_ARM64_REG_S1

        cpu = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
        rows = hook_rows("cut", "high-frame-rate")
        tick, sample, paused = (off for off, *_ in rows)
        cpu.mem_map(tick & -4096, 0x2000)
        state = 0x300000
        cpu.mem_map(state, 0x1000)
        cpu.reg_write(UC_ARM64_REG_X19, state)
        for off, _, code, _ in rows:
            cpu.mem_write(off, bytes.fromhex(code))
        # The intervening JP code writes the raw sample and the capped step.
        # Simulate just the latter store here, without including guest bytes.
        cpu.emu_start(tick, tick + 0x70, count=1)
        cpu.mem_write(state + 12, struct.pack("<f", 1))

        def frame(seconds):
            cpu.reg_write(UC_ARM64_REG_S0, struct.unpack("<I", struct.pack("<f", seconds * 60))[0])
            cpu.emu_start(sample, sample + 0x10)
            step = struct.pack("<I", cpu.reg_read(UC_ARM64_REG_S1))
            cpu.mem_write(state + 0x130, step)
            cpu.emu_start(paused, paused + 0x1c, count=32)
            return struct.unpack("<f", step)[0], struct.unpack("<i", cpu.mem_read(state + 20, 4))[0]

        for hz in (120, 60, 80, 120):
            steps, ticks = zip(*(frame(1 / hz) for _ in range(hz)))
            self.assertAlmostEqual(sum(steps), 60)
            self.assertEqual(sum(ticks), 60)
            if hz == 120:
                self.assertEqual(ticks, (0, 1) * 60)
        cpu.mem_write(state + 2, b"\x01")
        cpu.mem_write(state + 20, bytes(4))
        self.assertEqual(frame(1 / 60), (1, 0))
        cpu.mem_write(state + 2, b"\x00")
        cpu.mem_write(state + 12, bytes(4))
        self.assertEqual(frame(1 / 60), (1, 0))
        cpu.mem_write(state + 12, struct.pack("<f", 1))
        self.assertEqual(frame(1), (10, 10))

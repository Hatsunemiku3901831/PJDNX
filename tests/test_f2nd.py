import struct
import unittest

from pjdios.f2nd import branch_events, sound_bank
from tests.test_module_probe import make_farc


def fixture(effect=0):
    words = [
        0x14050921,
        1,
        0,
        25,
        58,
        1200,
        1,
        500,
        6,
        1,
        140000,
        90000,
        0,
        200000,
        500,
        1,
        1,
        200000,
        65,
        2,
        73,
        effect,
        65,
        0,
        1,
        220000,
        106,
        900,
        1000,
        1,
        300000,
        32,
        0,
    ]
    return struct.pack(f"<{len(words)}i", *words)


def bank(truncate=0):
    body = bytearray(68)
    struct.pack_into("<4s7I", body, 0, b"DIVA", 0, 4, 44100, 4, 0, 0, 2)
    return make_farc(
        {
            "property.txt": b"#synthetic\n1.name=tone\n1.file_name=tone.diva\n1.volume=0.6\nmax=1\n",
            "tone.diva": bytes(body[: 68 - truncate]),
        },
        compressed=False,
    )


class F2ndEffects(unittest.TestCase):
    fields = {"effect_se_name_list.0": "tone", "effect_se_name_list.length": "1"}

    def test_bind_zero_based_event_to_one_based_bank(self):
        clips = sound_bank(bank(), self.fields)["clips"]
        self.assertEqual(clips[0]["samples"], 4)
        self.assertEqual(clips[0]["volume"], "0.6")
        observations = branch_events(fixture(), clips)
        (hit,) = observations["audio"]
        self.assertEqual((hit["tick"], hit["branch"], hit["clip"]), (200000, 2, "tone"))
        self.assertEqual(observations["pse"][0]["branch"], 0)
        self.assertEqual(observations["branches"], {2: 1, 0: 1})

    def test_unresolved_or_incomplete_sound_is_not_accepted(self):
        with self.assertRaisesRegex(ValueError, "DIVA sound header"):
            sound_bank(bank(1), self.fields)
        with self.assertRaisesRegex(ValueError, "identity"):
            sound_bank(bank(), {**self.fields, "effect_se_name_list.0": "wrong"})
        for index in (-1, 1):
            with self.assertRaisesRegex(ValueError, "sound index"):
                branch_events(fixture(index), [{"name": "tone"}])

import struct
import unittest

from pjdios.scene_export import _silent_scene
from pjdios.scene_probe import _trace
from pjdios.songs import inspect_dsc
from pjdios.songs.catalog import _parse
from pjdios.xpack import film_fields, project_chart


def source(extra=(), actions=(8, 9, 1, 3, 8, 9), amp=500):
    words = [0x14050921, 1, 0, 4, 0, 1, 25, 28, 137, 3, *extra]
    for i, action in enumerate(actions):
        words.extend([1, 1000 * i, 26, 2, action])
    words.extend([1, 100000, 58, 1200, 6, 1, 100000, 120000, 500, 300000, amp, 1])
    words.extend([24, 1, -1, 1, 500000, 83, 1000, 0, 1, 600000, 32, 0])
    return struct.pack(f"<{len(words)}i", *words)


class XProjection(unittest.TestCase):
    def test_keep_control_and_actual_note_stream(self):
        original = source()
        projected, report = project_chart(original, 803, "normal")
        self.assertEqual(_trace(original), _trace(projected))
        self.assertEqual(report["bars"], [(0, 137, 3)])
        self.assertEqual(report["fades"], [(100000, 1000, 0)])
        self.assertEqual(inspect_dsc(projected)["movie_ticks"], [0])

    def test_reject_mode_order_branch_audio_and_effects(self):
        for extra in [(65, 1), (73, 0), (43, 0, 1000), (106, 0, 0)]:
            with self.assertRaises(ValueError):
                project_chart(source(extra), 805, "normal")
        with self.assertRaisesRegex(ValueError, "mode order"):
            project_chart(source(actions=(8, 9, 1, 3)), 803, "normal")

    def test_reviewed_movie_and_amplitude(self):
        movie = source((67, 1, 68, 2))
        converted, _ = project_chart(movie, 820, "normal")
        self.assertEqual(_trace(movie), _trace(converted))
        self.assertEqual(inspect_dsc(converted)["opcodes"][68], 1)
        with self.assertRaisesRegex(ValueError, "movie"):
            project_chart(movie, 819, "normal")
        self.assertEqual(project_chart(source(amp=3000), 818, "normal")[1]["amplitude3000"], 1)
        with self.assertRaisesRegex(ValueError, "amplitude"):
            project_chart(source(amp=3000), 805, "normal")

    def test_title_audio_uses_offset(self):
        aet = bytearray(3200)
        struct.pack_into("<I", aet, 0, 3104)
        struct.pack_into("<I", aet, 3104, 3170)
        aet[3170:3175] = b"MAIN\0"
        self.assertEqual(_silent_scene(aet)["audio_count"], 0)
        struct.pack_into("<I", aet, 3104 + 48, 1)
        with self.assertRaisesRegex(ValueError, "audio"):
            _silent_scene(aet)

    def test_cast_metadata_and_vocals_survive(self):
        fields = {
            "motion.01": "source",
            "pv_expression.file_name": "source.bin",
            "performer.num": "1",
            "performer.0.type": "VOCAL",
            "performer.0.size": "NORMAL",
            "performer.0.chara": "LEN",
            "performer.0.pv_costume": "9000",
            "lyric.001": "A=B",
            "another_song.1.song_file_name": "rom/sound/song/pv_816_b.ogg",
            "mdata.flag": "1",
        }
        data, changes = film_fields(816, fields)
        projected = _parse(data, "test")[0][816]
        for key, value in fields.items():
            if key not in changes:
                self.assertEqual(projected[key], value)
        self.assertEqual(projected["performer.0.pv_costume"], "1")
        self.assertEqual(fields["performer.0.pv_costume"], "9000")
        self.assertNotIn("pv_expression.file_name", projected)

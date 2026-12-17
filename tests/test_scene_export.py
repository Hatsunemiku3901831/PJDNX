import struct
import unittest

from pjdios.scene_export import _chart, _movie_fields, _silent_scene, project_song
from pjdios.scene_probe import _trace
from pjdios.songs import extract_song
from pjdios.songs.catalog import _parse


def synthetic_chart(effect=-1):
    words = [0x14050921, 1, 0, 14, 7, 25, 58, 1500, 24, -1, -1, 37, 0]
    if effect >= 0:
        words.extend([43, effect, 500])
    words += [1, 50000, 6, 1, 100000, 140000, 0, 220000, 500, 1, 1, 290000, 32, 0]
    return struct.pack(f"<{len(words)}i", *words)


def synthetic_song():
    return {
        "song_name": "Art test",
        "song_file_name": "rom/sound/song/pv_1201.ogg",
        "se_name": "test_button",
        "bpm": "132",
        "lyric.005": "A=B",
        "difficulty.easy.length": "1",
        "difficulty.easy.0.edition": "0",
        "difficulty.easy.0.version": "2",
        "difficulty.easy.0.level": "PV_LV_03_5",
        "difficulty.easy.0.script_format": "0x15122517",
        "difficulty.easy.0.script_file_name": "rom/script/pv_1201_easy.dsc",
        "performer.num": "1",
        "performer.0.chara": "RIN",
        "performer.0.type": "VOCAL",
        "performer.0.pv_costume": "99",
        "edit": "2",
        "edit_chara_scale": "1",
        "motion.01": "CUSTOM_DANCE",
        "field.01.stage": "CUSTOM_STAGE",
    }


class SceneExportTests(unittest.TestCase):
    def test_unreviewed_source(self):
        with self.assertRaisesRegex(ValueError, "unreviewed"):
            project_song("Synthetic", 1201)

    def test_audio_count_and_layout(self):
        aet = bytearray(88)
        struct.pack_into("<I", aet, 0, 16)
        struct.pack_into("<I", aet, 16, 72)
        aet[72:77] = b"MAIN\0"
        self.assertEqual(_silent_scene(aet)["audio_count"], 0)
        struct.pack_into("<I", aet, 64, 1)
        with self.assertRaisesRegex(ValueError, "audio"):
            _silent_scene(aet)
        with self.assertRaisesRegex(ValueError, "layout|list"):
            _silent_scene(aet[:19])

    def test_fields_preserve_sound_difficulty_text_and_actor(self):
        song = synthetic_song()
        source = "".join(f"pv_1201.{key}={value}\r\n" for key, value in song.items()).encode()
        _, lines = _parse(source, "test")
        fragment, actions = _movie_fields(1201, song, lines)
        checked, refs = extract_song(fragment, 1201, 1201)
        self.assertEqual(checked, fragment)
        projected = _parse(checked, "test")[0][1201]
        for key in song:
            if key.startswith(("difficulty.", "song_", "lyric.", "bpm", "se_name", "performer.0.chara")):
                self.assertEqual(projected[key], song[key])
        self.assertNotIn("edit", projected)
        self.assertEqual(projected["performer.0.pv_costume"], "1")
        self.assertIn("rom/movie/pv_1201.mp4", refs)
        self.assertEqual(
            [row["source_line"] for row in actions if row["source_line"]], list(range(1, len(song) + 1))
        )

    def test_actor_role_change_requires_review(self):
        song = synthetic_song()
        song["performer.0.type"] = "OTHER"
        with self.assertRaisesRegex(ValueError, "roles"):
            _movie_fields(1201, song, [])

    def test_protected_events_and_effect_proof(self):
        source = synthetic_chart()
        song = synthetic_song()
        path = song["difficulty.easy.0.script_file_name"]
        projected, report = _chart(source, path, song, {})
        self.assertEqual(_trace(projected), _trace(source))
        self.assertEqual(source[:4], projected[:4])
        self.assertEqual(report["protected_events"][24], 1)
        with self.assertRaisesRegex(ValueError, "effect"):
            _chart(synthetic_chart(0), path, song, {})
        with self.assertRaisesRegex(ValueError, "effect"):
            _chart(synthetic_chart(1), path, song, {"aet_gam_eff091.bin": {}})

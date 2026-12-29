import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from pjdios import ios_keys
from pjdios.common import NX, PRIVATE, ROOT

HEADER = b"key\tfunction\tnote\n"
KNOWN = {"KeyA", "KeyB"}
SAMPLE = b"KeyA\tCircle\ta\n"


class KeyboardTest(unittest.TestCase):
    def test_aliases_and_notes(self):
        rows = SAMPLE + 'KeyB\tCircle\t"备注\t可忽略"\n'.encode()
        self.assertEqual(ios_keys.parse(HEADER + rows, KNOWN), {"KeyA": 0, "KeyB": 0})

    def test_errors_with_location(self):
        for data, line, error in (
            (b"", 1, "expected key"),
            (b"key,function,note\n", 1, "expected key"),
            (HEADER, 1, "no bindings"),
            (HEADER + SAMPLE * 2, 3, "duplicate"),
            (HEADER + b"KeyA\tUp\n", 2, "three columns"),
            (HEADER + SAMPLE + b"KeyB\tUp\tb\textra", 3, "three columns"),
            (HEADER + b"KeyZ\tUp\tz", 2, "unknown GCKeyCode"),
            (HEADER + b"KeyA\tShake\ta", 2, "unknown function"),
            (HEADER + b'KeyA\tUp\t"bad', 2, "unexpected end"),
            (HEADER + SAMPLE + b"\xff", 3, "UTF-8"),
        ):
            with self.subTest(data=data), self.assertRaisesRegex(ValueError, rf"keyboard\.tsv:{line}: .*{error}"):
                ios_keys.parse(data, KNOWN)

    def test_manager_keys(self):
        source = ROOT / "native/modkit/Sources/PJDManage/Keys.swift"
        self.assertEqual(source.read_bytes(), ios_keys.manager_keys().encode())

    def test_default_chords(self):
        defaults = ios_keys.parse(ios_keys.TABLE.read_bytes(), ios_keys.MAC_CODES)
        self.assertEqual(len(ios_keys.FUNCTIONS), 29)
        self.assertEqual(ios_keys.FUNCTIONS[defaults["Spacebar"]], "SquareTriangleCrossCircle")
        self.assertEqual([ios_keys.FUNCTIONS[defaults["Key" + k]] for k in "QEUO"], ["L1", "R1", "L2", "R2"])
        self.assertEqual([ios_keys.FUNCTIONS[defaults["Key" + k]] for k in "IJKL"],
                         ["Triangle", "Square", "Cross", "Circle"])
        self.assertEqual([k for k, fn in defaults.items() if fn == 0], ["KeyL", "ReturnOrEnter"])
        self.assertNotIn("Semicolon", defaults)
        for name in ("RStickLeft", "LStickLeft", "LStickRight"):
            self.assertNotIn(ios_keys.FUNCTIONS.index(name), defaults.values())
        self.assertEqual([k for k, fn in defaults.items() if fn >= 24], ["Spacebar"])

    def test_keyboard_wiring(self):
        source = (NX / "dm/ios/Sources/DmGamepad.m").read_text()
        for marker in ('PJDKeyboard.h', 'kbd_reset(void)', 'kbd_key(keyCode, pressed)', 'kbd_connected(self)',
                       'key_state_buttons(kbd.held)', 'kbd_axis(1, 1)'):
            self.assertIn(marker, source)

    @unittest.skipUnless(sys.platform == "darwin", "requires iPhoneOS SDK")
    def test_current_table(self):
        self.assertIn(hashlib.sha256(ios_keys.TABLE.read_bytes()).hexdigest(), ios_keys.keymap())

    @unittest.skipUnless(sys.platform == "darwin", "requires Apple SDKs")
    def test_native(self):
        src = (NX / "dm/ios/Sources/DmGamepad.m").read_text()
        core = src[src.index("static pthread_mutex_t g_mu"):src.index("// ---- Shaking the phone")]
        PRIVATE.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=PRIVATE) as tmp:
            work = Path(tmp)
            (work / "gamepad.h").write_text(core)
            # Frozen initial bindings, plus vertical directions and a stick alias.
            table = work / "keyboard.tsv"
            table.write_bytes(HEADER + b"".join(f"{k}\t{fn}\t\n".encode() for k, fn in (
                ("KeyW", "Up"), ("KeyA", "Left"), ("KeyS", "Down"), ("KeyD", "Right"),
                ("KeyO", "Triangle"), ("KeyK", "Square"), ("KeyL", "Cross"), ("Semicolon", "Circle"),
                ("KeyQ", "LStickLeft"), ("KeyE", "LStickRight"), ("KeyI", "RStickLeft"), ("KeyP", "RStickRight"),
                ("LeftShift", "L1"), ("Spacebar", "R1"), ("ReturnOrEnter", "Circle"), ("Escape", "Plus"),
                ("KeyZ", "L2"), ("KeyC", "R2"), ("KeyF", "L3"), ("KeyG", "R3"), ("Tab", "Minus"),
                ("UpArrow", "Up"), ("LeftArrow", "Left"), ("DownArrow", "Down"), ("RightArrow", "Right"),
                ("KeyT", "LStickUp"), ("KeyB", "LStickDown"), ("KeyY", "RStickUp"), ("KeyN", "RStickDown"),
                ("KeyR", "LStickLeft"),
            )))
            with patch.object(ios_keys, "TABLE", table):
                (work / "PJDKeyMap.h").write_text(ios_keys.keymap())
                (work / "PJDMacKeyMap.h").write_text(ios_keys.mac_keymap())
            exe = work / "keyboard"
            subprocess.run(["xcrun", "--sdk", "macosx", "clang", "-Werror", "-I", work, "-I", NX / "dm/host",
                            "-I", ROOT / "features/keyboard/native", "-framework", "Foundation", "-framework", "GameController",
                            ROOT / "tests/keyboard/main.m", "-o", exe], check=True)
            subprocess.run([exe], check=True)
            subprocess.run(["xcrun", "--sdk", "macosx", "clang", "-Werror", "-fobjc-arc", "-I", work,
                            "-I", NX / "dm/host", "-I", ROOT / "features/keyboard/native",
                            "-I", ROOT / "native/apple/devmods/mac", "-framework", "Foundation",
                            ROOT / "tests/keyboard/mac.m", "-o", exe], check=True)
            subprocess.run([exe], check=True)

"""Compile the ensemble keyboard profile into the Apple hosts."""

import csv
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess

from .common import PROFILE, require

TABLE = PROFILE / "keyboard.tsv"
# DM_BTN_* bit positions followed by IM_LUP ... IM_RRIGHT.
FUNCTIONS = ("Circle Cross Triangle Square L3 R3 L1 R1 L2 R2 Plus Minus Left Up Right Down "
             "LStickUp LStickDown LStickLeft LStickRight RStickUp RStickDown RStickLeft RStickRight").split()


CHORDS = (
    ("Square", "Triangle", "Cross"),
    ("Square", "Triangle", "Circle"),
    ("Square", "Cross", "Circle"),
    ("Triangle", "Cross", "Circle"),
    ("Square", "Triangle", "Cross", "Circle"),
)
CHORD_NAMES = ["".join(chord) for chord in CHORDS]
FUNCTIONS.extend(CHORD_NAMES)


def function_masks():
    masks = [1 << i for i in range(len(FUNCTIONS) - len(CHORDS))]
    for chord in CHORDS:
        # Keep the four face symbols in settings, but send the D-pad to the game.
        buttons = ("Up", "Down", "Left", "Right") if len(chord) == 4 else chord
        masks.append(sum(1 << FUNCTIONS.index(fn) for fn in buttons))
    rows = ",\n".join("    " + ", ".join(map(str, masks[i:i + 8])) for i in range(0, len(masks), 8))
    return f"static const uint32_t pjd_masks[] = {{\n{rows}\n}};\n"


def keymap():
    data = TABLE.read_bytes()
    bindings = parse(data, sdk_keys() & MAC_CODES.keys())
    rows = "".join(f'    {{&GCKeyCode{key}, @"{key}", {bindings.get(key, -1)}}},\n' for key in MAC_CODES)
    funcs = ", ".join(f'@"{fn}"' for fn in FUNCTIONS)
    return (f'#define PJD_KEYBOARD_SHA "{hashlib.sha256(data).hexdigest()}"\n'
            f'static NSArray *pjd_functions(void) {{ return @[{funcs}]; }}\n'
            'static const struct { const GCKeyCode *code; NSString *name; int fn; } pjd_keys[] = {\n'
            + rows + '};\n' + function_masks())


def sdk_keys():
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True)
    header = Path(sdk.strip()) / "System/Library/Frameworks/GameController.framework/Headers/GCKeyCodes.h"
    return set(re.findall(r"\bGCKeyCode\s+const\s+GCKeyCode(\w+)\b", header.read_text()))


def parse(data, known):
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        line = data[:error.start].count(b"\n") + 1
        raise ValueError(f"{TABLE}:{line}: expected UTF-8") from error
    rows = csv.DictReader(io.StringIO(text, newline=""), delimiter="\t", strict=True)
    bindings = {}
    try:
        require(rows.fieldnames == ["key", "function", "note"], f"{TABLE}:1: expected key, function, note")
        for row in rows:
            where = f"{TABLE}:{rows.line_num}"
            require(None not in row and row["note"] is not None, f"{where}: expected three columns")
            key, fn = row["key"], row["function"]
            require(key in known, f"{where}: unknown GCKeyCode {key!r}")
            require(key not in bindings, f"{where}: duplicate key {key!r}")
            require(fn in FUNCTIONS, f"{where}: unknown function {fn!r}")
            bindings[key] = FUNCTIONS.index(fn)
    except csv.Error as error:
        raise ValueError(f"{TABLE}:{rows.reader.line_num}: {error}") from error
    require(bindings, f"{TABLE}:1: no bindings")
    return bindings


# GCKeyCode suffixes in NSEvent virtual key order. Gaps are not bindable in the profile.
MAC_CODES = {
    name: code
    for start, names in (
        (0, "KeyA KeyS KeyD KeyF KeyH KeyG KeyZ KeyX KeyC KeyV"),
        (11, "KeyB KeyQ KeyW KeyE KeyR KeyY KeyT One Two Three Four Six Five EqualSign Nine Seven Hyphen Eight Zero"),
        (30, "CloseBracket KeyO KeyU OpenBracket KeyI KeyP ReturnOrEnter KeyL KeyJ Quote KeyK Semicolon"),
        (42, "Backslash Comma Slash KeyN KeyM Period Tab Spacebar GraveAccentAndTilde DeleteOrBackspace"),
        (53, "Escape"), (56, "LeftShift"), (58, "LeftAlt LeftControl RightShift RightAlt RightControl"),
        (96, "F5 F6 F7 F3 F8 F9"), (103, "F11"), (109, "F10"), (111, "F12"), (118, "F4"),
        (120, "F2"), (122, "F1 LeftArrow RightArrow DownArrow UpArrow"),
    )
    for code, name in enumerate(names.split(), start)
}


def mac_keymap():
    bindings = parse(TABLE.read_bytes(), MAC_CODES)
    defaults = [-1] * 128
    for key, fn in bindings.items():
        defaults[MAC_CODES[key]] = fn
    rows = ",\n".join("    " + ", ".join(map(str, defaults[i:i + 16])) for i in range(0, 128, 16))
    keys = ",\n".join(f'    @"{key}": @{code}' for key, code in MAC_CODES.items())
    funcs = ", ".join(f'@"{fn}"' for fn in FUNCTIONS)
    return (f'static key_map g_keys = {{ .fn = {{\n{rows}\n}} }};\n'
            f'static NSDictionary *pjd_codes(void) {{ return @{{\n{keys} }}; }}\n'
            f'static NSArray *pjd_functions(void) {{ return @[{funcs}]; }}\n' + function_masks())


def manager_keys():
    defaults = {}
    for key, fn in parse(TABLE.read_bytes(), MAC_CODES).items():
        defaults.setdefault(FUNCTIONS[fn], []).append(key)
    display = {
        "Circle": "○", "Cross": "×", "Triangle": "△", "Square": "□", "Plus": "＋", "Minus": "−",
        "Spacebar": "空格", "ReturnOrEnter": "Enter", "Escape": "Esc", "DeleteOrBackspace": "退格",
        "GraveAccentAndTilde": "`", "Hyphen": "-", "EqualSign": "=", "OpenBracket": "[", "CloseBracket": "]",
        "Backslash": "\\", "Semicolon": ";", "Quote": "'", "Comma": ",", "Period": ".", "Slash": "/",
    }
    for name, chord in zip(CHORD_NAMES, CHORDS):
        display[name] = "".join(display[fn] for fn in chord)
    for n, name in enumerate("Zero One Two Three Four Five Six Seven Eight Nine".split()):
        display[name] = str(n)
    for direction, arrow, title in zip(("Left", "Up", "Right", "Down"), "←↑→↓", "左上右下"):
        display[direction] = "十字键 " + arrow
        display[direction + "Arrow"] = arrow
        display["LStick" + direction] = "左摇杆向" + title
        display["RStick" + direction] = "右摇杆向" + title
    for name, side in (("Left", "左"), ("Right", "右")):
        for mod in ("Shift", "Control", "Alt"):
            display[name + mod] = side + " " + ("Option" if mod == "Alt" else mod)
    labels = "".join(f'        "{name}": {json.dumps(display.get(name, name.removeprefix("Key")), ensure_ascii=False)},\n'
                     for name in [*FUNCTIONS, *MAC_CODES])
    order = [fn for fn in defaults if fn not in CHORD_NAMES]
    order.extend(fn for fn in FUNCTIONS if fn not in order)
    functions = "".join(f'        "{fn}",\n' for fn in order)
    codes = "".join(f'        {code}: "{key}",\n' for key, code in MAC_CODES.items())
    bindings = "".join(f'        "{fn}": {json.dumps(keys)},\n' for fn, keys in defaults.items())
    return ('// From keyboard.tsv. Run .venv/bin/python -B -m pjdios.ios_keys > native/modkit/Sources/PJDManage/Keys.swift\n'
            'public enum Keys {\n'
            f'    public static let functions = [\n{functions}    ]\n'
            f'    public static let labels = [\n{labels}    ]\n'
            f'    public static let codes: [UInt16: String] = [\n{codes}    ]\n'
            f'    public static let defaults = [\n{bindings}    ]\n'
            '}\n')


if __name__ == "__main__":
    print(manager_keys(), end="")

"""Compile the ensemble keyboard profile into the private iOS host."""

import csv
import hashlib
import io
from pathlib import Path
import re
import subprocess

from .common import PROFILE, require

TABLE = PROFILE / "keyboard.tsv"
# DM_BTN_* bit positions followed by IM_LUP ... IM_RRIGHT.
FUNCTIONS = ("Circle Cross Triangle Square L3 R3 L1 R1 L2 R2 Plus Minus Left Up Right Down "
             "LStickUp LStickDown LStickLeft LStickRight RStickUp RStickDown RStickLeft RStickRight").split()


def keymap():
    data = TABLE.read_bytes()
    bindings = parse(data, sdk_keys())
    rows = "".join(f"    {{&GCKeyCode{key}, {fn}}},\n" for key, fn in bindings.items())
    return (f'#define PJD_KEYBOARD_SHA "{hashlib.sha256(data).hexdigest()}"\n'
            'static const struct { const GCKeyCode *code; int fn; } pjd_keys[] = {\n'
            + rows + '};\n')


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

"""Generate an opt-in JP 1.0.8 experiment profile, never the control build."""

import struct
import sys
from hashlib import sha256

from .common import LOCK, EXEFS, NX, VERSION, hook_rows, require

MAIN_SHA, BUILD = LOCK["main"], LOCK["build"]


def sites():
    return hook_rows("observe", "song-limit")


def direct_calls(text, target):
    for index, (word,) in enumerate(struct.iter_unpack("<I", text)):
        if word >> 26 not in (0b100101, 0b000101):
            continue
        distance = (word & 0x1FFFFFF) - (word & 0x2000000)
        if (index + distance) * 4 == target:
            yield index * 4


def verify_words(text):
    rows = sites()
    for off, _, word, _ in rows:
        require(text[off : off + 4] == int(word, 16).to_bytes(4, "little"), f"main +{off:#x}: expected {word}")
    calls = [rows[12][0] - 4]  # The load loop registers just before its SUBS.
    for off, _, word, _ in rows[:11]:
        pv, pointer = int(word, 16) & 31, int(word, 16) >> 5 & 31
        moves = ([0x2A0103E0] if pv else []) + ([0xAA0003E1 | pointer << 16] if pointer != 1 else [])
        calls.append(off + 4 + 4 * len(moves))
        require(
            text[off + 4 : calls[-1]] == struct.pack(f"<{len(moves)}I", *moves),
            f"main +{off:#x}: register transfer changed",
        )
    word = int.from_bytes(text[calls[0] : calls[0] + 4], "little")
    register = calls[0] + 4 * ((word & 0x1FFFFFF) - (word & 0x2000000))
    require(sorted(calls) == list(direct_calls(text, register)), "registration call set changed")
    return sorted(calls)


def load_main():
    data = (EXEFS / "main").read_bytes()
    require(
        sha256(data).hexdigest() == MAIN_SHA and data[:4] == b"NSO0" and data[64:96].hex() == BUILD,
        f"expected JP main NSO {VERSION}",
    )
    sys.path.insert(0, str(NX / "dm/tools"))
    try:
        import nso

        module = nso.load(data, "main")
    finally:
        sys.path.pop(0)
    require(module.build_id.hex() == BUILD, "wrong JP text")
    return module.image[: module.text_end]

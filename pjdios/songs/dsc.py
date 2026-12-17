"""Little-endian arcade/FT DSC framing and static checks. Never edits a chart."""

import hashlib
import struct
from collections import Counter

# Argument counts from info_FT in nastys/Open-PD-Script-Editor 93c10c83,
# opcode_db/db.json. MIT license reproduced in LICENSE-DSC.txt.
_ARGC = (
    0,
    1,
    4,
    2,
    2,
    2,
    7,
    4,
    2,
    6,
    2,
    1,
    6,
    2,
    1,
    1,
    3,
    2,
    3,
    5,
    5,
    4,
    4,
    5,
    2,
    0,
    2,
    4,
    2,
    2,
    1,
    21,
    0,
    3,
    2,
    5,
    1,
    1,
    7,
    1,
    1,
    2,
    1,
    2,
    1,
    2,
    3,
    3,
    1,
    2,
    2,
    3,
    6,
    6,
    1,
    1,
    2,
    3,
    1,
    2,
    2,
    4,
    4,
    1,
    2,
    1,
    2,
    1,
    1,
    3,
    3,
    3,
    2,
    1,
    9,
    3,
    2,
    4,
    2,
    3,
    2,
    24,
    1,
    2,
    1,
    3,
    1,
    3,
    4,
    1,
    2,
    6,
    3,
    2,
    3,
    3,
    4,
    1,
    1,
    3,
    3,
    4,
    1,
    3,
    3,
    8,
    2,
)

# Observed in the local JP archive. These are review thresholds, not engine limits.
_HEADERS = {
    0x11062018,
    0x13013121,
    0x13081522,
    0x13122519,
    0x14012316,
    0x14031318,
    0x14050921,
    0x15021718,
    0x15122517,
    0x16030121,
}
_BUTTONS = {0, 1, 2, 3, 4, 5, 6, 7, 12, 13, 15, 16, 18, 19, 20, 21, 23, 24}
_MOVIE_COMMANDS = {0, 1, 4, 6, 14, 24, 25, 32, 58, 65, 67, 68}


def inspect_dsc(
    data: bytes,
    declared_format: int | None = None,
    *,
    source: str = "<dsc>",
    movie_only: bool = False,
    reviewed_time: bool = False,
) -> dict:
    """Validate the stream, reporting unusual values separately from framing errors.

    The 100000 ticks/second convention and offsets must still be checked against
    decoded media. movie_only restricts incoming PC charts to a small subset.
    """
    if len(data) > 180000:
        raise ValueError(f"{source} +0x2bf20: exceeds the JP reader's 180000-byte window")
    if len(data) < 8 or len(data) % 4:
        raise ValueError(f"{source} +0x{len(data):x}: incomplete DSC word or stream")
    words = struct.unpack(f"<I{len(data) // 4 - 1}i", data)
    header = words[0]
    review = {}
    counts = Counter()
    lyrics = set()
    movies = []
    tick = 0
    music = end = None
    i = 0

    def flag(reason):
        review.setdefault(reason, f"{source} +0x{i * 4:x}: {reason}")

    if header not in _HEADERS:
        flag(f"unobserved header {header:#010x}")
    if declared_format is not None and declared_format != header:
        flag(f"script_format {declared_format:#010x} differs from header {header:#010x}")
    i = 1
    while i < len(words):
        op = words[i]
        if not 0 <= op < len(_ARGC):
            raise ValueError(f"{source} +0x{i * 4:x}: unknown opcode {op}")
        after = i + 1 + _ARGC[op]
        if after > len(words):
            raise ValueError(f"{source} +0x{i * 4:x}: truncated opcode {op}")
        if movie_only and op not in _MOVIE_COMMANDS:
            flag(f"opcode {op} outside supported movie subset")
        counts[op] += 1
        if op == 0:
            if after != len(words):
                raise ValueError(f"{source} +0x{after * 4:x}: data after END")
            break
        if op == 1:
            if words[i + 1] < tick:
                # The three reviewed streams contain a single empty TIME between the
                # movie start and a later TIME. Keep the bytes and the authored order.
                from ..rewind_review import PINS

                if not (
                    reviewed_time
                    and 0 <= words[i + 1]
                    and words[after : after + 1] == (1,)
                    and hashlib.sha256(data).hexdigest() in PINS.values()
                ):
                    raise ValueError(f"{source} +0x{i * 4:x}: negative or decreasing TIME")
            tick = words[i + 1]
        elif op == 6:
            button, x, y, angle, distance, speed, curve = words[i + 1 : after]
            if button not in _BUTTONS:
                flag(f"unobserved TARGET type {button}")
            if not (
                24000 <= x <= 456000
                and 36000 <= y <= 224000
                and -1090000 <= angle <= 1257000
                and 150000 <= distance <= 720000
                and (0 <= speed <= 2500 or speed == 220000)
                and -4 <= curve <= 4
            ):
                flag("TARGET geometry outside observed range")
            if movie_only and (not counts[58] or end is not None):
                flag("TARGET without initial flying time or after PV_END")
        elif op == 24:
            lyric, color = words[i + 1 : after]
            # JP 1.0.8 +0x172fa0 clears the line for -1. +0x1bdd50 preserves
            # the alpha channel and swaps R/B. Keep opaque colors bit-for-bit.
            if lyric > 0:
                lyrics.add(lyric)
            if lyric < -1 or (color & 0xFF000000) != 0xFF000000:
                flag("unobserved LYRIC index or color")
        elif op == 25:
            music = tick
        elif op == 32:
            end = tick
        elif op == 58 and not 330 <= words[i + 1] <= 4000:
            flag("TARGET_FLYING_TIME outside observed range")
        elif op == 67 and words[i + 1] == 1:
            movies.append(tick)
        if movie_only:
            if op == 4 and words[i + 1 : after] != (0, 0):
                flag("unexpected MIKU_DISP")
            if op in (14, 67, 68) and words[i + 1] != 1:
                flag(f"unsupported movie parameter for opcode {op}")
            if op == 65 and words[i + 1] != 0:
                flag("non-default PV_BRANCH_MODE")
        i = after
    else:
        raise ValueError(f"{source} +0x{i * 4:x}: missing END")

    if counts[25] != 1 or counts[32] != 1 or not counts[1] or music >= end:
        raise ValueError(f"{source} +0x{i * 4:x}: invalid TIME/MUSIC_PLAY/PV_END sequence")
    if not counts[6]:
        flag("no TARGET instructions")
    if movie_only and (len(movies) != 1 or not counts[68] or movies[0] >= end):
        flag("missing or ambiguous movie playback")
    return {
        "header": header,
        "declared_format": declared_format,
        "targets": counts[6],
        "end_ticks": end,
        "music_ticks": music,
        "movie_ticks": movies,
        "ticks_per_second": 100000,
        "lyric_ids": sorted(lyrics),
        "opcodes": dict(sorted(counts.items())),
        "review": list(review.values()),
    }

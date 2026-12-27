"""Offline JP long-lyric gate experiment. Never publishes into a game build."""

import struct

from . import score_hooks
from .common import hook_rows, require


# Event numbering is shared with the isolated native fixtures. A gate executes
# BEFORE the stored word. Only events 2 and 3 request register changes.
def sites():
    return hook_rows("observe", "long-lyrics")


def verified_sites(text):
    score_hooks.verify_words(text)
    merged = score_hooks.sites() + sites()
    require(len({row[0] for row in merged}) == 22, "unexpected or overlapping observation sites")
    require(len({row[1] for row in merged}) == 22, "duplicate observation parameters")
    return merged


def _branch(address, word):
    require(word >> 26 == 0b000101, f"expected B at {address:#x}")
    return address + 4 * ((word & 0x1FFFFFF) - (word & 0x2000000))


def check_replay(image, layout, rows, plan):
    """Cross-check both branches and original word in every NXNative OBS block."""
    front = int(layout["PATCH_OFF"], 0)
    file_end = int(layout["FILE_IMAGE_LEN"], 0)
    require(front < 0 and file_end <= len(image), "unexpected JP front-patch layout")
    gates = {(int(site, 0), int(event)): int(ret, 0) for ret, kind, event, site in rows if kind == "obs"}
    require(len(gates) == len(plan) == sum(row[1] == "obs" for row in rows), "wrong observer count")
    proof = []
    for off, event, original, _ in plan:
        ret = gates.get((off, event))
        require(ret is not None, f"gate missing at +{off:#x}")
        start = _branch(off, struct.unpack_from("<I", image, off)[0])
        pos = file_end + ret - front
        require(front <= start < ret < 0 and pos + 12 <= len(image), f"invalid gate at +{off:#x}")
        first = struct.unpack_from("<I", image, file_end + start - front)[0]
        call, restore, replay, back = struct.unpack_from("<4I", image, pos - 4)
        require(
            (first, call, restore) == (0xA9BF7BFD, 0xD63F03C0, 0xA8C17BFD),
            f"unexpected observation prologue or return at +{off:#x}",
        )
        require(
            replay == int(original, 16) and _branch(ret + 8, back) == off + 4,
            f"bad instruction replay at +{off:#x}",
        )
        proof.append(
            {
                "site": hex(off),
                "event": event,
                "entry": hex(start),
                "ret": hex(ret),
                "replayed": original,
                "resume": hex(off + 4),
            }
        )
    return proof

"""Experimental offline sprite database and shared thumbnail merge."""

from pathlib import Path

from . import modkit
from .common import JP, LOCK

DB_SHA = "5f6c93dc6746e92dae70365e82523c95da4e8f52513ff0e7dd4c6c2f5e67a4a3"
TMB_SHA = LOCK["pieces"]["spr_sel_pvtmb.bin"]
# The sprite DB the game loads without us, and where else ours has to go.
# In 1.0.9 a DLC brings its own, which hides the one in rom_switch.
SPRITES = LOCK["sprites"]
# Bits 16..27 of each reference hold the set index. Bit 28 selects a texture.
SET_CAPACITY = 1 << 12
WIDE_CAPACITY = 1 << 13
TEXTURE = 1 << 28
TILES_PER_PAGE = 225
JP_ATLAS = (4, 258)
EDAN_ATLAS = (5, 402)
JP_SETS = 3926
EDAN_SETS = 4074


def wide_sprites(additional, *, from_jp=False):
    return modkit.call("cover-wide-sprites", dict(additional=additional, from_jp=from_jp))["wide"]


def _put(path, data):
    path.write_bytes(data)
    return str(path)


def _str(b, o):
    with modkit.scratch() as tmp:
        return modkit.call("cover-str", dict(bPath=_put(tmp / "data", b), o=o))["value"]


def _db(b, *, wide=False):
    with modkit.scratch() as tmp:
        result = modkit.call("cover-db", dict(bPath=_put(tmp / "data", b), wide=wide))
    return list(map(tuple, result["sets"])), list(map(tuple, result["rows"]))


def _serialize(sets, rows):
    with modkit.scratch() as tmp:
        modkit.call("cover-serialize", dict(sets=sets, rows=rows, out=str(tmp / "out")))
        return (tmp / "out").read_bytes()


def _unpack(b):
    with modkit.scratch() as tmp:
        source, out = tmp / "in", tmp / "out"
        source.write_bytes(b)
        result = modkit.call("farc-unpack", {"in": str(source), "out": str(out)})
        return result["name"], out.read_bytes()


def _pack(name, raw):
    with modkit.scratch() as tmp:
        source, out = tmp / "in", tmp / "out"
        source.write_bytes(raw)
        modkit.call("farc-pack", {"name": name, "in": str(source), "out": str(out)})
        return out.read_bytes()


def _atlas(b):
    with modkit.scratch() as tmp:
        result = modkit.call("cover-atlas", dict(bPath=_put(tmp / "data", b), out=str(tmp)))
        result["blocks"] = [(tmp / str(i)).read_bytes() for i in range(result["nt"])]
        return dict(b=b, **result)


def jp_atlas():
    with modkit.scratch() as tmp:
        modkit.call("cover-jp-atlas", dict(jp=str(JP), out=str(tmp / "out")))
        return (tmp / "out").read_bytes()


def art_limits(romfs: Path, *, from_jp=False) -> tuple[set[int], int]:
    result = modkit.call("cover-art-limits", dict(romfs=str(romfs), from_jp=from_jp))
    return set(result["reserved"]), result["room"]


def check_extension(romfs, slots, *, wide, from_jp=False, previews=0):
    return modkit.call("cover-check-extension", dict(romfs=str(romfs), slots=list(slots), wide=wide,
                                                      from_jp=from_jp, previews=previews))

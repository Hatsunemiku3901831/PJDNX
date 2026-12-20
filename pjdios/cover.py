"""Experimental offline sprite database and shared thumbnail merge."""

from pathlib import Path

from . import modkit
from .common import JP

DB_SHA = "5f6c93dc6746e92dae70365e82523c95da4e8f52513ff0e7dd4c6c2f5e67a4a3"
TMB_SHA = "696f5bb3a5d0d919bb866bfb98e5acd794900f0f890cdcda4cbc313cff58c73f"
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


def _wide_rows(rows):
    return list(map(tuple, modkit.call("cover-wide-rows", {"rows": rows})["rows"]))


def _put(path, data):
    path.write_bytes(data)
    return str(path)


def _hash(b):
    with modkit.scratch() as tmp:
        return modkit.call("cover-hash", dict(bPath=_put(tmp / "data", b)))["sha256"]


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


def _crop_dxt5(block, rect):
    with modkit.scratch() as tmp:
        modkit.call("cover-crop-dxt5", dict(blockPath=_put(tmp / "block", block), rectPath=_put(tmp / "rect", rect),
                                            out=str(tmp / "out"), newRectPath=str(tmp / "new")))
        return (tmp / "out").read_bytes(), (tmp / "new").read_bytes()


def _sheet(tiles, texture):
    with modkit.scratch() as tmp:
        inputs = [dict(blockPath=_put(tmp / f"block{i}", block), rectPath=_put(tmp / f"rect{i}", rect))
                  for i, (block, rect) in enumerate(tiles)]
        modkit.call("cover-sheet", dict(tiles=inputs, texture=texture, out=str(tmp / "out"),
                                        rectsPath=str(tmp / "rects")))
        rects = (tmp / "rects").read_bytes()
        return (tmp / "out").read_bytes(), [rects[i:i+40] for i in range(0, len(rects), 40)]


def jp_atlas():
    with modkit.scratch() as tmp:
        modkit.call("cover-jp-atlas", dict(jp=str(JP), out=str(tmp / "out")))
        return (tmp / "out").read_bytes()


def _art_files(op, romfs, art, **options):
    with modkit.scratch() as tmp:
        inputs, shared = [], {}
        for i, (source, target, archive, thumb) in enumerate(art):
            if id(thumb) not in shared:
                shared[id(thumb)] = _put(tmp / f"t{i}", thumb)
            inputs.append(dict(source=source, target=target, archivePath=_put(tmp / f"a{i}", archive),
                               thumbnailPath=shared[id(thumb)]))
        if "sprite_db" in options:
            db = options.pop("sprite_db")
            options["sprite_dbPath"] = None if db is None else _put(tmp / "db", db)
        result = modkit.call(op, dict(romfs=str(romfs), art=inputs, out=str(tmp), **options))
        return {name: (tmp / str(i)).read_bytes() for i, name in enumerate(result["files"])}


def merge_art(romfs: Path, art: list[tuple[int, int, bytes, bytes]], *, wide=False, sprite_db=None) -> dict[str, bytes]:
    return _art_files("cover-merge-art", romfs, art, jp=str(JP), wide=wide, sprite_db=sprite_db)


def art_limits(romfs: Path, *, from_jp=False) -> tuple[set[int], int]:
    result = modkit.call("cover-art-limits", dict(romfs=str(romfs), from_jp=from_jp))
    return set(result["reserved"]), result["room"]


def extend_art(romfs: Path, art: list[tuple[int, int, bytes, bytes]]) -> dict[str, bytes]:
    return _art_files("cover-extend-art", romfs, art)


def check_extension(romfs, slots, *, wide, from_jp=False, previews=0):
    return modkit.call("cover-check-extension", dict(romfs=str(romfs), slots=list(slots), wide=wide,
                                                      from_jp=from_jp, previews=previews))

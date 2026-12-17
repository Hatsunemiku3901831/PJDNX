"""JP 1.0.8 FMH3 coverage and append-only glyph records for the fixed Apple hosts."""

import gzip
import re
import struct
from pathlib import Path

from .common import ROMFS, digest, read, require
from .reviewed import POLICY, REWIND
from .songs import inspect_dsc

FONTMAP = Path("romfs/rom_switch/rom/fontmap.farc")
FONT_SHA = "c0dfec4e9cd0a1751c48e36c36e0d5b6f00e3d0d9fddbb37b9a8d88025a92522"


def audit(mod: Path) -> dict:
    """Report possible missing characters per table. No runtime font choice is implied."""
    source = ROMFS / FONTMAP.relative_to("romfs")
    require(digest(source) == FONT_SHA, "unknown JP 1.0.8 fontmap")
    tables = _tables(gzip.decompress(source.read_bytes()[60:]))
    slots = {}
    for song in read(mod / "catalog/songs.json"):
        ids = slots[song["slot"]] = set()
        for key, chart in song["charts"].items():
            path = mod / "romfs" / song["resources"][key]
            if song["key"].startswith("mods-"):
                from .import_charts import inspect_import
                info = inspect_import(path.read_bytes(), chart["declared_format"], source=key)
            else:
                info = inspect_dsc(
                    path.read_bytes(), chart["declared_format"], source=key,
                    reviewed_time=POLICY.get(song["key"].split("/")[0]) == REWIND,
                )
            ids.update(info["lyric_ids"])
    fields = {"song_name": {}, "lyric": {}}
    db = mod / "romfs/rom_switch/rom/pv_db.txt"
    for line in db.read_text(encoding="utf-8-sig").splitlines():
        match = re.fullmatch(r"pv_(\d+)\.(song_name|lyric\.\d+)=(.*)", line)
        if match and (slot := int(match[1])) in slots:
            key = match[2].partition(".")[0]
            if key == "lyric" and int(match[2].split(".")[1]) not in slots[slot]:
                continue
            fields[key].setdefault(slot, set()).update(match[3])
    require(slots.keys() == fields["song_name"].keys(), "missing selected titles")
    return {
        "fontmap": FONT_SHA,
        "entries": {str(i): len(chars) for i, chars in tables.items()},
        "coverage": {name: _coverage(text, tables) for name, text in fields.items()},
    }


def _tables(data):
    require(data[:4] == b"FMH3", "unknown font map")
    count, start = struct.unpack_from("<II", data, 8)
    tables = {}
    for offset, in struct.iter_unpack("<I", data[start:start + count * 4]):
        idx, size, records = struct.unpack_from("<I16xII", data, offset)
        rows = list(struct.iter_unpack("<H6x", data[records:records + size * 8]))
        chars = {chr(code) for code, in rows}
        require(idx not in tables and len(chars) == size, "ambiguous FMH3 records")
        tables[idx] = chars
    return tables


def _coverage(text, tables):
    needed = set().union(*text.values())
    coverage = {"songs": len(text), "unique": len(needed)}
    for label, chars in (
        ("15", tables[15]), ("17", tables[17]), ("18", tables[18]),
        ("15+18", tables[15] | tables[18]), ("all", set().union(*tables.values())),
    ):
        missing = needed - chars
        coverage[label] = {
            "count": len(missing),
            "missing": "".join(sorted(missing)),
            "affected": sorted(slot for slot, used in text.items() if missing & used),
        }
    return coverage


def files(mod: Path) -> dict[str, bytes]:
    from .cover import _pack

    raw, _, _ = _plan(mod)
    return {str(FONTMAP): _pack("fontmap.bin", raw)} if raw is not None else {}


def apply(mod: Path) -> set[str]:
    outputs = files(mod)
    for name, payload in outputs.items():
        target = mod / name
        with target.open("xb") as out:
            out.write(payload)
        require(target.read_bytes() == payload, "font map readback differs")
    return set(outputs)


def host_sources(mod: Path) -> dict[str, str]:
    from .common import ROOT

    _, cells, extra = _plan(mod)
    if not cells and not extra:
        return {}
    code = (ROOT / "features/zh-hans/native/JP108.inc").read_text()
    code = code.replace("/* PJD_FONT_CELLS */", ",\n".join("{%d,%d,%d,%d}" % p for p in cells))
    if extra:
        fallback = (ROOT / "features/zh-hans/native/Fallback.inc").read_text()
        fallback = fallback.replace("/* PJD_EXTRA */", ", ".join(hex(ord(c)) for c in extra))
        code = fallback + code.replace('    MLOG("[PJD font] weight',
                                       '    pjd_extra_glyphs(encoder, dst, weight);\n    MLOG("[PJD font] weight')
    return {"dm/gfx/nvn/PJDFont.inc": code}


def _plan(mod):
    coverage = audit(mod)["coverage"]
    needed = set().union(*(set(field["15"]["missing"]) for field in coverage.values()))
    if not needed:
        return None, [], []
    raw = gzip.decompress((ROMFS / FONTMAP.relative_to("romfs")).read_bytes()[60:])
    headers = {struct.unpack_from("<I", raw, off)[0]: off for off in struct.unpack_from("<20I", raw, 32)}
    counts, records = struct.unpack_from("<II", raw, headers[18] + 20)
    source = {chr(k): (flags, x, y, left, width) for k, flags, x, y, left, width
              in struct.iter_unpack("<HHBBBB", raw[records:records + counts * 8])}
    glyphs = sorted(needed & source.keys())
    slots = {(i, j): iter([(x, y) for y in range(70-j, 107, 4) for x in range(2-i, 107, 4)])
             for i in (0, 1) for j in (0, 1)}
    rows = bytearray()
    cells = []
    for char in glyphs:
        flags, sx, sy, left, width = source[char]
        pos = next(slots[sx % 2, sy % 2], None)
        require(pos, f"font space exhausted at U+{ord(char):04X}")
        dx, dy = pos
        rows.extend(struct.pack("<HHBBBB", ord(char), flags, dx, dy, left, width))
        cells.append((*_origin(sx, sy), *_origin(dx, dy)))
    missing = needed - source.keys()
    # PV7867 uses 嫲 in lyric.019 and lyric.042. Keep the fallback list explicit.
    require(missing <= set("\u200b↗█啰嚕嫲樑阇"), f"unreviewed missing glyphs {missing}")
    extra = sorted(missing - {"\u200b"})
    for i, char in enumerate(extra):
        rows.extend(struct.pack("<HHBBBB", ord(char), 0, 2*i, 67, 0, 36))
    if "\u200b" in missing:
        # Fallback.inc fills every other cell on row 67. Leave the next one transparent.
        rows.extend(struct.pack("<HHBBBB", 0x200B, 1, 2 * len(extra), 67, 0, 0))
    output = bytearray(raw)
    for idx in (15, 17):
        header = headers[idx]
        n, off = struct.unpack_from("<II", raw, header + 20)
        struct.pack_into("<II", output, header + 20, n + len(needed), len(output))
        output.extend(raw[off:off + n * 8])
        output.extend(rows)
        output.extend(bytes(-len(output) % 32))
    before, after = _tables(raw), _tables(output)
    for idx, chars in before.items():
        expected = chars.union(needed) if idx in (15, 17) else chars
        require(expected == after[idx], f"font map {idx} changed")
    return bytes(output), cells, extra


def _origin(x, y):
    # Textures are upside down. Equal cell parity preserves BC3 block boundaries.
    return x * 38 // 4 * 4, (4096 - (y + 1) * 38) // 4 * 4

"""Independent readback of the Windows overlay, with no game or PC DLL execution."""

import argparse
import csv
import hashlib
import os
import re
import struct
from bisect import bisect_left
from collections import Counter
from functools import lru_cache

from .common import canonical, digest, read, require, save
from .cover import jp_atlas, _atlas, _db, _unpack
from .fixed import BUILD, LAB, LONG_LYRIC, MOD, ROM, analyze_charts, validate_output
from .geometry import GEOMETRY
from .reviewed import HEADER, MODE
from .songs.catalog import DATABASE, LIST, _parse, alternate_files
from .songs.pvlist import list_ids, unpack_list

ART = "rom_switch/rom/2d/"
ALBUM = ART + "spr_sel_pvtmb.farc"
DB = ART + "spr_db.bin"


def menu(data):
    raw = unpack_list(data)
    ids = list_ids(raw)
    entries = {}
    for line in raw.splitlines():
        match = re.fullmatch(rb"pv_list\.([0-9]+)\.([^=]+)=(.*)", line)
        if match:
            slot, field, value = match.groups()
            # Original duplicates may be legitimate. Every old row is also compared as bytes.
            entries.setdefault(int(slot), {})[field.decode()] = value.decode("utf-8")
    return raw, ids, entries


def check_menu(source, output, additions):
    old, base, _ = menu(source)
    new, combined, items = menu(output)
    require(combined == base.union(additions) and not base.intersection(additions), "GM ID set changed")
    original_rows = [
        l for l in old.splitlines(keepends=True) if not l.startswith(b"pv_list.data_list.length=")
    ]
    surviving = []
    for line in new.splitlines(keepends=True):
        if line.startswith(b"pv_list.data_list.length="):
            continue
        m = re.match(rb"pv_list\.(\d+)\.", line)
        if not m or int(m[1]) < len(base):
            surviving.append(line)
    require(surviving == original_rows, "GM original rows or order changed")
    return {int(row["id"]): row for row in items.values() if int(row["id"]) in additions}, len(base)


def check_chart_rows(fields, gm, song):
    expected = set()
    for difficulty in ("easy", "normal", "hard", "extreme", "encore"):
        length = int(fields.get(f"difficulty.{difficulty}.length", "0"))
        require(int(gm[difficulty + ".length"]) == max(1, length), "GM size")
        if not length:
            require(
                gm[difficulty + ".0.edition"] == gm[difficulty + ".0.ver"] == "-1",
                "inactive edition unexpectedly visible",
            )
        for i in range(length):
            key = f"{difficulty}.{i}."
            stem = "difficulty." + key
            ref = fields[stem + "script_file_name"]
            require(
                gm[key + "edition"] == fields[stem + "edition"]
                and gm[key + "ver"] == fields[stem + "version"],
                f"GM chart mismatch at {key}",
            )
            require(int(gm[key + "st_year"]) <= 2026 <= int(gm[key + "ed_year"]), "GM date gate")
            expected.add(ref)
    require(
        expected == {song["resources"][key].removeprefix("rom_switch/") for key in song["charts"]},
        "GM/DSC reference mismatch",
    )


def thumbnail_convention(uv, rect, destination=False):
    """Source files have four exact encodings of the same absolute rectangle.

    Only the corner convention used by all 258 JP originals is valid on output.
    """
    x, y, w, h = rect
    require((w, h) == (128, 64), "unexpected thumbnail extent")
    if uv == (x, y, x + w, y + h):
        return "jp-corners"
    if not destination:
        if uv == rect:
            return "pc-size"
        if uv == (8 * x, 8 * y, 8 * w, 8 * h):
            return "pc-size-8x"
        if uv == (8 * x, 8 * y, 8 * (x + w), 8 * (y + h)):
            return "pc-corners-8x"
    raise ValueError(f"unknown thumbnail coordinates: {uv} for {rect}")


def pixel_checks(original, output):
    """Decode each BC3 page once and compare only each selected sprite's visible rectangle."""
    import texture2ddecoder
    from PIL import Image

    @lru_cache(maxsize=12)
    def page(which, index):
        block = (output if which else original)["blocks"][index]
        off = struct.unpack_from("<I", block, 12)[0]
        _, w, h, fmt, _, length = struct.unpack_from("<6I", block, off)
        require(fmt == 9 and length == w * h, "not BC3")
        rgba = texture2ddecoder.decode_bc3(block[off + 24 : off + 24 + length], w, h)
        return Image.frombytes("RGBA", (w, h), rgba, "raw", "BGRA").transpose(
            Image.Transpose.FLIP_TOP_BOTTOM
        )

    def crop(data, n, which):
        i = data["sprites"].index(f"{n:03d}")
        tex, _, u0, v0, u1, v1, x, y, w, h = struct.unpack_from(
            "<II8f", data["b"], data["rect"] + 40 * i
        )
        image = page(which, tex)
        uv = tuple(a * b for a, b in zip((u0, v0, u1, v1), image.size * 2))
        convention = thumbnail_convention(uv, (x, y, w, h), which)
        require(0 <= x <= image.width - w and 0 <= y <= image.height - h, "thumbnail outside source")
        return image.crop((x, y, x + w, y + h)).tobytes(), convention

    def check(old, new):
        source, convention = crop(original, old, False)
        result, _ = crop(output, new, True)
        require(source == result, f"thumbnail pixels changed: {new}")
        return convention

    return check


def analyze(name, *, staged=None):
    root = staged if staged is not None else BUILD / name / "MOD"
    manifest = validate_output(root)
    rom = root / "romfs"
    catalog = read(root / "catalog/songs.json")
    slots = {entry["slot"] for entry in catalog}
    require(catalog and all(0 < i < 1000 for i in slots), "invalid JP allocation")
    original = (ROM / DATABASE).read_bytes()
    merged = (rom / DATABASE).read_bytes()
    # All selected slots are above the highest original PV. This stronger invariant
    # also protects the original file's out-of-order, repeated and unrecognized fields.
    require(merged.startswith(original), "JP PV database lost its exact prefix")
    docs = _parse(merged[len(original) :], "added rows")[0]
    require(slots == docs.keys(), "tables and catalog differ")
    keys = [s.split(b"=", 1)[0] for s in merged.splitlines() if s.startswith(b"pv_")]
    gm, count = check_menu((ROM / LIST).read_bytes(), (rom / LIST).read_bytes(), slots)
    require(not (rom / "rom_switch/rom/pv_db_switch.txt").exists(), "Mix Mode override")
    base_sets, base_rows = _db((ROM / DB).read_bytes())
    sets, rows = _db((rom / DB).read_bytes())
    require(
        sets[: len(base_sets)] == base_sets and rows[: len(base_rows)] == base_rows,
        "original art changed",
    )
    by_name = {v[1]: v[2] for v in rows}
    atlas = _atlas(_unpack((rom / ALBUM).read_bytes())[1])
    jp = _atlas(jp_atlas())
    require(
        atlas["blocks"][: jp["nt"]] == jp["blocks"] and atlas["sprites"][: jp["ns"]] == jp["sprites"],
        "base thumbnail set mismatch",
    )
    seen_paths = {DATABASE, LIST, ALBUM, DB}
    if "assets" in manifest:
        from .module_assets import verify_product
        from .module_ids import NEW_FILES

        verify_product(rom, docs, manifest)
        seen_paths.update(NEW_FILES)
    sources = {}
    stats = Counter()
    groups = Counter()
    coordinates = Counter()
    report = []
    for row in catalog:
        identity, n = row["key"], row["slot"]
        pid, orig = identity.split("/pv-")
        orig = int(orig)
        fields = docs[n]
        check_chart_rows(fields, gm[n], row)
        prefix = f"pv_{n:03d}.".encode()
        for k in fields:
            key = prefix + k.encode()
            found = bisect_left(keys, key)
            require(found < len(keys) and keys[found] == key, f"binary search missed {key}")
        require(row["title"] == gm[n]["name"] == fields["song_name"], f"title mismatch {n}")
        paths = row["resources"]
        ready = MOD / "ready/songs" / pid
        item = read(ready / "songs.json")[0]
        for logical, target in paths.items():
            require(
                target.startswith("rom_switch/rom/") and target not in seen_paths,
                f"resource collision {target}",
            )
            require(
                digest(ready / item["resources"][logical]) == digest(rom / target),
                f"changed asset {target}",
            )
            seen_paths.add(target)
        files = {target.removeprefix("rom_switch/"): rom / target for target in paths.values()}
        wide = LONG_LYRIC in row.get("requires", [])
        if wide:
            require(manifest["purpose"] == LAB, "extended lyrics in ordinary product")
            long_lines = [
                v for k, v in fields.items() if k.startswith("lyric.") and len(v.encode()) > 75
            ]
            require(long_lines, "missing long Japanese lyrics")
            stats["longLyricSongs"] += 1
            stats["longLyricLines"] += len(long_lines)
        geometry = GEOMETRY in row.get("requires", [])
        if geometry:
            require(manifest["purpose"] == LAB, "experimental geometry in ordinary product")
            stats["geometrySongs"] += 1
        controls = bool(set(row.get("requires", [])) & {HEADER, MODE})
        charts = analyze_charts(
            fields, files, identity, long_lyrics=wide, geometry=geometry, controls=controls
        )
        require(
            charts
            == {paths[src].removeprefix("rom_switch/"): entry for src, entry in row["charts"].items()},
            f"chart revision or cue mismatch: {identity}",
        )
        require(
            fields["movie_file_name"] in files
            and fields["song_file_name"] in files
            and all(p in files for p in alternate_files(fields)),
            "audio/video path missing",
        )
        cover = ART + f"spr_sel_pv{n:03d}.farc"
        seen_paths.add(cover)
        member, data = _unpack((rom / cover).read_bytes())
        require(
            member == f"spr_sel_pv{n:03d}.bin"
            and data == _unpack((ready / "art/cover.farc").read_bytes())[1],
            "cover bytes changed",
        )
        ix = next(x[3] for x in sets if x[2] == member)
        for i, part in enumerate(("BG", "JK", "LOGO")):
            require(
                by_name[f"SPR_SEL_PV{n:03d}_SONG_{part}{n:03d}"] == (ix << 16) | i, "sprite ID mismatch"
            )
        t = by_name[f"SPR_SEL_PVTMB_{n:03d}"]
        require(t >> 16 == 3915 and atlas["sprites"][t & 65535] == f"{n:03d}", "thumbnail ID mismatch")
        src = ready / "art/thumbs.farc"
        album = digest(src)
        if album not in sources:
            sources[album] = pixel_checks(_atlas(_unpack(src.read_bytes())[1]), atlas)
        coordinates[sources[album](orig, n)] += 1
        stats["songs"] += 1
        stats["charts"] += len(charts)
        stats["targets"] += sum(c["targets"] for c in charts.values())
        stats["reviewedHeaderDifferences"] += sum(
            c["declared_format"] != c["header"] for c in charts.values()
        )
        stats["alternateTracks"] += len(alternate_files(fields))
        stats["extraExtreme"] += sum(
            c["difficulty"] == "extreme" and c["edition"] > 0 for c in charts.values()
        )
        stats["validatedThumbnails"] += 1
        groups[pid.rsplit("-", 1)[0]] += 1
        report.append(
            dict(
                slot=n,
                source=orig,
                key=identity,
                title=row["title"],
                charts=len(charts),
                alternates=len(alternate_files(fields)),
                revision=hashlib.sha256(
                    canonical(
                        sorted((c["difficulty"], c["edition"], c["revision"]) for c in charts.values())
                    )
                ).hexdigest(),
            )
        )
    require(seen_paths == {f[6:] for f in manifest["files"] if f.startswith("romfs/")}, "orphan file")
    result = dict(
        format="a1-windows-readback/1",
        kind=manifest["purpose"],
        variant=name,
        manifest=digest(root / "manifest.json"),
        gmBefore=count,
        gmAfter=count + len(slots),
        bytes=sum(f["bytes"] for f in manifest["files"].values()),
        files=len(manifest["files"]),
        stats=stats,
        groups=groups,
        sourceThumbnailLayouts=coordinates,
        entries=report,
    )
    if staged is not None:
        return result
    dest = MOD / "reports" / f"{name}-readback.json"
    save(dest, result)
    ts = dest.with_suffix(".tsv")
    with ts.with_suffix(".tmp").open("w", encoding="utf-8-sig", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(report[0]), delimiter="\t")
        writer.writeheader()
        for item in report:
            writer.writerow(
                {
                    k: ("'" + v if isinstance(v, str) and v.startswith(("=", "+", "-", "@")) else v)
                    for k, v in item.items()
                }
            )
    os.replace(ts.with_suffix(".tmp"), ts)
    print(f"{name}: GM {count} -> {count + len(slots)}. {dict(stats)}. {len(groups)} packs.")
    return result


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("name", choices=["single", "selected", "expanded", "extended", "modules"])
    analyze(p.parse_args().name)

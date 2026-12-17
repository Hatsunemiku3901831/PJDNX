"""In-memory two-song experiment. No ready-pack, media or mount side effects."""

import re
from collections import Counter, defaultdict
from hashlib import sha256
from pathlib import Path

from pjdios.common import (
    DLC,
    INDEX,
    INDEX_HASH,
    NS,
    PRIVATE,
    STEAM,
    TITLE,
    VERSION,
    digest,
    read,
    require,
    save,
)

from . import extract_song, inspect_dsc, merge_catalog, reserved_ids
from .catalog import DATABASE, LIST, _parse
from .pvlist import list_ids, unpack_list


def baseline(romfs, dlc):
    require(digest(INDEX) == INDEX_HASH, "unexpected content index")
    index = read(INDEX)
    require(
        (index["titleId"], index["gameVersion"]) == (TITLE, VERSION)
        and sorted(index["dlc"]) == sorted(DLC)
        and sorted(x.name for x in dlc.iterdir()) == sorted(DLC),
        "JP/DLC identity mismatch",
    )
    suffixes = (".dsc", "pv_db.txt", "pv_db_switch.txt", "pv_field.txt", "gm_pv_list_tbl.farc")
    expected = {entry["path"]: entry for entry in index["files"] if entry["path"].endswith(suffixes)}
    actual = {
        p.relative_to(NS).as_posix()
        for root in (romfs, dlc)
        for p in root.rglob("*")
        if p.name.lower().endswith(suffixes)
    }
    require(actual == expected.keys(), f"chart/table inventory mismatch: {actual ^ expected.keys()}")
    charts = {}
    by_filename = defaultdict(list)
    scripts = {}
    for relative in sorted(actual):
        path = NS / relative
        data = path.read_bytes()
        require(sha256(data).hexdigest() == expected[relative]["sha256"], f"hash mismatch: {relative}")
        if relative.endswith(".dsc"):
            info = inspect_dsc(data, source=relative)
            charts[relative] = info
            by_filename[path.name].append(relative)
        elif relative.endswith("pv_db.txt"):
            rows = dict(x.split("=", 1) for x in data.decode().splitlines() if "=" in x)
            for key, value in rows.items():
                if key.endswith(".script_file_name"):
                    scripts[f"{relative}:{key}"] = (value, rows.get(key[:-9] + "format"))
    pairs = Counter()
    unresolved = {}
    for key, (name, declared) in scripts.items():
        matches = by_filename[Path(name).name]
        if len(matches) != 1:
            unresolved[key] = {"logical": name, "candidates": matches}
        else:
            pairs[f"{declared} -> {charts[matches[0]]['header']:#010x}"] += 1
    return {
        "verified_files": len(actual),
        "dsc_count": len(charts),
        "headers": Counter(f"{info['header']:#010x}" for info in charts.values()),
        "dsc_review": [item for info in charts.values() for item in info["review"]],
        "unique_filename_pairs_only": pairs,
        "ambiguous_or_missing": unresolved,
        "reserved_ids": sorted(reserved_ids(romfs, dlc)),
    }


def candidate(pack, original, number):
    folder = STEAM / pack
    db = folder / "rom/mod_pv_db.txt"
    data = db.read_bytes()
    part, refs = extract_song(data, original, number, source=pack)
    songs, _ = _parse(data, pack, only=original)
    song = songs[original]
    lyrics = {int(k.split(".")[1]) for k in song if re.fullmatch(r"lyric\.\d+", k)}
    charts = {}
    for key, path in song.items():
        if key.endswith(".script_file_name"):
            raw = (folder / path).read_bytes()
            declared = int(song[key[:-9] + "format"], 16)
            info = inspect_dsc(raw, declared, source=f"{pack}/{path}", movie_only=True)
            info["sha256"] = sha256(raw).hexdigest()
            info["missing_lyrics"] = sorted(set(info["lyric_ids"]) - lyrics)
            charts[path] = info
    movie = folder / song["movie_file_name"]
    return part, {
        "pack": pack,
        "pv": original,
        "test_id": number,
        "source_sha256": sha256(data).hexdigest(),
        "references": refs,
        "declared_movie_present": movie.is_file(),
        "same_stem_usm_present": movie.with_suffix(".usm").is_file(),
        "charts": charts,
    }


def run():
    romfs, dlc = NS / "game/romfs", NS / "dlc"
    report = {
        "status": "static-review-only",
        "baseline": baseline(romfs, dlc),
        "candidates": [],
        "experiments": [],
    }
    parts = []
    base = (romfs / DATABASE).read_bytes()
    original = unpack_list((romfs / LIST).read_bytes())
    original_rows = Counter(
        x for x in original.splitlines(keepends=True) if not x.startswith(b"pv_list.data_list.length=")
    )
    for pack, pv, number in (("EdenClubMixPack", 1369, 900), ("EdenDarkPack", 1272, 901)):
        part, info = candidate(pack, pv, number)
        parts.append(part)
        report["candidates"].append(info)
        merged = merge_catalog(romfs, dlc, parts, include_list=True)
        require(merged[DATABASE].startswith(base), "original PV database changed")
        expanded = unpack_list(merged[LIST])
        require(original_rows <= Counter(expanded.splitlines(keepends=True)), "lost list rows")
        report["experiments"].append(
            {
                "songs_added": len(parts),
                "base_prefix_preserved": True,
                "list_records_before": len(list_ids(original)),
                "list_records_after": len(list_ids(expanded)),
                "sha256": {key: sha256(value).hexdigest() for key, value in merged.items()},
            }
        )
    save(PRIVATE / "songs/probe.json", report)
    print(
        "Static review only:",
        report["baseline"]["dsc_count"],
        "JP charts,",
        sum(len(x["charts"]) for x in report["candidates"]),
        "Eden charts,",
        len(parts),
        "songs. See private/songs/probe.json",
    )


if __name__ == "__main__":
    run()

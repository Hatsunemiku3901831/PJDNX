"""Read-only JP 1.0.8 ordinary chart controls and abnormal timestamp evidence."""

import re
import struct
from collections import Counter, defaultdict
from hashlib import sha256

from .common import (
    INDEX,
    INDEX_HASH,
    NS,
    PRIVATE,
    STEAM,
    check_plain,
    digest,
    read,
    require,
    save,
)
from .lyrics import _metadata
from .score_hooks import BUILD, MAIN_SHA
from .songs import extract_song, inspect_dsc
from .songs.dsc import _ARGC

CASES = {
    "EdenBeginnerPack": (1159, 1219, 1312),
    "EdenCatchyPopPack": (1174, 1007, 1289),
    "EdenClubMixPack": (1193, 1144),
    "EdenRockPack": (1172,),
    "EdenCutePack": (1125,),
}
FORMAT_MAX = 0x16030121
GROUPS = tuple(tuple((mask, code) for mask in (17, 2, 4, 8)) for code in (1, 3))


def run():
    evidence = _main_evidence()
    baseline = _baseline()
    samples = []
    for pack, pvs in CASES.items():
        root = STEAM / pack
        db = root / "rom/mod_pv_db.txt"
        for path in (root, db.parent, db, root / "rom/script"):
            check_plain(path)
        data = db.read_bytes()
        for pv in pvs:
            samples.append(_sample(root, pv, data))
    counts = Counter(c["finding"] for r in samples for c in r["charts"])
    save(
        PRIVATE / "controls/report.json",
        {
            "status": "evidence-only",
            "main": evidence,
            "baseline": baseline,
            "charts": counts,
            "samples": samples,
        },
    )
    print(f"{len(samples)} PV records, {sum(counts.values())} charts", dict(counts))
    print("Official normal mask runs", baseline["exact_normal_mode_runs"])


def _main_evidence():
    data = (NS / "code/updated/exefs/main").read_bytes()
    require(
        sha256(data).hexdigest() == MAIN_SHA
        and data[64:96].hex() == BUILD
        and data[:4] == b"NSO0"
        and data[12] & 3 == 0,
        "unexpected JP main",
    )
    text, text_rva, _ = struct.unpack_from("<3I", data, 16)
    ro, ro_rva, ro_len = struct.unpack_from("<3I", data, 32)
    section = data[ro : ro + ro_len]
    constants = {}
    for got, address, expected in (
        (0xCCF528, 0xB1EFAC, 0x10000000),
        (0xCCF530, 0xB1EFA8, FORMAT_MAX),
        (0xCCF538, 0xB1EFB0, 0x10101514),
    ):
        relocation = struct.pack("<3Q", got, 0x403, address)
        value = struct.unpack_from("<I", section, address - ro_rva)[0]
        require(section.count(relocation) == 1 and value == expected, f"constant at {address:#x}")
        constants[hex(got)] = {
            "rela": hex(ro_rva + section.index(relocation)),
            "constant_rva": hex(address),
            "value": hex(value),
        }
    points = (
        0x165D10,
        0x165D20,
        0x173D10,
        0x173D70,
        0x17FE1C,
        0x17FE2C,
        0x1833BC,
        0x1834EC,
        0x183F98,
        0x18489C,
        0x1848C8,
        0x1872C0,
        0x188250,
        0x18A320,
        0x18A36C,
        0x18A398,
        0x18A3D4,
        0x18A410,
        0x4BC570,
        0x4BC73C,
    )
    return {
        "sha256": MAIN_SHA,
        "build": BUILD,
        "relocations": constants,
        "instruction_bytes": {
            hex(p): data[text + p - text_rva : text + p - text_rva + 16].hex() for p in points
        },
    }


def _decode(data):
    """Independent read-only diagnostic framing; no sorting, clipping or normalization."""
    require(8 <= len(data) <= 180000 and len(data) % 4 == 0, "invalid DSC byte count")
    words = struct.unpack(f"<{len(data) // 4}i", data)
    require(0x10101514 <= words[0] <= FORMAT_MAX, "outside observed FT framing path")
    index = 1
    while index < len(words):
        op = words[index]
        require(0 <= op < len(_ARGC), f"unknown opcode {op} at +{index * 4:#x}")
        end = index + _ARGC[op] + 1
        require(end <= len(words), f"short command at +{index * 4:#x}")
        yield index * 4, op, words[index + 1 : end]
        if op == 0:
            require(end == len(words), "bytes after END")
            return
        index = end
    raise ValueError("missing END")


def _mode_shape(groups):
    return tuple(tuple(args) for args in groups.values()) == GROUPS


def inspect_control(data: bytes, declared: int, difficulty: str):
    """Classify observations. The result grants no admission to the fixed builder."""
    header = struct.unpack_from("<I", data)[0] if len(data) >= 4 else None
    groups = defaultdict(list)
    controls, abnormal = [], []
    counts = Counter()
    tick = high = 0
    music, movies = [], []
    affected = None
    for off, op, args in _decode(data):
        counts[op] += 1
        if op == 1:
            if affected is not None:
                affected["next_time"] = args[0]
            affected = None
            previous, tick = tick, args[0]
            if tick < high:
                affected = {
                    "off": off,
                    "previous": previous,
                    "tick": tick,
                    "high": high,
                    "behind_ticks": high - tick,
                    "ops": [],
                    "next_time": None,
                }
                abnormal.append(affected)
            high = max(high, tick)
            continue
        if affected is not None:
            affected["ops"].append([off, op, *args])
        if op == 26:
            groups[tick].append(args)
            controls.append(
                {
                    "off": off,
                    "tick": tick,
                    "mask": args[0],
                    "mode": args[1],
                    "normal_bit": bool(args[0] & 2),
                }
            )
        elif op == 25:
            music.append(tick)
        elif op == 67 and args[0] == 1:
            movies.append(tick)
    require(counts[25] == counts[32] == 1 and counts[1] and counts[6], "missing gameplay controls")
    if abnormal:
        if any(e["tick"] < 0 for e in abnormal):
            finding = "negative-time"
        elif any(e["ops"] or e["next_time"] is None for e in abnormal):
            finding = "occupied-rewind"
        else:
            finding = "empty-rewind"
    elif controls:
        finding = "mode-normal-pair" if difficulty == "normal" and _mode_shape(groups) else "other-mode"
    elif declared == FORMAT_MAX and header == 0x14050921:
        finding = "max-declaration"
    else:
        finding = "no-special-control"
    try:
        review = inspect_dsc(data, declared, movie_only=True)["review"]
    except ValueError as exc:
        review = [str(exc)]
    return {
        "sha256": sha256(data).hexdigest(),
        "bytes": len(data),
        "declared": hex(declared),
        "header": hex(header),
        "finding": finding,
        "modes": controls,
        "time_issues": abnormal,
        "movie_review": review,
        "opcodes": dict(counts),
        "music": music,
        "movie": movies,
    }


def _sample(root, pv, data):
    lyrics, _, active = _metadata(data, pv)
    pairs = re.findall(rf"(?m)^pv_{pv}\.([^=\r\n]+)=([^\r\n]*)", data.decode("utf-8-sig"))
    values = dict(pairs)
    problems = []
    try:
        extract_song(data, pv, pv, source=root.name)
    except ValueError as exc:
        problems.append(str(exc))
    wide = [i for i, row in lyrics.items() if len(row.get("lyric", b"")) > 75]
    charts = []
    for path in active:
        [stem] = [
            key.removesuffix("script_file_name")
            for key, val in pairs
            if val == path and key.endswith("script_file_name")
        ]
        check_plain(root / path)
        declared = int(values[stem + "script_format"], 16)
        info = inspect_control((root / path).read_bytes(), declared, stem.split(".")[1])
        charts.append({"path": path, "slot": stem, "edition": values[stem + "edition"], **info})
    return {
        "pack": root.name,
        "pv": pv,
        "db_sha256": sha256(data).hexdigest(),
        "charts": charts,
        "jp_long_ids": wide,
        "metadata_issues": problems,
    }


def _baseline():
    require(digest(INDEX) == INDEX_HASH, "unexpected JP content index")
    headers = defaultdict(list)
    exact = []
    negative = rewinds = count = 0
    index = read(INDEX)["files"]
    for entry in index:
        name = entry["path"]
        if not name.endswith(".dsc"):
            continue
        data = (NS / name).read_bytes()
        require(sha256(data).hexdigest() == entry["sha256"], f"changed official chart {name}")
        count += 1
        headers[name.split("/")[-1]].append(struct.unpack_from("<I", data)[0])
        modes = defaultdict(list)
        tick = 0
        for _, op, args in _decode(data):
            if op == 1:
                negative += args[0] < 0
                rewinds += args[0] < tick
                tick = args[0]
            elif op == 26:
                modes[tick].append(args)
        if name.endswith("_normal.dsc") and _mode_shape(modes):
            exact.append({"path": name, "sha256": entry["sha256"], "ticks": list(modes)})
    require(count == 771, "incomplete JP baseline")
    combinations = Counter()
    for entry in index:
        if not entry["path"].endswith("pv_db.txt"):
            continue
        db = (NS / entry["path"]).read_bytes()
        require(sha256(db).hexdigest() == entry["sha256"], "changed official database")
        values = dict(row.split("=", 1) for row in db.decode().splitlines() if "=" in row)
        for key, value in values.items():
            if not key.endswith(".script_file_name"):
                continue
            matches = headers[value.split("/")[-1]]
            if len(matches) == 1:
                declared = values.get(key.removesuffix("file_name") + "format")
                combinations[f"{declared}->{hex(matches[0])}"] += 1
    return {
        "charts": count,
        "negative_times": negative,
        "decreases": rewinds,
        "exact_normal_mode_runs": len(exact),
        "normal_examples": exact,
        "unique_filename_combinations": dict(combinations),
    }


if __name__ == "__main__":
    run()

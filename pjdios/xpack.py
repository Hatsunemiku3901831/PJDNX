"""Reviewed X Pack cover-only experiment, preserving the protected DSC stream."""

import csv
import hashlib
import struct
from collections import Counter

from .common import (
    INDEX,
    INDEX_HASH,
    NS,
    PRIVATE,
    PROFILE,
    STEAM,
    canonical,
    digest,
    read,
    require,
    save,
)
from .control_probe import _decode
from .eden import checked_file
from .lyrics import _metadata
from .scene_export import COVER, _silent_scene
from .scene_probe import KEEP, SCENE, _events, _handlers, _trace
from .songs import inspect_dsc
from .songs.catalog import _parse, alternate_files

X_COVER = "x-scene-to-jacket"
PACK = "EdenXPack"
PVS = (803, 805, 816, 818, 819, 820, 827)
ENTRIES = {(PACK, pv, slot): X_COVER for slot, pv in enumerate(PVS, 843)}
OUTPUT = PRIVATE / "scenes/x-pack.json"


def pins():
    groups = {pv: {} for pv in PVS}
    with (PROFILE / "eden-x.tsv").open(encoding="ascii", newline="") as f:
        for row in csv.DictReader(f, delimiter="\t"):
            group = groups[int(row["pv"])]
            require(row["path"] not in group, "duplicate X chart in profile")
            group[row["path"]] = row
    require(all(len(paths) == 3 for paths in groups.values()), "incomplete X Pack profile")
    return groups


PINS = pins()
REVIEW = {f"opcode {op} outside supported movie subset" for op in (26, 28, 83)}
REVISIONS = {r["projected"] for group in PINS.values() for r in group.values()}
GEOMETRY_818 = {r["projected"] for r in PINS[818].values()}


def project(pv):
    """Pin the entire source record, referenced media, original charts and projected bytes."""
    root = STEAM / PACK
    db = checked_file(root, "rom/mod_pv_db.txt").read_bytes()
    song = _parse(db, PACK, only=pv)[0][pv]
    _, _, paths = _metadata(db, pv)
    require(set(paths) == PINS[pv].keys(), f"PV{pv}: new or missing active chart")
    require(not (root / "rom/lyrics.txt").exists(), "review external X Pack lyrics")
    assets = [
        "rom/mod_pv_db.txt",
        song["song_file_name"],
        *alternate_files(song),
        "rom/2d/spr_sel_pvtmb.farc",
        f"rom/2d/spr_sel_pv{pv}.farc",
        *paths,
    ]
    if pv == 827:
        assets.append("rom/2d/aet_gam_pv827.bin")
    hashes = {p: digest(checked_file(root, p)) for p in assets}
    identity = hashlib.sha256(canonical(hashes)).hexdigest()
    require({r["inputs"] for r in PINS[pv].values()} == {identity}, f"PV{pv}: X Pack source changed")
    proof = {"source": hashes, "charts": {}}
    if pv == 827:
        proof["titleScene"] = _silent_scene((root / assets[-1]).read_bytes())
        require(song["pre_play_script"] == "1", "retain original PV827 pre-play flag")
    fields, proof["visualFields"] = film_fields(pv, song)
    charts = {}
    for path in paths:
        data = (root / path).read_bytes()
        difficulty = path.removesuffix(".dsc").rsplit("_", 1)[1]
        charts[path], proof["charts"][path] = project_chart(data, pv, difficulty)
        row = PINS[pv][path]
        require(
            hashes[path] == row["sha256"]
            and hashlib.sha256(charts[path]).hexdigest() == row["projected"],
            f"PV{pv}: unreviewed output {path}",
        )
    return fields, charts, proof


def film_fields(pv, song):
    """Retain the full voice roster, language fields, difficulty slots and timing."""
    result = dict(song)
    for key in ("motion.01", "pv_expression.file_name"):
        result.pop(key)
    if pv == 827:
        for key in (
            "motion2P.01",
            "motion3P.01",
            "disp2d.set_name",
            "disp2d.title_start_2d_field",
            "disp2d.title_end_2d_field",
        ):
            result.pop(key)
    for i in range(int(song["performer.num"])):
        prefix = f"performer.{i}."
        require(song[prefix + "type"] == "VOCAL" and result.pop(prefix + "size") == "NORMAL", "X cast")
        result[prefix + "pv_costume"] = "1"
    result.update(COVER, movie_file_name=f"rom/movie/pv_{pv}.mp4")
    edits = {
        k: [song.get(k), result.get(k)]
        for k in sorted(song.keys() | result.keys())
        if song.get(k) != result.get(k)
    }
    return b"".join(f"pv_{pv}.{k}={v}\n".encode() for k, v in sorted(result.items())), edits


def project_chart(data, pv, difficulty):
    original = inspect_dsc(data)
    require(original["header"] == 0x14050921 and original["music_ticks"] == 0, "unexpected X framing")
    mask = {"normal": 2, "hard": 4, "extreme": 8}[difficulty]
    result = bytearray(data[:4])
    initialized = flying = False
    modes, bars, fades, movies = [], [], [], []
    groups = Counter()
    removed = Counter()
    amplitudes = 0
    for offset, tick, op, payload in _events(data):
        if op in (65, 73, 43):
            raise ValueError(f"PV{pv} +{offset:#x}: unreviewed branch, sound or effect")
        if op in KEEP:
            result.extend(payload)
        elif op in SCENE:
            removed[SCENE[op]] += 1
        elif op in (67, 68):
            movies.append((tick, op, struct.unpack_from("<i", payload, 4)[0]))
        else:
            raise ValueError(f"PV{pv} +{offset:#x}: unexpected command {op}")
        if op == 1 and not initialized:
            initialized = True
            result.extend(struct.pack("<5i", 14, 1, 4, 0, 0))
        elif op == 25:
            require(initialized, "no initial X TIME")
            result.extend(struct.pack("<4i", 67, 1, 68, 1))
        elif op == 26:
            mode, action = struct.unpack_from("<2i", payload, 4)
            if mode & mask:
                modes.append(action)
        elif op == 28:
            bars.append((tick, *struct.unpack_from("<2i", payload, 4)))
        elif op == 58:
            flying = True
        elif op == 6:
            require(flying, "missing explicit flying time before X target")
            groups[tick] += 1
            _, x, y, _, _, amp, _ = struct.unpack_from("<7i", payload, 4)
            require(0 <= x <= 480000 and 0 <= y <= 272000, "X endpoint outside canvas")
            if amp > 2500:
                require(pv == 818 and amp == 3000, "X unexpected amplitude")
                amplitudes += 1
        elif op == 83:
            fades.append((original["end_ticks"] - tick, *struct.unpack_from("<2i", payload, 4)))
    require(movies == ([(0, 67, 1), (0, 68, 2)] if pv == 820 else []), "unreviewed X movie")
    require(modes == ([1, 3, 8, 9, 8, 9] if pv == 827 else [8, 9, 1, 3, 8, 9]), "X mode order")
    require(fades == [(100000, 1000, 0)] and max(groups) < original["end_ticks"] - 100000, "X fade")
    require(
        len(bars) <= 1 and all(t == 0 and 125 <= bpm <= 240 and v == 3 for t, bpm, v in bars), "X bar"
    )
    require(max(groups.values()) <= 4 and _trace(data) == _trace(result), "X protected stream changed")
    return bytes(result), dict(
        modes=modes,
        bars=bars,
        fades=fades,
        originalMovie=movies,
        omitted=removed,
        targets=original["targets"],
        maxGroup=max(groups.values()),
        amplitude3000=amplitudes,
        protected=hashlib.sha256(b"".join(_trace(data))).hexdigest(),
    )


def audit():
    handlers = _handlers()
    require(digest(INDEX) == INDEX_HASH, "unverified JP index")
    official = Counter()
    matches = {}
    bounds = []
    for item in read(INDEX)["files"]:
        name = item["path"]
        if not name.endswith(".dsc"):
            continue
        path = NS / name
        require(digest(path) == item["sha256"], f"changed JP chart {name}")
        modes, fades, end = [], [], None
        tick = 0
        for _, op, args in _decode(path.read_bytes()):
            if op == 1:
                tick = args[0]
            elif op == 26:
                modes.append(args)
            elif op == 28:
                bounds.append(args)
            elif op == 83:
                fades.append((tick, *args))
            elif op == 32:
                end = tick
        official["charts"] += 1
        if end is not None and fades == [(end - 100000, 1000, 0)]:
            official["fade"] += 1
            for difficulty, mask in (("normal", 2), ("hard", 4), ("extreme", 8)):
                if path.name == f"pv_610_{difficulty}.dsc":
                    actions = [v for k, v in modes if k & mask]
                    require(actions == [8, 9, 1, 3, 8, 9], "PV610 reference changed")
                    matches[difficulty] = dict(path=name, actions=actions, sha256=item["sha256"])
    require(len(matches) == 3 and official["charts"] == 771, "JP control sample")
    require(
        min(bounds) == (125, 3) and max(bounds) == (240, 3) and all(v == 3 for _, v in bounds), "JP bars"
    )
    official["bars"] = len(bounds)
    evidence = {n: project(n)[2] for n in PVS}
    save(OUTPUT, dict(handlers=handlers, jp=official, controls=matches, x=evidence))
    print("X Pack: verified 7 songs / 21 projections, JP controls", dict(official))


if __name__ == "__main__":
    audit()

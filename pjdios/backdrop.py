"""Use the song's own jacket for five sprite-driven PV backgrounds. Test variants only."""

import csv
import hashlib
import struct
from collections import Counter

from .common import PROFILE, STEAM, digest, require
from .eden import checked_file
from .scene_probe import _events, _trace
from .songs import inspect_dsc
from .songs.catalog import _parse


def profiles():
    groups = {}
    with (PROFILE / "backdrop.tsv").open(encoding="ascii", newline="") as src:
        for row in csv.DictReader(src, delimiter="\t"):
            key = row["pack"], int(row["pv"]), int(row["slot"])
            groups.setdefault(key, {})[row["path"]] = row
    return groups


GROUPS = profiles()
WIDE_TARGETS = {
    key for key, records in GROUPS.items() if any(row["geometry"] == "1" for row in records.values())
}
ADDED = struct.pack("<4i", 67, 1, 68, 1)
BACKGROUND = "sprite-background-to-jacket"


def add_still(blob):
    """Add one movie start pair. Removing precisely 16 bytes restores the entire original."""
    before = inspect_dsc(blob)
    require(before["opcodes"].keys() <= {0, 1, 4, 6, 14, 24, 25, 32, 58}, "unexpected source commands")
    targets = Counter()
    spot = None
    for offset, tick, op, cmd in _events(blob):
        if op == 6:
            targets[tick] += 1
            _, x, y, angle, dist, amp, freq = struct.unpack_from("<7i", cmd, 4)
            require(
                20000 <= x <= 456000
                and 34000 <= y <= 224000
                and abs(angle) <= 360000
                and 150000 <= dist <= 520000
                and 0 <= amp <= 1000
                and abs(freq) <= 2,
                "target outside reviewed sprite-song geometry",
            )
        elif op == 25:
            spot = offset + 4
    require(
        spot and targets and max(targets.values()) <= 4, "missing MUSIC_PLAY or invalid target group"
    )
    after = blob[:spot] + ADDED + blob[spot:]
    require(
        after[:spot] + after[spot + len(ADDED) :] == blob and _trace(blob) == _trace(after),
        "changed source command",
    )
    info = inspect_dsc(after, movie_only=True)
    require(
        info["movie_ticks"] == [before["music_ticks"]]
        and info["targets"] == before["targets"]
        and all(x.endswith(": TARGET geometry outside observed range") for x in info["review"]),
        "unexpected time or command change",
    )
    return after, dict(
        insert=spot,
        targets=before["targets"],
        cue=before["music_ticks"],
        groups=len(targets),
        maxGroup=max(targets.values()),
        bytesAdded=len(ADDED),
    )


def project(entry):
    pack, pv, _ = entry
    root = STEAM / pack
    path = checked_file(root, "rom/mod_pv_db.txt")
    source = digest(path)
    song = _parse(path.read_bytes(), pack, only=pv)[0][pv]
    require(
        "movie_file_name" not in song
        and "movie_surface" not in song
        and {k for k in song if k.startswith("field.")} == {"field.01.spr_set_back", "field.length"}
        and song["field.length"] == "1"
        and song["movie_pv_type"] == "ONLY",
        "unexpected background",
    )
    old = song.pop("field.01.spr_set_back")
    song.pop("field.length")
    song.update(movie_file_name=f"rom/movie/pv_{pv}.mp4", movie_surface="FRONT")
    text = b"".join(f"pv_{pv}.{key}={val}\n".encode() for key, val in sorted(song.items()))
    charts, proof = {}, {}
    for ref, r in GROUPS[entry].items():
        original = checked_file(root, ref)
        require(source == r["db"] and digest(original) == r["sha256"], "unreviewed sprite chart")
        modified, check = add_still(original.read_bytes())
        require(hashlib.sha256(modified).hexdigest() == r["projected"], "movie commands changed")
        charts[ref] = modified
        proof[ref] = dict(check, sha256=r["sha256"], projected=r["projected"])
    return text, charts, {"sprite": old, "charts": proof}

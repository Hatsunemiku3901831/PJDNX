"""Separate export padding from active tails; require all original chart endpoints to be covered."""

import subprocess
from concurrent.futures import ThreadPoolExecutor

import numpy as np

from .common import INDEX, NS, digest, read, require, save
from .media import FFMPEG
from .scene_probe import _events
from .songs import inspect_dsc
from .songs.catalog import disabled_script
from .voice_probe import JP, OUT, jobs, parse_catalog


def active_end(path):
    p = subprocess.run(
        [
            FFMPEG,
            "-nostdin",
            "-v",
            "error",
            "-xerror",
            "-i",
            path,
            "-ac",
            "1",
            "-ar",
            "8000",
            "-f",
            "f32le",
            "-",
        ],
        check=True,
        capture_output=True,
        timeout=90,
    )
    require(not p.stderr, f"audio decode error {path.name}")
    audio = np.frombuffer(p.stdout, dtype="<f4")
    energy = np.mean(audio[: len(audio) // 80 * 80].reshape(-1, 80) ** 2, axis=1)
    require(np.isfinite(energy).all() and energy.max() > 10 ** (-4.5), "no active signal")
    return [int(np.flatnonzero(energy > 10.0 ** (-db / 10))[-1] + 1) * 10 for db in (45, 55, 65)]


def last_targets(pv, db, index):
    song = {k: v[0] for k, v in db[pv].items()}
    charts = {}
    for k, name in song.items():
        if not k.endswith(".script_file_name") or disabled_script(song, k):
            continue
        matches = [p for p in index if p.startswith("game/romfs/") and p.endswith("/" + name)]
        require(len(matches) == 1, f"{name}: ambiguous original chart")
        path = NS / matches[0]
        require(digest(path) == index[matches[0]], f"changed JP chart {name}")
        raw = path.read_bytes()
        info = inspect_dsc(raw)
        last = max(t for _, t, op, _ in _events(raw) if op == 6)
        charts[name] = dict(
            sha256=index[matches[0]],
            lastTargetMs=(last - info["music_ticks"]) / 100,
            pvEndMs=(info["end_ticks"] - info["music_ticks"]) / 100,
        )
    require(charts, f"no JP charts for {pv}")
    return charts


def main():
    cases, _, source = jobs()
    analysis = read(OUT / "analysis.json")
    require(analysis["source"] == source, "changed alternate source")
    by_pv = {
        r["pv"]: r
        for r in analysis["results"]
        if r["tracks"] and all(t.get("aligned") == 5 for t in r["tracks"])
    }
    originals = parse_catalog(JP.read_bytes(), JP)[0]
    idx = {f["path"]: f["sha256"] for f in read(INDEX)["files"]}

    def compare(case):
        pv, base, filenames = case
        row = by_pv[pv]
        require(digest(base) == row["base"]["sha256"], "changed original signal")
        charts = last_targets(pv, originals, idx)
        last = max(r["lastTargetMs"] for r in charts.values())
        original_end = active_end(base)
        tracks = []
        for (index, path), t in zip(filenames, row["tracks"], strict=True):
            require(t["index"] == index and t["signal"]["sha256"] == digest(path), "changed alternate")
            deltas = [a - b for a, b in zip(active_end(path), original_end, strict=True)]
            margin = t["signal"]["samples8k"] / 8 - last
            matched = bool(
                margin > 0 and t["aligned"] == 5 and (t["candidate"] or max(map(abs, deltas)) <= 250)
            )
            tracks.append(
                dict(
                    index=index,
                    file=path.name,
                    sha256=t["signal"]["sha256"],
                    afterLastTargetMs=round(margin, 3),
                    durationDeltaMs=t["deltaMs"],
                    tailDeltaMs=deltas,
                    passed=matched,
                )
            )
        return dict(pv=pv, charts=charts, tracks=tracks, passed=all(t["passed"] for t in tracks))

    with ThreadPoolExecutor(3) as pool:
        result = list(pool.map(compare, [c for c in cases if c[0] in by_pv]))
    require(len(result) == len(by_pv), "missing alternate group")
    save(
        OUT / "tails.json",
        dict(
            analysis=digest(OUT / "analysis.json"),
            db=source,
            thresholdsDbfs=[-45, -55, -65],
            groups=result,
        ),
    )
    print(
        "Core complete groups with onset and tail evidence:",
        [(r["pv"], len(r["tracks"])) for r in result if r["passed"]],
    )


if __name__ == "__main__":
    main()

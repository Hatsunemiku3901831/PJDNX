"""Measure decoded audio alignment of public DML-style alternate tracks against JP originals."""

import argparse
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor

import numpy as np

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
from .eden import checked_file, parse_catalog
from .media import FFMPEG, _probe

CORE = STEAM / "EdenProject_Core"
JP = NS / "game/romfs/rom_switch/rom/pv_db.txt"
OUT = PRIVATE / "voices"
RATE = 8000
STEP = 80


def envelope(path):
    check_plain(path)
    stream = _probe(path)["streams"]
    require(
        len(stream) == 1 and stream[0]["codec_name"] == "vorbis" and stream[0]["channels"] in (2, 4),
        f"expected stereo or quad Vorbis: {path.name}",
    )
    # Decode to a pipe. Only the numerical onset/energy envelope is used in memory.
    process = subprocess.run(
        [
            FFMPEG,
            "-v",
            "error",
            "-nostdin",
            "-xerror",
            "-protocol_whitelist",
            "file,pipe",
            "-i",
            path,
            "-vn",
            "-ac",
            "1",
            "-ar",
            str(RATE),
            "-f",
            "f32le",
            "-",
        ],
        check=True,
        capture_output=True,
        timeout=90,
    )
    require(not process.stderr, f"audio errors: {path.name}")
    samples = np.frombuffer(process.stdout, dtype="<f4")
    require(samples.size >= RATE * 10 and np.isfinite(samples).all(), f"invalid signal: {path.name}")
    frames = samples[: len(samples) // STEP * STEP].reshape(-1, STEP)
    # Log RMS change in several frequency regions emphasizes shared backing rhythm.
    spectrum = np.abs(np.fft.rfft(frames * np.hanning(STEP), axis=1)) ** 2
    levels = np.stack(
        [spectrum[:, a:b].sum(axis=1) for a, b in ((1, 4), (4, 11), (11, 24), (24, 40))], axis=1
    )
    events = np.maximum(0, np.diff(np.log1p(levels * 500), axis=0))
    info = {
        "samples8k": len(samples),
        "rate": int(stream[0]["sample_rate"]),
        "channels": stream[0]["channels"],
        "sha256": digest(path),
        "bytes": path.stat().st_size,
    }
    return info, events


def lags(first, second):
    n = min(len(first), len(second))
    require(n > 500, "insufficient duration")
    measurements = []
    for start, end in zip(
        np.linspace(100, n - 100, 6, dtype=int)[:-1], np.linspace(100, n - 100, 6, dtype=int)[1:]
    ):
        ref = first[start:end]
        src = second[start - 100 : end + 100]
        ref = ref - ref.mean(axis=0)
        src = src - src.mean(axis=0)
        factor = np.sqrt((ref * ref).sum(axis=0) * (src * src).sum(axis=0))
        corr = np.stack([np.correlate(src[:, i], ref[:, i], mode="valid") for i in range(4)], axis=1)
        values = (corr / np.maximum(factor, 1e-9)).mean(axis=1)
        peak = int(np.argmax(values))
        measurements.append({"lagMs": (peak - 100) * 10, "correlation": round(float(values[peak]), 4)})
    return measurements


def analyze(job):
    pv, base, tracks = job
    try:
        original, a = envelope(base)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        return {"pv": pv, "candidate": False, "tracks": [], "issue": str(error)[:200]}
    results = []
    for index, path in tracks:
        try:
            alt, b = envelope(path)
            offsets = lags(a, b)
            delta = round((alt["samples8k"] - original["samples8k"]) / 8, 3)
            aligned = sum(m["correlation"] >= 0.22 and abs(m["lagMs"]) <= 20 for m in offsets)
            results.append(
                {
                    "index": index,
                    "file": path.name,
                    "signal": alt,
                    "deltaMs": delta,
                    "windows": offsets,
                    "aligned": aligned,
                    "candidate": abs(delta) <= 250 and aligned == 5,
                }
            )
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            results.append(
                {"index": index, "file": path.name, "candidate": False, "issue": str(error)[:200]}
            )
    return {
        "pv": pv,
        "base": original,
        "tracks": results,
        "candidate": bool(results) and all(r["candidate"] for r in results),
    }


def jobs():
    require(digest(INDEX) == INDEX_HASH, "stale JP identity")
    index = {item["path"]: item["sha256"] for item in read(INDEX)["files"]}
    require(digest(JP) == index[JP.relative_to(NS).as_posix()], "changed JP PV database")
    source = checked_file(CORE, "rom/mod_pv_db.txt")
    pinned = next(
        p
        for p in read(PRIVATE / "eden/inventory.json")["local_eden_packages"]
        if p["package"] == "EdenProject_Core"
    )
    require(digest(source) == pinned["pv_database"]["sha256"], "stale Core inventory")
    records, _, findings = parse_catalog(source.read_bytes(), source)
    jp = parse_catalog(JP.read_bytes(), JP)[0]
    jobs_list = []
    rejected = []
    for pv in sorted(jp.keys() & records.keys()):
        row = records[pv]
        if "another_song.length" not in row:
            continue
        try:
            require("another_song.length" not in jp[pv], "JP already has alternate recordings")
            require(
                not any(
                    f.get("pv") == pv and f.get("key", "").startswith("another_song.") for f in findings
                ),
                "duplicate alternate metadata",
            )
            source_name = row["song_file_name"][0]
            require(
                source_name == jp[pv]["song_file_name"][0] == f"rom/sound/song/pv_{pv:03d}.ogg",
                "main track declaration differs",
            )
            originals = [
                s for s in index if s.startswith("game/romfs/") and s.endswith("/" + source_name)
            ]
            require(len(originals) == 1, "ambiguous main track")
            base = NS / originals[0]
            require(digest(base) == index[originals[0]], "changed JP audio")
            tracks = []
            for n in range(1, int(row["another_song.length"][0])):
                ref = row[f"another_song.{n}.song_file_name"][0]
                require(
                    re.fullmatch(rf"rom/sound/song/pv_{pv:03d}_[a-zA-Z0-9_]+\.ogg", ref),
                    "alternate path outside song identity",
                )
                p = checked_file(CORE, ref)
                require(p.is_file(), "alternate missing in Core")
                require(
                    not any(s.lower().endswith("/" + ref.lower()) for s in index),
                    "collision with original track",
                )
                tracks.append((n, p))
            jobs_list.append((pv, base, tracks))
        except (KeyError, ValueError) as error:
            rejected.append({"pv": pv, "issue": str(error)})
    return jobs_list, rejected, digest(source)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, choices=range(1, 7), default=4)
    args = parser.parse_args()
    cases, rejected, source = jobs()
    print("JP/Core pairs", len(cases), "excluded before decode", len(rejected), flush=True)
    with ThreadPoolExecutor(args.jobs) as pool:
        measured = list(pool.map(analyze, cases))
    report = {"format": "jp-core-audio/1", "source": source, "excluded": rejected, "results": measured}
    save(OUT / "analysis.json", report)
    good = [r for r in measured if r["candidate"]]
    print(
        "All alternates match the exploratory onset limits:",
        len(good),
        "songs,",
        sum(len(r["tracks"]) for r in good),
        "alternate tracks",
    )


if __name__ == "__main__":
    main()

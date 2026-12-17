"""Match three decoded frames of every published test movie to the source song jackets."""

import argparse
import subprocess
from concurrent.futures import ThreadPoolExecutor

import numpy as np
from PIL import Image

from .common import PRIVATE, STEAM, digest, read, require, save
from .media import FFMPEG
from .static_movie import _cover

PRODUCT = PRIVATE / "products/ensemble/MOD"
OUT = PRIVATE / "probe/jacket-readback.json"
CROP = 512


def audit(workers):
    manifest = PRODUCT / "manifest.json"
    before = digest(manifest)
    sources = read(PRIVATE / "probe/source-parity.json")
    require(sources["manifest"] == before, "rerun Sources before jacket verification")
    selected = {row["slot"]: row for row in sources["songs"]}
    songs = read(PRODUCT / "catalog/songs.json")
    require({song["slot"] for song in songs} == selected.keys(), "different song identity set")
    with ThreadPoolExecutor(workers) as pool:
        jobs = list(pool.map(lambda song: reference(song, selected[song["slot"]]), songs))
        titles = [row["pv"] for row in jobs]
        refs = np.stack([row.pop("fingerprint") for row in jobs])
        require(len(titles) == len(set(titles)), "repeated song number")
        checks = list(pool.map(lambda row: compare_frames(row, titles, refs), jobs))
    require(digest(manifest) == before, "movie selection changed during check")
    frames = [f for row in checks for f in row["checked"]]
    report = dict(
        manifest=before,
        songs=checks,
        samples=len(frames),
        maxMeanChannelError=max(f["mae"] for f in frames),
        minRunnerUpGap=min(f["runnerUpGap"] for f in frames),
    )
    save(OUT, report)
    print(
        f"Jackets: {len(jobs)} exact original-to-preview matches, {len(frames)} published MP4 samples matched. "
        f"Max mean error {report['maxMeanChannelError']}, minimum gap {report['minRunnerUpGap']}"
    )


def reference(song, source):
    pv = source["pv"]
    cover = STEAM / source["pack"] / f"rom/2d/spr_sel_pv{pv}.farc"
    folder = PRIVATE / "media" / str(pv)
    info = read(folder / "report.json")
    preview = folder / "preview.png"
    require(
        digest(cover) == info["cover_sha256"] and digest(preview) == info["preview_sha256"],
        f"PV{pv}: wrong original or preview",
    )
    (movie,) = [p for p in song["resources"].values() if p.endswith(".mp4")]
    require(
        digest(PRODUCT / "romfs" / movie) == info["movie_sha256"] and info["frame_rate"] == "30/1",
        f"PV{pv}: changed output movie",
    )
    rgba, name = _cover(cover)
    require(
        name == info["sprite"] and rgba.width <= CROP and rgba.height <= CROP,
        f"PV{pv}: cover dimensions",
    )
    with Image.open(preview) as file:
        require(file.size == (1280, 720) and file.mode == "RGB", f"PV{pv}: preview layout")
        actual = np.asarray(file)
    expected = np.zeros_like(actual)
    x, y = (1280 - rgba.width) // 2, (720 - rgba.height) // 2
    raw = np.asarray(rgba, dtype=np.uint16)
    expected[y : y + rgba.height, x : x + rgba.width] = (raw[:, :, :3] * raw[:, :, 3:4] + 127) // 255
    require(np.array_equal(expected, actual), f"PV{pv}: wrong source pixels in preview")
    return dict(
        pv=pv,
        slot=song["slot"],
        path=movie,
        frames=info["frames"],
        sha256=info["movie_sha256"],
        fingerprint=signature(actual[104:616, 384:896]),
    )


def signature(pixels):
    return pixels.reshape(32, 16, 32, 16, 3).mean(axis=(1, 3), dtype=np.float32)


def nearest(frame, titles, refs, expected):
    errors = np.abs(refs - signature(frame)).mean(axis=(1, 2, 3))
    first, runner = np.argsort(errors)[:2]
    require(
        titles[first] == expected and errors[first] < errors[runner],
        f"PV{expected}: closest frame is PV{titles[first]} or ambiguous",
    )
    return dict(
        mae=round(float(errors[first]), 4),
        runnerUp=titles[runner],
        runnerUpGap=round(float(errors[runner] - errors[first]), 4),
    )


def compare_frames(row, titles, refs):
    length = row["frames"]
    results = []
    for n in (0, length // 2, length - 1):
        # Seek between the preceding and requested PTS to avoid rounding over the last frame.
        time = f"{max(0, n - 0.5) / 30:.8f}"
        command = [
            FFMPEG,
            "-v",
            "error",
            "-nostdin",
            "-xerror",
            "-threads",
            "1",
            "-ss",
            time,
            "-i",
            PRODUCT / "romfs" / row["path"],
            "-map",
            "0:v:0",
            "-frames:v",
            "1",
            "-filter_threads",
            "1",
            "-vf",
            "crop=512:512:384:104",
            "-pix_fmt",
            "rgb24",
            "-f",
            "rawvideo",
            "pipe:1",
        ]
        proc = subprocess.run(command, capture_output=True, check=True, timeout=60)
        require(
            not proc.stderr and len(proc.stdout) == CROP * CROP * 3, f"PV{row['pv']}: frame {n} decode"
        )
        frame = np.frombuffer(proc.stdout, np.uint8).reshape(CROP, CROP, 3)
        results.append({"index": n, **nearest(frame, titles, refs, row["pv"])})
    return dict(row, checked=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=3, choices=range(1, 7))
    audit(parser.parse_args().jobs)

"""Offline media adapter; does not decrypt or use keys."""

import json
import shutil
import subprocess
from decimal import Decimal
from fractions import Fraction
from pathlib import Path

from . import modkit
from .common import MACOS, PRIVATE, require

if MACOS:
    FFMPEG = Path(shutil.which("ffmpeg") or "ffmpeg")
    FFPROBE = Path(shutil.which("ffprobe") or "ffprobe")
else:
    TOOLS = PRIVATE / "media/tools/ffmpeg-N-123073-g743df5ded9-win64-gpl-shared/bin"
    FFMPEG = TOOLS / "ffmpeg.exe"
    FFPROBE = TOOLS / "ffprobe.exe"


def _run(exe, args):
    p = subprocess.run(
        [str(exe), *map(str, args)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if p.returncode or p.stderr.strip():
        raise ValueError(f"{exe.name} failed (exit {p.returncode}): {p.stderr[:1600]}")
    return p.stdout


def _probe(path, frames=False):
    args = ["-v", "error", "-show_streams", "-show_format"]
    if frames:
        args += [
            "-select_streams",
            "v:0",
            "-show_frames",
            "-show_entries",
            "frame=best_effort_timestamp_time",
        ]
    return json.loads(_run(FFPROBE, args + ["-of", "json", path]))


def _decode(path, kind):
    _run(
        FFMPEG,
        [
            "-v",
            "error",
            "-xerror",
            "-nostdin",
            "-i",
            path,
            "-map",
            "0:" + kind + ":0",
            "-f",
            "null",
            "-",
        ],
    )


def _timeline(data):
    out = []
    for f in data.get("frames", []):
        require("best_effort_timestamp_time" in f, "missing frame timestamp")
        out.append(Decimal(f["best_effort_timestamp_time"]))
    require(out and all(b > a for a, b in zip(out, out[1:])), "empty or non-monotonic frame timestamps")
    return out


def _compare(a, b):
    require(len(a) == len(b), "frame count differs")
    require(
        all(abs(x - y) <= Decimal("0.0000122") for x, y in zip(a, b)),
        "frame timestamps differ by more than one 90 kHz tick",
    )


def inspect_usm(usm: Path, ogg: Path) -> dict:
    """Diagnose input without generating media or claiming timestamp preservation."""
    sound = _probe(ogg)
    _decode(ogg, "a")
    source = _probe(usm)
    _decode(usm, "v")
    return {
        "source_streams": source["streams"],
        "ogg_streams": sound["streams"],
        "warning": "USM chunk timestamps are not independently validated",
    }


def _audio(ogg):
    return Fraction(modkit.call("media-audio", {"ogg": str(ogg)})["duration"])


def _frames(ogg_duration, end_ticks):
    return modkit.call("media-frames", dict(ogg_duration=str(ogg_duration), end_ticks=end_ticks))["frames"]


def verify(movie: Path, ogg: Path, end_ticks: int) -> dict:
    return modkit.call("media-verify", dict(movie=str(movie), ogg=str(ogg), end_ticks=end_ticks))

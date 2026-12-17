"""Offline media adapter; does not decrypt or use keys."""

import json
import shutil
import subprocess
from decimal import Decimal
from fractions import Fraction
from pathlib import Path

from .common import MACOS, PRIVATE, digest, require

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
    obj = _probe(ogg)
    streams = obj["streams"]
    require(
        len(streams) == 1
        and streams[0]["codec_type"] == "audio"
        and streams[0]["codec_name"] == "vorbis",
        "expected one Vorbis stream",
    )
    s = streams[0]
    require("duration_ts" in s and "time_base" in s, "missing precise OGG duration")
    duration = int(s["duration_ts"]) * Fraction(s["time_base"])
    require(duration > 0, "invalid OGG duration")
    _decode(ogg, "a")
    return duration


def _frames(ogg_duration, end_ticks):
    require(
        isinstance(end_ticks, int) and not isinstance(end_ticks, bool) and end_ticks > 0,
        "invalid chart end",
    )
    duration = max(ogg_duration, Fraction(end_ticks, 100000))
    return (duration.numerator * 30 + duration.denominator - 1) // duration.denominator


def verify(movie: Path, ogg: Path, end_ticks: int) -> dict:
    duration = _audio(ogg)
    expected = _frames(duration, end_ticks)
    obj = _probe(movie)
    streams = obj["streams"]
    require(
        len(streams) == 1 and streams[0]["codec_type"] == "video",
        "movie must have one video and no audio",
    )
    s = streams[0]
    require(
        s["codec_name"] == "h264"
        and s.get("pix_fmt") == "yuv420p"
        and (s["width"], s["height"]) == (1280, 720)
        and s["avg_frame_rate"] == "30/1",
        "unexpected movie format",
    )
    frames = _probe(movie, True).get("frames", [])
    require(len(frames) == expected, "movie frame count differs")
    for i, f in enumerate(frames):
        require(
            "best_effort_timestamp_time" in f
            and abs(Fraction(f["best_effort_timestamp_time"]) - Fraction(i, 30)) <= Fraction(1, 1000000),
            "movie timestamp differs",
        )
    _decode(movie, "v")
    return {
        "status": "verified",
        "movie_sha256": digest(Path(movie)),
        "ogg_sha256": digest(Path(ogg)),
        "end_ticks": end_ticks,
        "ogg_duration": str(duration),
        "frames": expected,
        "frame_rate": "30/1",
        "duration": str(Fraction(expected, 30)),
        "duration_policy": "ceil(max(chart ticks/100000, OGG duration)*30)/30; extends by less than one frame",
        "video": {
            k: s.get(k)
            for k in (
                "codec_name",
                "profile",
                "pix_fmt",
                "width",
                "height",
                "avg_frame_rate",
                "nb_frames",
            )
        },
    }

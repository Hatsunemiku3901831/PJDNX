"""PV1500 offline signal diagnostics; outputs no media and makes no song edits."""

import json
import subprocess
from hashlib import sha256

import numpy as np

from .common import PRIVATE, STEAM, require, save
from .eden import parse_catalog
from .media import FFMPEG, _probe
from .scene_probe import _events
from .songs.dsc import inspect_dsc
from .voice_probe import envelope, lags
from .voice_tails import active_end

RATE = 8000
HOP = 80
PACK = STEAM / "EdenClubMixPack"
FILES = {
    0: ("pv_1500.ogg", "82b6e726ba3b77f9bfdc5165d1f8c2b9f0dcbc01f71559275c0ca442dca138f0"),
    1: ("pv_1500_squad.ogg", "23411be11e4fc650bd01c122ac0b4f6b29ee6823b8aaab200e9d95c090db67ab"),
    2: ("pv_1500_single.ogg", "9d4dcbbab7758f8942e84cd3062eb08db5747bb89c2103dc89c9cb83535c18d0"),
    3: ("pv_1500_mafu.ogg", "f1ccc7e561c665ecaa9a6436e9e4e9f37fae94988ad2f5ab81bd3bdfc07fa565"),
    4: ("pv_1500_alpha.ogg", "0c1cdfac0bf128b96d63e7fccf006bdd3d45e14b6db3ca6332b69850912d4bec"),
}


def features(signal):
    """Temporal spectral shape in eight bands, independently for mid and stereo side."""
    result = {}
    for name, track in [
        ("mid", (signal[:, 0] + signal[:, 1]) * 0.5),
        ("side", (signal[:, 0] - signal[:, 1]) * 0.5),
    ]:
        frames = np.lib.stride_tricks.sliding_window_view(track, 256)[::HOP]
        spec = np.abs(np.fft.rfft(frames * np.hanning(256), axis=1)) ** 2
        bins = ((2, 5), (5, 9), (9, 15), (15, 24), (24, 37), (37, 55), (55, 82), (82, 128))
        power = np.stack([spec[:, a:b].sum(axis=1) for a, b in bins], axis=1)
        level = np.log1p(power * 100)
        # Positive spectral flux in eight independent bands; no lyrics/audio output.
        result[name] = np.maximum(0, np.diff(level, axis=0)).astype(np.float32)
    return result


def windows(ref, alt, *, count=9, radius=100, guard=8):
    """Per-window normalized correlation, competing peak and linear lag trend."""
    n = min(len(ref), len(alt))
    require(n > 2 * radius + count * 20, "signal too short")
    bounds = np.linspace(radius, n - radius, count + 1, dtype=int)
    measurements = []
    for start, end in zip(bounds[:-1], bounds[1:]):
        x = ref[start:end].astype(np.float64)
        y = alt[start - radius : end + radius].astype(np.float64)
        x -= x.mean(axis=0)
        size = len(x)
        sx = np.sqrt(np.sum(x * x, axis=0))
        vals = []
        for d in range(2 * radius + 1):
            segment = y[d : d + size]
            centered = segment - segment.mean(axis=0)
            denom = sx * np.sqrt(np.sum(centered * centered, axis=0))
            vals.append(
                float(
                    np.mean(
                        np.divide(
                            np.sum(x * centered, axis=0),
                            denom,
                            out=np.zeros_like(denom),
                            where=denom > 1e-12,
                        )
                    )
                )
            )
        vals = np.asarray(vals)
        best = int(np.argmax(vals))
        masked = vals.copy()
        masked[max(0, best - guard) : min(len(vals), best + guard + 1)] = -np.inf
        second = int(np.argmax(masked))
        peak = float(vals[best])
        runner = float(vals[second])
        measurements.append(
            {
                "center_s": round((start + end) * HOP / (2 * RATE), 3),
                "lag_ms": (best - radius) * 10,
                "correlation": round(peak, 5),
                "competing_lag_ms": (second - radius) * 10,
                "competing_correlation": round(runner, 5),
                "ambiguous_peak": bool(peak > 0 and runner >= peak * 0.95),
            }
        )
    usable = [m for m in measurements if not m["ambiguous_peak"]]
    slope = (
        float(np.polyfit([m["center_s"] for m in usable], [m["lag_ms"] for m in usable], 1)[0])
        if len(usable) >= 3
        else None
    )
    return {
        "windows": measurements,
        "unambiguous": len(usable),
        "lag_slope_ms_per_second": round(slope, 5) if slope is not None else None,
        "lag_spread_ms": max(m["lag_ms"] for m in measurements) - min(m["lag_ms"] for m in measurements),
    }


def decode(path, expected):
    raw = path.read_bytes()
    actual = sha256(raw).hexdigest()
    require(actual == expected, f"changed audio: {path.name}")
    probe = _probe(path)
    streams = probe["streams"]
    require(len(streams) == 1 and streams[0]["codec_name"] == "vorbis", "expected Vorbis")
    p = subprocess.run(
        [
            str(FFMPEG),
            "-v",
            "error",
            "-nostdin",
            "-xerror",
            "-protocol_whitelist",
            "file,pipe",
            "-i",
            str(path),
            "-vn",
            "-ac",
            "2",
            "-ar",
            str(RATE),
            "-f",
            "f32le",
            "-",
        ],
        capture_output=True,
        check=True,
        timeout=120,
    )
    require(not p.stderr, "decode error")
    audio = np.frombuffer(p.stdout, dtype="<f4")
    require(
        len(audio) % 2 == 0 and len(audio) > RATE * 20 and np.isfinite(audio).all(), "bad decoded audio"
    )
    return {
        "name": path.name,
        "sha256": actual,
        "bytes": len(raw),
        "source_rate": int(streams[0]["sample_rate"]),
        "source_channels": streams[0]["channels"],
        "decoded_frames": len(audio) // 2,
        "decoded_rate": RATE,
    }, audio.reshape(-1, 2)


def run():
    prior = json.loads((PRIVATE / "eden-remaining/report.json").read_text(encoding="utf8"))
    old = next(
        s for s in prior["songs"] if s.get("pv") == 1500 and s["archive"]["来源包"] == "EdenClubMixPack"
    )
    db = PACK / "rom/mod_pv_db.txt"
    raw = db.read_bytes()
    require(
        sha256(raw).hexdigest() == "23db4c0e84ceea510902e83e52f10d3485692328740782ecaadf8a7ae4f9a2c2",
        "source database changed",
    )
    data, _, issues = parse_catalog(raw, db)
    row = data[1500]
    require(not [i for i in issues if i.get("pv") == 1500], "duplicate PV declaration")
    expected = ["rom/sound/song/" + FILES[i][0] for i in range(1, 4)] + [
        "rom/sound/song/pv_500_alpha.ogg"
    ]
    declared = [row[f"another_song.{i}.song_file_name"][0] for i in range(1, 5)]
    require(declared == expected and row["another_song.length"][0] == "5", "changed declarations")
    require(not (PACK / expected[3]).exists(), "declared alpha now exists; reassess identity")
    require(
        {i: v[1] for i, v in FILES.items() if i}
        == {a["index"]: a["observed"]["sha256"] for a in old["alternates"]},
        "old evidence changed",
    )
    require(FILES[0][1] == old["onset_analysis"]["base"]["sha256"], "old main evidence changed")
    chart_results = []
    for path, prior_chart in old["charts"].items():
        rawchart = (PACK / path).read_bytes()
        require(
            sha256(rawchart).hexdigest() == prior_chart["sha256"],
            "chart changed since previous evidence",
        )
        info = inspect_dsc(rawchart, source=path)
        last = max(t for _, t, op, _ in _events(rawchart) if op == 6)
        chart_results.append(
            {
                "path": path,
                "sha256": prior_chart["sha256"],
                "last_target_after_music_ms": (last - info["music_ticks"]) / 100,
            }
        )
    last_target = max(c["last_target_after_music_ms"] for c in chart_results)
    audio = {}
    all_features = {}
    old_envelopes = {}
    tails = {}
    for i, (name, expected_hash) in FILES.items():
        path = PACK / "rom/sound/song" / name
        info, samples = decode(path, expected_hash)
        audio[i] = info
        all_features[i] = features(samples)
        check, old_envelopes[i] = envelope(path)
        require(check["sha256"] == expected_hash, "inconsistent decode source")
        tails[i] = active_end(path)
    tracks = []
    for i in range(1, 5):
        onset = lags(old_envelopes[0], old_envelopes[i])
        delta = (audio[i]["decoded_frames"] - audio[0]["decoded_frames"]) / 8
        onset_ok = sum(w["correlation"] >= 0.22 and abs(w["lagMs"]) <= 20 for w in onset) == 5
        standard = onset_ok and abs(delta) <= 250
        tail_delta = [a - b for a, b in zip(tails[i], tails[0], strict=True)]
        margin = audio[i]["decoded_frames"] / 8 - last_target
        tail_gate = onset_ok and margin > 0 and (abs(delta) <= 250 or max(map(abs, tail_delta)) <= 250)
        tracks.append(
            {
                "slot": i,
                "declared": declared[i - 1],
                "candidate_path": "rom/sound/song/" + FILES[i][0],
                "audio": audio[i],
                "duration_delta_ms": delta,
                "previous_method": onset,
                "previous_primary_gate_pass": standard,
                "tail_delta_ms": tail_delta,
                "after_last_target_ms": round(margin, 3),
                "previous_tail_gate_pass": tail_gate,
                "mid": windows(all_features[0]["mid"], all_features[i]["mid"]),
                "stereo_side": windows(all_features[0]["side"], all_features[i]["side"]),
            }
        )
    result = {
        "pv": 1500,
        "database_sha256": sha256(raw).hexdigest(),
        "ffmpeg_sha256": sha256(FFMPEG.read_bytes()).hexdigest(),
        "prior_report_sha256": sha256((PRIVATE / "eden-remaining/report.json").read_bytes()).hexdigest(),
        "base": audio[0],
        "charts": chart_results,
        "tracks": tracks,
        "alias_candidate_only": {"declared": declared[3], "present": FILES[4][0]},
        "scope": "diagnostic only; stereo side is not source separation; no changed product or audio",
    }
    save(PRIVATE / "echo-alignment/report.json", result)
    return result


if __name__ == "__main__":
    r = run()
    for t in r["tracks"]:
        print(
            t["slot"],
            t["audio"]["name"],
            "primary gate",
            t["previous_primary_gate_pass"],
            "tail gate",
            t["previous_tail_gate_pass"],
            "delta_ms",
            t["duration_delta_ms"],
            "mid",
            t["mid"]["unambiguous"],
            "side",
            t["stereo_side"]["unambiguous"],
            flush=True,
        )

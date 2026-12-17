"""Emit a local audio / jacket / DSC timing inspector. No server or external data."""

import json
import struct

from .common import PRIVATE, ROOT, digest, read, require
from .fixed import BUILD, MOD, ROM
from .songs.catalog import DATABASE, _parse, alternate_files
from .songs.dsc import _ARGC, inspect_dsc

FOLDER = BUILD / "modules/MOD"
SCALE = 100000


def timeline(data):
    # Command timestamps are not hit windows. Preserve all equal-time lyric events.
    chart = inspect_dsc(data, movie_only=True, reviewed_time=True)
    words = struct.unpack(f"<{len(data) // 4}i", data)
    t, i = 0, 1
    lyric = []
    bins = [0] * (chart["end_ticks"] // SCALE + 1)
    first = last = None
    while i < len(words):
        op = words[i]
        if op == 1:
            t = words[i + 1]
        elif op == 6:
            if first is None:
                first = t
            last = t
            bins[t // SCALE] += 1
        elif op == 24:
            lyric.append([t, words[i + 1], words[i + 2] & 0xFFFFFFFF])
        i += 1 + _ARGC[op]
    require(sum(bins) == chart["targets"] and first is not None, "timeline count differs")
    return dict(
        cue=chart["music_ticks"],
        movie=chart["movie_ticks"][0],
        end=chart["end_ticks"],
        counts=bins,
        lyrics=lyric,
        first=first,
        last=last,
        targets=chart["targets"],
    )


def collect(records):
    payload = FOLDER / "romfs"
    measured = read(MOD / "reports/ensemble-audio.json")
    require(
        digest(BUILD / "ensemble/MOD/manifest.json") == measured["manifest"],
        "rerun audio audit after changing ensemble",
    )
    audio_table = {r["slot"]: r for r in measured["measurements"]}
    base = (ROM / DATABASE).read_bytes()
    db = (payload / DATABASE).read_bytes()
    require(db.startswith(base), "timeline base mismatch")
    fields = _parse(db[len(base) :], "timeline")[0]
    rows = {row["slot"]: row for row in records if row["slot"]}
    data = {}
    for item in read(FOLDER / "catalog/songs.json"):
        slot = item["slot"]
        row = rows[slot]
        source = row["pv"]
        audio_info = audio_table[slot]
        require(audio_info["pv"] == source, "audio assignment changed")
        signals = {t["file"]: t for t in audio_info["comparison"].get("tracks", [])}
        song = fields[slot]
        media = PRIVATE / "media" / str(source)
        preview = read(media / "report.json")
        require(
            digest(media / "preview.png") == preview["preview_sha256"]
            and digest(payload / "rom_switch" / song["movie_file_name"]) == preview["movie_sha256"],
            f"stale preview {source}",
        )
        charts = []
        for ref, meta in sorted(
            item["charts"].items(),
            key=lambda el: (
                ("easy", "normal", "hard", "extreme").index(el[1]["difficulty"]),
                el[1]["edition"],
            ),
        ):
            chart = timeline((payload / item["resources"][ref]).read_bytes())
            require(
                chart["targets"] == meta["targets"]
                and chart["cue"] == meta["music_ticks"]
                and chart["end"] == meta["end_ticks"],
                f"timeline mismatch {source}",
            )
            level = meta["difficulty"].title()
            if meta["edition"]:
                level = "Extra Extreme" if level == "Extreme" else f"{level} ({meta['edition']})"
            margins = audio_info["charts"][item["resources"][ref].rsplit("/", 1)[1]]["tracks"]
            charts.append(dict(chart, label=level, sha=meta["revision"], margins=margins))
        audio = []
        for i, ref in enumerate([song["song_file_name"], *alternate_files(song)]):
            require("rom_switch/" + ref in item["resources"].values(), "unbound audio path")
            label = song.get(f"another_song.{i}.name", song["song_name"])
            name = ref.rsplit("/", 1)[1]
            require(not i or name in signals, "missing audio comparison")
            audio.append(
                {
                    "label": ("原唱" if not i else f"另唱 {i}") + " · " + label,
                    "file": "../products/ensemble/MOD/romfs/rom_switch/" + ref,
                    "name": name,
                    "signal": signals.get(name),
                }
            )
        lines = {int(k[6:]): v for k, v in song.items() if k.startswith("lyric.")}
        require(
            all(n in lines for chart in charts for t, n, color in chart["lyrics"] if n > 0),
            "unbound Japanese line",
        )
        data[slot] = dict(
            pv=source,
            title=item["title"],
            pack=row["pack"],
            note=row["note"],
            image=f"../media/{source}/preview.png",
            audio=audio,
            charts=charts,
            lines=lines,
        )
    require(data.keys() == rows.keys(), "timeline missing a song")
    return data


def inline(data):
    return json.dumps(data, ensure_ascii=False, allow_nan=False, separators=(",", ":")).replace(
        "<", r"\u003c"
    )


def render(output, records):
    body = (ROOT / "tools/listen.html").read_text("utf8")
    data = collect(records)
    (output / "listen.html").write_text(
        body.replace("@TRIAL_DATA@", inline(data)), encoding="utf8", newline="\n"
    )
    print(f"Local listening data: {len(data)} songs, {sum(len(d['audio']) for d in data.values())} OGG")

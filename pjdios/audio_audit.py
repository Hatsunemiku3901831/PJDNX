"""Compare final Eden tracks to their DSC cues. No changes to timing, media or game files."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from fractions import Fraction

from .common import PRIVATE, digest, read, require, save
from .fixed import BUILD, MOD, validate_output
from .songs.catalog import DATABASE, _parse, alternate_files
from .timeline import timeline

ROOT = BUILD / "ensemble/MOD"
REPORT = MOD / "reports/ensemble-audio.json"


def measure(item, fields):
    from .voice_probe import analyze

    src = int(item["key"].split("/pv-")[1])
    rom = ROOT / "romfs/rom_switch"

    def audio(name):
        return rom / name

    extras = [(i, audio(n)) for i, n in enumerate(alternate_files(fields), 1)]
    source = audio(fields["song_file_name"])
    metadata = read(PRIVATE / "media" / str(src) / "report.json")
    require(digest(source) == metadata["ogg_sha256"], "wrong delivered main track")
    durations = {source.name: Fraction(metadata["ogg_duration"])}
    for ref, record in item.get("alternates", {}).items():
        target = ROOT / "romfs" / item["resources"][ref]
        require(digest(target) == record["sha256"], "alternate revision changed")
        durations[target.name] = Fraction(record["duration"])
    require(set(durations) == {source.name, *(p.name for i, p in extras)}, "wrong alternate set")
    signals = analyze((src, source, extras)) if extras else {}
    media = Fraction(metadata["duration"])
    charts = {}
    for key, entry in item["charts"].items():
        target = ROOT / "romfs" / item["resources"][key]
        chart = timeline(target.read_bytes())
        require(digest(target) == entry["revision"], "wrong DSC revision")
        end = Fraction(chart["end"], 100000)
        last = Fraction(chart["last"], 100000)
        start = Fraction(chart["cue"], 100000)
        movie_end = Fraction(chart["movie"], 100000) + media
        require(movie_end >= end, "still movie ends before PV_END")
        charts[target.name] = dict(
            last=chart["last"],
            end=chart["end"],
            cue=chart["cue"],
            stillMarginMs=round(float(movie_end - end) * 1000, 3),
            tracks={
                name: dict(
                    afterLastTargetMs=round(float(start + duration - last) * 1000, 3),
                    afterPvEndMs=round(float(start + duration - end) * 1000, 3),
                )
                for name, duration in durations.items()
            },
        )
    return dict(
        pv=src,
        slot=item["slot"],
        main=source.name,
        tracks=list(durations),
        charts=charts,
        comparison=signals,
    )


def audit(workers):
    product = read(MOD / "reports/ensemble-readback.json")
    validate_output(ROOT, product["manifest"])
    items = read(ROOT / "catalog/songs.json")
    merged = (ROOT / "romfs" / DATABASE).read_bytes()
    selected = {f"pv_{c['slot']:03d}.".encode() for c in items}
    rows = _parse(
        b"".join(r for r in merged.splitlines(keepends=True) if r[:7] in selected), "ensemble"
    )[0]
    require(len(rows) == len(items), "missing music table entries")
    with ThreadPoolExecutor(workers) as pool:
        details = list(pool.map(lambda c: measure(c, rows[c["slot"]]), items))
    early = []
    comparisons = []
    for song in details:
        for ref, c in song["charts"].items():
            for key, track in c["tracks"].items():
                if track["afterLastTargetMs"] < 0:
                    early.append([song["pv"], ref, key, track["afterLastTargetMs"]])
        comparisons.extend(song["comparison"].get("tracks", []))
    summary = dict(
        songs=len(details),
        charts=sum(len(d["charts"]) for d in details),
        tracks=sum(len(d["tracks"]) for d in details),
        pairs=sum(len(d["charts"]) * len(d["tracks"]) for d in details),
        alternateComparisons=len(comparisons),
        alignedFive=sum(c.get("aligned") == 5 for c in comparisons),
        correlationScreen=sum(c["candidate"] for c in comparisons),
        earlyPairs=len(early),
        comparisonUnavailable=sum(bool(s["comparison"].get("issue")) for s in details),
    )
    save(
        REPORT,
        dict(
            manifest=product["manifest"], summary=summary, beforeLastTarget=early, measurements=details
        ),
    )
    print("Eden song audio / chart timings:", summary)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--jobs", type=int, default=3, choices=range(1, 7))
    audit(parser.parse_args().jobs)

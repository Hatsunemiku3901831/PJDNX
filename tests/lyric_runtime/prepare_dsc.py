"""Construct private DSC-order Japanese replay; read and hash-check all sources."""

import hashlib
import json
import os
import re
import struct
from pathlib import Path

from pjdios.common import STEAM
from pjdios.lyrics import _events

probe_bytes = Path("private/lyrics/probe.json").read_bytes()
probe = json.loads(probe_bytes)
report_path = Path("private/lyric-hooks/combined/report.json")
report_bytes = report_path.read_bytes()
report = json.loads(report_bytes)
if report["samples"]["source_sha256"] != hashlib.sha256(probe_bytes).hexdigest():
    raise ValueError("lyric probe differs from gate report")
if (
    report.get("title") != "0100F3100DA46000"
    or report.get("version") != "1.0.8"
    or report.get("main_sha256") != probe["main"]["sha256"]
    or len(report["samples"]["jp_candidates"]) != 14
):
    raise ValueError("unexpected JP version or candidate set")
mods = Path(os.environ.get("PJD_LYRIC_MODS", STEAM))
source = {(x["pack"], x["pv"]): x for x in probe["catalogs"]}
out = bytearray(b"LYR1")
charts = 0
count = 0
longs = 0
clears = 0
for candidate in report["samples"]["jp_candidates"]:
    pack, pv = candidate["pack"], candidate["pv"]
    if not re.fullmatch(r"Eden[A-Za-z0-9]+Pack", pack):
        raise ValueError("unsafe package")
    song = source[(pack, pv)]
    root = mods / pack
    db = (root / "rom/mod_pv_db.txt").read_bytes()
    if (
        hashlib.sha256(db).hexdigest() != candidate["db_sha256"]
        or candidate["db_sha256"] != song["source_sha256"]
    ):
        raise ValueError(f"{pack}/{pv}: changed DB")
    table = {}
    prefix = f"pv_{pv:03d}.lyric.".encode()
    for row in db.splitlines():
        if row.startswith(prefix):
            key, sep, value = row[len(prefix) :].partition(b"=")
            if not sep or len(key) != 3 or not key.isdigit():
                raise ValueError(f"{pack}/{pv}: bad lyric field")
            idx = int(key)
            if idx in table:
                raise ValueError(f"{pack}/{pv}: duplicate lyric")
            value.decode("utf-8")
            table[idx] = value
    for item in candidate["jp_lines"]:
        raw = table.get(item["index"])
        if raw is None or len(raw) != item["bytes"] or hashlib.sha256(raw).hexdigest() != item["sha256"]:
            raise ValueError(f"{pack}/{pv}: Japanese lyric evidence differs")
    long_ids = {x["index"] for x in candidate["jp_lines"]}
    for path, expected in candidate["charts"].items():
        if not re.fullmatch(r"rom/script/[A-Za-z0-9_-]+\.dsc", path):
            raise ValueError("unsafe chart")
        blob = (root / path).read_bytes()
        saved = song["charts"][path]
        if (
            hashlib.sha256(blob).hexdigest() != expected["sha256"]
            or saved["sha256"] != expected["sha256"]
            or saved["trace_sha256"] != expected["event_digest"]
        ):
            raise ValueError(f"{pack}/{pv}: changed chart")
        _, events = _events(blob, path)
        if [list(x) for x in events] != saved["events"]:
            raise ValueError(f"{pack}/{pv}: event mismatch")
        long_events = []
        for i, (off, tick, index, color) in enumerate(events):
            if index in long_ids:
                following = events[i + 1] if i + 1 < len(events) else None
                long_events.append(
                    {
                        "operand": off,
                        "ticks": tick,
                        "index": index,
                        "color": color,
                        "next_ticks": following[1] if following else None,
                        "next_index": following[2] if following else None,
                    }
                )
        if long_events != expected["events"]:
            raise ValueError(f"{pack}/{pv}: long event mismatch")
        out.extend(struct.pack("<BqiiH", 0, 0, 0, 0, 0))
        charts += 1
        for offset, tick, index, color in events:
            if index:
                if index not in table:
                    raise ValueError(f"{pack}/{pv}: missing Japanese lyric {index}")
                text = table[index]
                if len(text) > 255 or b"\0" in text:
                    raise ValueError(f"{pack}/{pv}: unsupported lyric length/content")
                longs += len(text) > 75
            else:
                text = b""
                clears += 1
            out.extend(struct.pack("<BqiiH", 1, tick, index, color, len(text)))
            out.extend(text)
            count += 1
path = Path("private/lyric-runtime/dsc-replay.bin")
path.write_bytes(out)
print(
    f"gate_report_sha256={hashlib.sha256(report_bytes).hexdigest()} songs={len(report['samples']['jp_candidates'])} charts={charts} dsc_events={count} long={longs} clears={clears} fixture_sha256={hashlib.sha256(out).hexdigest()}"
)

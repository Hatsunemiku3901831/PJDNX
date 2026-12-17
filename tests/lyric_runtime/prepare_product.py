"""Replay every published chart against the actual combined Japanese lookup table."""

import struct

from pjdios.common import PRIVATE, digest, read, require, save
from pjdios.fixed import BUILD, MOD, ROM
from pjdios.lyrics import _events
from pjdios.songs.catalog import DATABASE, _parse

base = BUILD / "modules/MOD"
integrated = BUILD / "ensemble/MOD"
report = read(MOD / "reports/modules-readback.json")
extra = read(MOD / "reports/ensemble-readback.json")
require(
    report["manifest"] == extra["parent"] == digest(base / "manifest.json")
    and extra["manifest"] == digest(integrated / "manifest.json"),
    "wrong product",
)
manifest = read(integrated / "manifest.json")
rom = integrated / "romfs"
blob = (rom / DATABASE).read_bytes()
require(
    digest(rom / DATABASE) == manifest["files"]["romfs/" + DATABASE]["sha256"], "combined DB changed"
)
source = (ROM / DATABASE).read_bytes()
plain = (base / "romfs" / DATABASE).read_bytes()
require(plain.startswith(source) and blob.endswith(plain[len(source) :]), "new song rows differ")
slots = _parse(plain[len(source) :], "extra rows")[0]
counts = dict(charts=0, events=0, negative=0, zeroWithText=0, clears=0, wide=0, longest=0)
data = bytearray(b"LYR1")
for song in read(integrated / "catalog/songs.json"):
    fields = slots[song["slot"]]
    for ref, expected in song["charts"].items():
        target = rom / song["resources"][ref]
        require(digest(target) == expected["revision"], f"wrong DSC at {ref}")
        _, events = _events(target.read_bytes(), ref, reviewed_time=True)
        data.extend(struct.pack("<BqiiH", 0, 0, 0, 0, 0))
        counts["charts"] += 1
        for _, tick, index, color in events:
            text = fields.get(f"lyric.{index:03d}", "") if index >= 0 else ""
            require(index <= 0 or f"lyric.{index:03d}" in fields, "missing active lyric ID")
            raw = text.encode()
            require(-1 <= index < 150 and len(raw) <= 255 and b"\0" not in raw, "unsupported lyric")
            counts["events"] += 1
            counts["negative"] += int(index < 0)
            counts["zeroWithText"] += int(index == 0 and bool(raw))
            counts["clears"] += int(index <= 0 and not raw)
            counts["wide"] += int(len(raw) > 75)
            counts["longest"] = max(counts["longest"], len(raw))
            data.extend(struct.pack("<BqiiH", 1, tick, index, color, len(raw)))
            data.extend(raw)
require(
    counts["charts"] == report["stats"]["charts"] and len(slots) == report["stats"]["songs"],
    "missing chart or song in lyric replay",
)
out = PRIVATE / "lyric-runtime/product.bin"
out.write_bytes(data)
save(out.with_suffix(".json"), dict(manifest=extra["manifest"], sha256=digest(out), counts=counts))
print("Integrated product JP lyric fixture", counts)

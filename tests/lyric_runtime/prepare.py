"""Build private-only replay from probe line references and SHA-256."""

import hashlib
import json
import os
import re
import struct
from pathlib import Path

from pjdios.common import STEAM

root = Path("private/lyrics/probe.json")
probe_bytes = root.read_bytes()
doc = json.loads(probe_bytes)
mods = Path(os.environ.get("PJD_LYRIC_MODS", STEAM))
cache = {}
out = bytearray()
for row in doc["raw_findings"]:
    pack = row["pack"]
    pv = row["pv"]
    lang = row["language"]
    idx = row["index"]
    if not re.fullmatch(r"Eden[A-Za-z0-9_]+", pack) or lang not in (
        "lyric",
        "lyric_en",
        "lyric_cn",
        "lyric_ro",
    ):
        raise ValueError("unsupported input location")
    if pack not in cache:
        cache[pack] = (mods / pack / "rom/mod_pv_db.txt").read_bytes().splitlines()
    raw = cache[pack][row["line"] - 1]
    prefix = f"pv_{pv:03d}.{lang}.{idx:03d}=".encode("ascii")
    if not raw.startswith(prefix):
        raise ValueError(f"{pack} PV{pv} line {row['line']}: changed key")
    value = raw[len(prefix) :]
    if len(value) != row["bytes"] or hashlib.sha256(value).hexdigest() != row["sha256"]:
        raise ValueError(f"{pack} PV{pv} line {row['line']}: changed content")
    value.decode("utf-8")
    if len(value) > 255:
        raise ValueError(f"{pack} PV{pv} line {row['line']}: exceeds test capacity")
    out += struct.pack("<H", len(value)) + value
path = Path("private/lyric-runtime/replay.bin")
path.write_bytes(out)
print(
    f"probe_sha256={hashlib.sha256(probe_bytes).hexdigest()} rows={len(doc['raw_findings'])} fixture_sha256={hashlib.sha256(out).hexdigest()}"
)

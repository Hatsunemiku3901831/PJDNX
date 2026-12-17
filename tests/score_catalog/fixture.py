"""Turn an existing verified readback into a private C test fixture."""

import argparse
import hashlib
import json
import re
from pathlib import Path

from pjdios.common import INDEX, INDEX_HASH, NS
from pjdios.songs.pvlist import list_ids, unpack_list

parser = argparse.ArgumentParser()
parser.add_argument("variant", choices=("selected", "expanded", "extended", "modules"))
parser.add_argument("output", type=Path)
args = parser.parse_args()
if not args.output.resolve().is_relative_to((Path("private") / "score-catalog").resolve()):
    raise ValueError("fixture output outside private/score-catalog")
report = Path("private/MOD/reports") / f"{args.variant}-readback.json"
report_data = report.read_bytes()
doc = json.loads(report_data)
if doc.get("format") != "a1-windows-readback/1" or doc.get("variant") != args.variant:
    raise ValueError("unexpected readback identity")
root = Path("private/products") / args.variant / "MOD"
manifest_data = (root / "manifest.json").read_bytes()
if hashlib.sha256(manifest_data).hexdigest() != doc["manifest"]:
    raise ValueError("stale readback manifest")
catalog_data = (root / "catalog/songs.json").read_bytes()
if (
    hashlib.sha256(catalog_data).hexdigest()
    != json.loads(manifest_data)["files"]["catalog/songs.json"]["sha256"]
):
    raise ValueError("catalog was modified")
catalog = {item["key"]: item for item in json.loads(catalog_data)}
index = INDEX.read_bytes()
if hashlib.sha256(index).hexdigest() != INDEX_HASH:
    raise ValueError("baseline index mismatch")
idx = json.loads(index)
path = "game/romfs/rom_ps4/rom/gm_pv_list_tbl.farc"
entry = next(x for x in idx["files"] if x["path"] == path)
data = (NS / path).read_bytes()
if hashlib.sha256(data).hexdigest() != entry["sha256"]:
    raise ValueError("JP list hash mismatch")
native = sorted(list_ids(unpack_list(data)))
if len(native) != 221 or doc.get("gmBefore") != len(native):
    raise ValueError("native slot count mismatch")
songs = doc["entries"]
if not songs or doc.get("gmAfter") != len(native) + len(songs):
    raise ValueError("catalog count mismatch")
ids = set(native)
keys = set()
lines = [f"base\t{x}" for x in native]
for item in songs:
    slot = item["slot"]
    key = item["key"]
    rev = item["revision"]
    charts = catalog[key]["charts"].values()
    aggregate = sorted((c["difficulty"], c["edition"], c["revision"]) for c in charts)
    if (
        slot != catalog[key]["slot"]
        or hashlib.sha256(json.dumps(aggregate, separators=(",", ":")).encode()).hexdigest() != rev
    ):
        raise ValueError("slot or chart revision disagrees with the actual catalog")
    if type(slot) != int or slot <= 0 or slot in ids or key in keys:
        raise ValueError("duplicate PV or identity")
    if not re.fullmatch(r"[A-Za-z0-9_./-]{1,200}", key) or not re.fullmatch(r"[0-9a-f]{64}", rev):
        raise ValueError("invalid identity or revision")
    ids.add(slot)
    keys.add(key)
    lines.append(f"song\t{slot}\t{key}\t{rev}")
args.output.write_text("\n".join(lines) + "\n", encoding="ascii")
print(
    f"readback={args.variant} sha256={hashlib.sha256(report_data).hexdigest()} native={len(native)} extras={len(songs)} total={len(native) + len(songs)}"
)

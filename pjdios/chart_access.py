"""Build the two non-persistent ExPatch visibility masks from the pinned inputs."""

import re
from collections import defaultdict

from .features import HOOKS
from .common import DLC, INDEX, INDEX_HASH, source, digest, read, require
from .songs.catalog import DATABASE

RULE = HOOKS["chartAccess"]
FIELD = re.compile(r"pv_(\d+)\.difficulty\.extreme\.(length|\d+\.(?:edition|version|script_file_name))=(.*)")
DLC_DB = re.compile(r"dlc/([^/]+)/romfs/rom_switch_dlc/[^/]+/rom/[^/]+_pv_db\.txt")


def extra_masks(rows):
    """Each catalog key gets EX bit 0 and Extra Extreme bit 1 independently."""
    masks = {}
    for row in rows:
        key = row["key"]
        require(key not in masks and row["charts"], f"duplicate or empty chart entry: {key}")
        mask = 0
        for chart in row["charts"].values():
            if chart["difficulty"] != "extreme":
                continue
            ed = chart["edition"]
            require(ed in (0, 1) and not mask & (1 << ed), f"unknown or duplicate EX edition: {key}/{ed}")
            mask |= 1 << ed
        masks[key] = mask
    return masks


def native_masks():
    """The GM sorting table omits some DLC entries. Bind actual PV editions with DSCs."""
    require(digest(INDEX) == INDEX_HASH, "unexpected JP content index")
    index = {row["path"]: row["sha256"] for row in read(INDEX)["files"]}
    tables = ["game/romfs/" + DATABASE]
    for path in index:
        match = DLC_DB.fullmatch(path)
        if match and match[1] in DLC:
            tables.append(path)
    declarations = {}
    scripts = set()
    for path in tables:
        require(digest(source(path)) == index[path], f"changed JP PV data: {path}")
        for pv, ed, version, script in _editions(path):
            prior = declarations.setdefault((pv, ed), (version, script))
            require(prior == (version, script), f"conflicting JP EX entries: {pv}/{ed}")
            # PV740 is declared twice. A matching physical script in either source suffices.
            roots = (["game/romfs/" + folder for folder in
                      ("", "rom_switch/", "rom_ps4/", "rom_ps4_patch/", "rom_ps4_dlc/")]
                     if path.startswith("game/") else [path.split("/rom/")[0] + "/"])
            for root in roots:
                member = root + script
                if member in index:
                    require(digest(source(member)) == index[member], f"changed JP chart: {member}")
                    scripts.add((pv, ed))
    require(scripts == declarations.keys(), f"JP EX charts missing: {declarations.keys() - scripts}")
    masks = {}
    for pv, ed in scripts:
        masks[pv] = masks.get(pv, 0) | (1 << ed)
    require((len(tables), *coverage(masks)) == (14, 179, 80), "unexpected JP 1.0.8 EX chart set")
    return masks


def _editions(path):
    fields = defaultdict(dict)
    for line in (source(path)).read_text(encoding="utf-8-sig").splitlines():
        if match := FIELD.fullmatch(line):
            fields[int(match[1])][match[2]] = match[3]
    for pv, data in fields.items():
        if pv in (700, 701):  # Tutorial records
            continue
        for slot in range(int(data["length"])):
            ed = int(data[f"{slot}.edition"])
            require(ed in (0, 1), f"unknown JP EX edition: {pv}/{ed}")
            yield pv, ed, int(data[f"{slot}.version"]), data[f"{slot}.script_file_name"]


def coverage(masks):
    return tuple(sum(bool(m & bit) for m in masks.values()) for bit in (1, 2))


def verify_linked(mod, executable):
    """Read both tables back from the release binary before publishing the IPA."""
    require(read(mod / "rules/active.json")["chartAccess"] == RULE, "wrong EX policy")
    native = native_masks()
    extra = extra_masks(read(mod / "catalog/songs.json"))
    require(bytes(native.get(i, 0) for i in range(max(native) + 1)) in executable and
            bytes(extra.values()) in executable, "linked EX tables differ from the official or EDAN charts")
    return dict(rule=RULE, native=coverage(native), extra=coverage(extra))

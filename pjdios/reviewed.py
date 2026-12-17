"""Exact original charts reviewed for Japanese inline lyrics, MODE_SELECT and script declarations."""

import csv

from .common import PROFILE, require

MODE = "retained-mode-select"
HEADER = "retained-header-16030121"
JP = "inline-jp-long-lyrics"
REWIND = "reviewed-empty-time"
TAGS = {"mode": MODE, "header": HEADER, "jp": JP, "rewind": REWIND}
ACCEPTED = {
    "mode": "opcode 26 outside supported movie subset",
    "header": "script_format 0x16030121 differs from header 0x14050921",
}


def groups():
    results = {}
    with (PROFILE / "reviewed.tsv").open(encoding="ascii", newline="") as source:
        for r in csv.DictReader(source, delimiter="\t"):
            key = r["pack"], int(r["pv"]), int(r["slot"])
            group = results.setdefault(key, dict(db=r["db"], policy=r["policy"], charts={}))
            require(
                r["path"] not in group["charts"]
                and r["policy"] == group["policy"]
                and r["db"] == group["db"],
                "duplicate or inconsistent reviewed chart",
            )
            group["charts"][r["path"]] = r["sha256"]
    return results


PASSTHROUGH = groups()
POLICY = {f"{p.lower()}-{pv}": TAGS[g["policy"]] for (p, pv, _), g in PASSTHROUGH.items()}
WIDER = {entry for entry, g in PASSTHROUGH.items() if g["policy"] == "jp" or entry[1] == 1125}
STRETCH = {k for k in WIDER if k[1] in (1125, 1263)}
CONTROLS = {
    sha: ACCEPTED[g["policy"]]
    for g in PASSTHROUGH.values()
    if g["policy"] in ACCEPTED
    for sha in g["charts"].values()
}

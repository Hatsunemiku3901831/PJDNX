"""Reviewed complete JP/Core alternate groups. No audio editing."""

import csv
import re

from .common import PROFILE, require


def read_pins():
    groups = {}
    with (PROFILE / "core-voices.tsv").open(encoding="ascii", newline="") as source:
        for r in csv.DictReader(source, delimiter="\t"):
            pv = int(r["pv"])
            items = groups.setdefault(pv, [])
            require(
                len(items) + 1 == int(r["index"])
                and re.fullmatch(rf"pv_{pv:03d}_[a-z0-9_]+\.ogg", r["file"])
                and re.fullmatch(r"[a-f0-9]{64}", r["sha256"]),
                "bad Core alternate pin",
            )
            items.append((r["file"], r["sha256"]))
    return groups


ALL = read_pins()
STRICT = {n: ALL[n] for n in (219, 268)}


def approved(wide):
    return ALL if wide else STRICT


def files(wide):
    return [(pv, name, sha) for pv, group in approved(wide).items() for name, sha in group]

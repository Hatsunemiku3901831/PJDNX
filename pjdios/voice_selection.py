"""Reviewed complete JP/Core alternate groups. No audio editing."""

import csv

from . import modkit
from .common import PROFILE


def read_pins():
    with (PROFILE / "core-voices.tsv").open(encoding="ascii", newline="") as source:
        rows = list(csv.DictReader(source, delimiter="\t"))
    return _groups(modkit.call("voice-selection-read-pins", dict(rows=rows))["pins"])


def _groups(pins):
    groups = {}
    for pv, name, sha in pins:
        groups.setdefault(pv, []).append((name, sha))
    return groups


ALL = read_pins()
STRICT = {n: ALL[n] for n in (219, 268)}


def approved(wide):
    return _groups(modkit.call("voice-selection-approved", dict(wide=wide))["pins"])

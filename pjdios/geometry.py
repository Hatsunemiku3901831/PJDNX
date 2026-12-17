"""Only the named and individually measured alternate TARGET layouts in PROJECT/charts/history/GEOMETRY.md."""

import csv

from .backdrop import GROUPS, WIDE_TARGETS
from .common import PROFILE, require
from .reviewed import PASSTHROUGH, STRETCH
from .xpack import GEOMETRY_818

GEOMETRY = "original-target-geometry"
NOTICE = "TARGET geometry outside observed range"


def reviewed():
    charts = {}
    with (PROFILE / "geometry.tsv").open(encoding="ascii", newline="") as stream:
        for row in csv.DictReader(stream, delimiter="\t"):
            key = (row["pack"], int(row["pv"]), int(row["slot"]))
            group = charts.setdefault(key, {})
            require(row["path"] not in group, "duplicate reviewed chart")
            group[row["path"]] = row["sha256"]
    return charts


CHARTS = reviewed()
REVISIONS = frozenset(v for group in CHARTS.values() for v in group.values())
REVISIONS |= {row["projected"] for key in WIDE_TARGETS for row in GROUPS[key].values()}
REVISIONS |= {v for key in STRETCH for v in PASSTHROUGH[key]["charts"].values()}
REVISIONS |= GEOMETRY_818

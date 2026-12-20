"""Rebuild the optional Eden 144 preset from locked ready packs and JP inputs."""

import csv
from pathlib import Path

from . import fixed, modkit
from .common import PRIVATE, PROFILE, stage
from .module_ids import TRIO_LOCK

OUTPUT = PRIVATE / "mac/presets/eden144/MOD"
MODULES = TRIO_LOCK
PARENT = "657d2003a0ae9080c5334f5a550a62519f4a1b98c6717ba88ddc066f62253ccc"
VOICES = "b2f735cbc6bf0d84b47040f5793a40974b4574bc959644a772538632035b5608"
MANIFEST = "a5064c0ed0504e514090f70a03c89330d2895b96534e838b9a61bd3e97cad206"


def prepare() -> Path:
    request = dict(inputs=fixed.merge_inputs(), root=str(fixed.MOD))
    if (OUTPUT / "manifest.json").is_file():
        modkit.call("eden-preset-prepare", request)
        return OUTPUT
    with stage(OUTPUT.parent) as work:
        out = work / "MOD"
        report = modkit.call("eden-preset-prepare", dict(request, out=str(out)))
        print(out, report["files"], "payload files", report["manifest"])
    return OUTPUT


def packs():
    with (PROFILE / "eden144.tsv").open(encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle, delimiter="\t"))
    return modkit.call("eden-preset-packs", dict(rows=rows))["packs"]


def song_selection():
    return modkit.call("eden-preset-song-selection", dict(inputs=fixed.merge_inputs(), root=str(fixed.MOD)))

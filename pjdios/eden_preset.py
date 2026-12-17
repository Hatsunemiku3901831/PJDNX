"""Rebuild the optional Eden 144 preset from locked ready packs and JP inputs."""

import csv
from pathlib import Path

from . import core_audio, fixed, module_assets
from .common import PRIVATE, PROFILE, digest, require, stage
from .module_ids import TRIO_LOCK

OUTPUT = PRIVATE / "mac/presets/eden144/MOD"
MODULES = TRIO_LOCK
PARENT = "657d2003a0ae9080c5334f5a550a62519f4a1b98c6717ba88ddc066f62253ccc"
VOICES = "b2f735cbc6bf0d84b47040f5793a40974b4574bc959644a772538632035b5608"
MANIFEST = "a5064c0ed0504e514090f70a03c89330d2895b96534e838b9a61bd3e97cad206"


def prepare() -> Path:
    """The consumer checks all payloads before cloning this pinned manifest."""
    if (OUTPUT / "manifest.json").is_file():
        require(digest(OUTPUT / "manifest.json") == MANIFEST, f"unexpected preset cache: {OUTPUT}")
        return OUTPUT
    selection = song_selection()
    voices = core_audio.voice_selection(PARENT, VOICES)
    with stage(OUTPUT.parent) as work:
        out = work / "MOD"
        fixed.build(selection, out, workers=4)
        parent, db, added = core_audio.source_set(out, voices, "modules", PARENT)
        report = core_audio.apply_voices(out, parent, voices, db, added)
        require(report["manifest"] == MANIFEST, f"Eden 144 manifest mismatch: {report['manifest']}")
    return OUTPUT


def packs():
    with (PROFILE / "eden144.tsv").open(encoding="utf-8", newline="") as handle:
        packs = [dict(row, slot=int(row["slot"])) for row in csv.DictReader(handle, delimiter="\t")]
    require(len(packs) == 144, "eden144.tsv must select exactly 144 packs")
    return packs


def song_selection():
    selected = packs()
    inputs = [fixed.MOD / "ready/songs" / row["id"] / "pack.json" for row in selected]
    inputs.extend([module_assets.READY / "pack.json", core_audio.ready(True) / "voices.json"])
    missing = [path for path in inputs if not path.is_file()]
    require(not missing, f"Eden 144 缺少 {len(missing)} 份本地素材声明，路径为 {missing}")
    return dict(
        format="a1-selection/1", target=fixed.TARGET, purpose=fixed.LAB, packs=selected, assets=MODULES
    )

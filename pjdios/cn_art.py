"""Stage the two shared sprite resources shadowed by the Simplified Chinese locale."""

from pathlib import Path

from . import fixed, modkit

JP = Path("romfs/rom_switch/rom/2d")
CN = Path("romfs/rom_switch_cn/rom/2d")
DB = "spr_db.bin"
TMB = "spr_sel_pvtmb.farc"
CN_FILES = frozenset(str(CN / name) for name in (DB, TMB))
ARCHIVE_SHA = "3015b61b89f68addf4c27e8b96e9a16f651e4db6a87ca58e2de9d369b7b54f57"


def apply(mod: Path, *, wide=False, from_jp=False) -> set[str]:
    return set(modkit.call("cn-art-apply", dict(
        inputs=fixed.merge_inputs(), mod=str(mod), wide=wide, from_jp=from_jp))["files"])

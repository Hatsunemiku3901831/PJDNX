"""Stage the two shared sprite resources shadowed by the Simplified Chinese locale."""

from pathlib import Path

from . import cover
from .common import ROMFS, digest, require

JP = Path("romfs/rom_switch/rom/2d")
CN = Path("romfs/rom_switch_cn/rom/2d")
DB = "spr_db.bin"
TMB = "spr_sel_pvtmb.farc"
CN_FILES = frozenset(str(CN / name) for name in (DB, TMB))
ARCHIVE_SHA = "3015b61b89f68addf4c27e8b96e9a16f651e4db6a87ca58e2de9d369b7b54f57"


def apply(mod: Path, *, wide=False, from_jp=False) -> set[str]:
    """Extend a verified canonical MOD in disposable staging. Return manifest keys."""
    original = ROMFS / CN.relative_to("romfs")
    for name, expected in ((DB, cover.DB_SHA), (TMB, ARCHIVE_SHA)):
        require(digest(original / name) == digest(ROMFS / JP.relative_to("romfs") / name) == expected,
                f"1.0.8 shared sprite base differs: {name}")
        require(not (mod / CN / name).exists(), f"existing CN overlay: {name}")

    source = mod / JP
    old_sets, old_rows = cover._db((original / DB).read_bytes())
    sets, rows = cover._db((source / DB).read_bytes(), wide=wide)
    if wide:
        old_rows = cover._wide_rows(old_rows)
    require(sets[:len(old_sets)] == old_sets and rows[:len(old_rows)] == old_rows,
            "original CN sprite DB changed")
    additions = sets[len(old_sets):]
    for _, _, member, _ in additions:
        archive = Path(member).with_suffix(".farc").name
        require(not (original / archive).exists() and (source / archive).is_file(),
                f"shadowed or missing sprite archive: {archive}")

    labels = _thumbnail_labels(source, from_jp=from_jp)
    require([name for _, name, _, _ in additions if name.startswith("SPR_SEL_PV")]
            == [f"SPR_SEL_PV{x}" for x in labels], "cover and thumbnail order differs")
    references = {name: info for _, name, info in rows[len(old_rows):]}
    for i, label in enumerate(labels, 258):
        require(references.get(f"SPR_SEL_PVTMB_{label}") == (3915 << (15 if wide else 16)) | i,
                f"thumbnail reference differs: {label}")

    destination = mod / CN
    destination.mkdir(parents=True, exist_ok=True)
    for name in (DB, TMB):
        data = (source / name).read_bytes()
        target = destination / name
        target.write_bytes(data)
        require(target.read_bytes() == data, f"CN sprite readback differs: {name}")
    return set(CN_FILES)


def _thumbnail_labels(source, *, from_jp=False):
    # The packed originals match. Use the existing plaintext member pinned by merge_art.
    raw = cover.jp_atlas()
    member, merged = cover._unpack((source / TMB).read_bytes())
    require(member == "spr_sel_pvtmb.bin", "unexpected thumbnail member")
    base, atlas = cover._atlas(raw), cover._atlas(merged)
    pages, count = cover.JP_ATLAS if from_jp else cover.EDAN_ATLAS
    extra = max(0, atlas["ns"] - count)
    added_pages = (extra + cover.TILES_PER_PAGE - 1) // cover.TILES_PER_PAGE
    require(pages + added_pages <= atlas["nt"] <= pages + added_pages + int(extra > 0)
            and (atlas["ns"] > 258 or (from_jp and merged == raw))
            and atlas["blocks"][:4] == base["blocks"]
            and atlas["textures"][:4] == base["textures"]
            and atlas["sprites"][:258] == base["sprites"], "original CN thumbnails changed")
    for key, size in (("mode", 8), ("rect", 40)):
        require(merged[atlas[key]:atlas[key] + 258 * size] == raw[base[key]:base[key] + 258 * size],
                f"original CN thumbnail {key} changed")
    return atlas["sprites"][258:]

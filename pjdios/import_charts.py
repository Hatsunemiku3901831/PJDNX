"""JP 1.0.8 checks and explicitly authorized, hash-bound MODS chart copies."""

from hashlib import sha256
from pathlib import Path

from .common import require
from .geometry import NOTICE
from .songs.dsc import inspect_dsc

_URABOSS = "c524a17834144ef2448c66a99580c1e293b549453ccaa0266f74e613cbb8ea7c"
_REVISED = {
    # PV3358 Hard and Extreme share the same 320-byte tail beyond PV_END.
    "e49f71f342fb68027e46cd6dce382809d1cd994c3415dc0efbee591492b39e6b":
        "163332082710b60d940cf38d4c14591df955147dd2db20b540600552bc93ac9c",
    "7a2edfe1500ebee72a82a87405e6cf9eb19be4b56e087924548824a4399c1c19":
        "6a5a125db4001ab8da5edf52d341bfe98ce492ae582d88e76685a6e81c905ab3",
}

# Doatz Extreme. The JP path uses signed geometry and keeps a zero direction
# at zero distance. PV3322 retains the original off-screen chain endpoint.
_GEOMETRY = frozenset({
    "88ce695769ea05124f98c52ba3f8c7b8760b3222caee077aa764d429a0f98659",  # 3290
    "1d017518db78c4e009c12396a4d67053bdb00d0c74f93c05ffc51a4432a0184f",  # 3320
    _URABOSS,  # User requests the original 3322 chart, including (-208, 120).
    "3b3b14b4e882a3c67c67e893e7c563e01f74573eb1dc303cf0e578d148d39174",  # 3324
    "5c9050f10f6213128ebb6527b3cc49ebaf514db7c642ce2b478066cc4d886d37",  # 3326
    "a6ebf068011425431109a964ea373ad51e744f3a0c6997615262d42b117934a7",  # 3332
    "884bb88ddd7ad59746c499e771a0d2ac27aefd5054e24b22883aeb6efa6990da",  # 3334
    "92a1e356ebb9b1ddf6662f14ba6e158bc214e1cb1e6e2ada12d5584e9cacd503",  # 3344
    "de5b509a4367032c1a0be0b0e3b341a0ce880eedfb3ce7d587a1463100613d7d",  # 3346
    "cc67fc26e7a6a5b3d5ae61f7acb3e9806639e4b133944730911967cc8c1a4cc6",  # 3353
    "17dba985fefb2d1001d4c6a91f2016ad02457f8d6880fb904d37bf16337fb324",  # 3354
    "ef97701f89daa71e52c7a5e1ffa4b62c11b6fdd1895f262ea18e52e9fceae498",  # 3355
    "f8ff01884ae1eb69e15cd423ee90905e57e8961f0940ef6a7bec330707036783",  # 3356
    "c7b910bf41f2a5abacac4f394cb99c1da4fba9c036987b50cf35b6be01faf502",  # 3363
    "d1887397f0db1b0e3bbafc353c3d2b81495d94d07a29c34a60d163d9d2d0fdf9",  # 3369
    "7dc23528c287173c0d7ec6c20ad2a713e380ad9be0698a6a4be079f2d4328cd9",  # 3385
})

# Positive milliseconds are scaled by 0.001 at +0x184450.
_FLIGHT = frozenset({
    "17dba985fefb2d1001d4c6a91f2016ad02457f8d6880fb904d37bf16337fb324",  # 3354
    "988421f115fd43faf6f27befd46f0aa9f681a4406d509c80fa8dee5dfe3e08bc",  # 3378
})

# Exactly one MUSIC_PLAY. After the first PV_END each stream contains only
# [TIME], PV_END, END. The duplicated movie cues all select the same silent
# cover and are kept in the event list, including both timings on 3332 Hard.
_DOUBLE_END = frozenset({
    "dc0933b6484da1c04307e4a1833aef4a0b3c762e6198b36691608e9ae76fec86",  # 3319 H
    "a670c9051f8d6d09b13f747fca34feb3eade58356d6ed3a9b8b132b95ea77843",  # 3328 EX
    "7ae17a6611b0a0417375d17a5ae061c7f8d0149df0bebdae82426de5c245bbae",  # 3332 H
    "af526ebb6656b1a48ec5b3274f3633cf7aaa3e1bda832f40018ac6ccf42b286d",  # 3336 EX
    "d24fc62e9994b5744637debc301a5539b56c3ae9502585959b38782192547fe6",  # 3337 EX
    "e5b5174077c5dc0677c0cdb68f9980944ec7f5ff7a6ae75e6154733efc8e7351",  # 3347 EX
    "d4093525efefd306c7f93146ada7372bf67634259a438625f4a8ae4a24eb2f80",  # 3347 H
})


def revise_charts(files: dict[str, Path], folder: Path) -> list[dict]:
    """Stage only the two reviewed PV3358 copies. Source files are never opened for writing."""
    changes = []
    for ref, path in sorted(files.items()):
        if not ref.endswith(".dsc"):
            continue
        data = path.read_bytes()
        original = sha256(data).hexdigest()
        if original not in _REVISED:
            continue
        # Retain PV_END and the final END, with the entire playable prefix.
        revised = data[:-324] + data[-4:]
        edit = dict(pv=3358, endTicks=15290322, offset=len(data) - 324,
                    removedBytes=320, removedTimes=8, removedTargetsAfterEnd=8)
        revision = sha256(revised).hexdigest()
        require(revision == _REVISED[original], f"{ref}: chart revision differs")
        folder.mkdir(parents=True, exist_ok=True)
        target = folder / f"{revision}.dsc"
        target.write_bytes(revised)
        files[ref] = target
        changes.append(dict(ref=ref, originalSha256=original, revisedSha256=revision, **edit))
    return changes


def inspect_import(data: bytes, declared: int, *, source: str) -> dict:
    """Keep the source DSC and every diagnostic. Only approve exact known cases."""
    revision = sha256(data).hexdigest()
    double_end = revision in _DOUBLE_END
    # The strict single-end parser sees the first PV_END, all TIME commands
    # and END. This in-memory view never replaces the original chart or hash.
    view = data[:-8] + data[-4:] if double_end else data
    info = inspect_dsc(view, declared, source=source, movie_only=True)
    approved = set()
    if double_end:
        info["opcodes"][32] = 2
        approved.add("missing or ambiguous movie playback")
    if revision in _GEOMETRY:
        approved.add(NOTICE)
    if revision in _FLIGHT:
        approved.add("TARGET_FLYING_TIME outside observed range")
    info["approved_reviews"] = tuple(s for s in info["review"] if s.rsplit(": ", 1)[-1] in approved)
    return info

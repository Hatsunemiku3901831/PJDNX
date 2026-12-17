"""Reviewed, source-specific cover-test transformations. All originals remain read-only."""

import hashlib
from pathlib import Path

from . import xpack
from .backdrop import BACKGROUND, GROUPS
from .common import PRIVATE, STEAM, digest, require, save, stage
from .eden import checked_file
from .module_ids import MODULE, PILOT, update_pv
from .songs import extract_song

SCENE = "edit-scene-to-jacket"
REINDEX = "equivalent-lyric-indices"
DEDUP = "conflicting-easy-zero-test"
VARIANTS = {
    ("EdenEditPVPack", 1216, 877): SCENE,
    ("EdenMasochistEditPack", 1201, 878): SCENE,
    ("EdenMasochistPack", 1286, 879): REINDEX,
    ("EdenCatchyPopPack", 1003, 880): DEDUP,
    **dict.fromkeys(GROUPS, BACKGROUND),
    **xpack.ENTRIES,
}
RECIPES = VARIANTS | dict.fromkeys(PILOT, MODULE)
BY_PACK = {f"{name.lower()}-{pv}": method for (name, pv, _), method in RECIPES.items()}
OUT = PRIVATE / "adapted"


def remove_duplicate(blob):
    """Review decision for a specific pack which declares both 1 and 0 for Easy."""
    lines = blob.splitlines(keepends=True)
    keys = [
        (n, row.rstrip(b"\r\n"))
        for n, row in enumerate(lines, 1)
        if row.startswith(b"pv_1003.difficulty.easy.length=")
    ]
    require(
        keys == [(46, b"pv_1003.difficulty.easy.length=1"), (53, b"pv_1003.difficulty.easy.length=0")],
        "PV1003 declaration changed",
    )
    del lines[45]
    return b"".join(lines)


def reindex(blob, root):
    from .lyrics import _metadata, _rewrite, simulate_lyrics

    require(
        hashlib.sha256(blob).hexdigest()
        == "43ac317a4f6dbc5b9e63ff27c79cd83164779fb76a5dfc779df2774cbec4426b",
        "PV1286 changed database",
    )
    table, lines, active = _metadata(blob, 1286)
    require(list(active) == ["rom/script/pv_1286_extreme.dsc"], "PV1286 chart set")
    path = next(iter(active))
    chart = checked_file(root, path)
    require(
        digest(chart) == "22b543e6821184ce4a8360ac4ea8039fd4c16c81204193d6013e6a7443c47c46",
        "PV1286 chart revision changed",
    )
    original = {path: chart.read_bytes()}
    report = simulate_lyrics(blob, 1286, original)
    require(
        report["ids"] == 312
        and report["distinct_tuples"] == 81
        and report["buffer_experiment"]["capacity_including_nul"] == 123
        and report["event_equivalence"],
        "unexpected lyric mapping",
    )
    other = checked_file(root, "rom/lyrics.txt")
    if other.is_file():
        require(
            not any(r.startswith(b"pv_1286.") for r in other.read_bytes().splitlines()),
            "unresolved external lyrics",
        )
    result, charts, proof = _rewrite(blob, 1286, original, report, table, lines)
    return result, charts, proof


def derive(entry):
    package, pv, _ = entry
    method = RECIPES[entry]
    root = STEAM / package
    source = checked_file(root, "rom/mod_pv_db.txt")
    if method == MODULE:
        db, charts, proof = update_pv(source.read_bytes(), entry)
    elif method == SCENE:
        from .scene_export import project_song

        db, charts, proof = project_song(package, pv)
    elif method == BACKGROUND:
        from .backdrop import project

        db, charts, proof = project(entry)
    elif method == xpack.X_COVER:
        db, charts, proof = xpack.project(pv)
    elif method == REINDEX:
        db, charts, proof = reindex(source.read_bytes(), root)
    elif method == DEDUP:
        require(
            digest(source) == "ed2194fc39b119dd1e7c5c53a7943951aea858e4d25a2d0a9046b7ed4c8b9f40",
            "PV1003 source changed",
        )
        require(
            not checked_file(root, "rom/script/pv_1003_easy.dsc").exists(),
            "Easy exists now: review its declaration",
        )
        db = remove_duplicate(source.read_bytes())
        charts = {}
        proof = {
            "removedLine": 46,
            "keptLine": 53,
            "missing": "pv_1003_easy.dsc",
            "decision": "keep explicit zero length with inactive metadata in this test only",
        }
    part, refs = extract_song(db, pv, pv, source=package)
    if charts:
        require(set(charts) == {k for k in refs if k.endswith(".dsc")}, "incomplete derived charts")
    if method == DEDUP:
        require(
            {p for p in refs if p.endswith(".dsc")}
            == {"rom/script/pv_1003_hard.dsc", "rom/script/pv_1003_extreme.dsc"},
            "unexpected active slots",
        )
    dest = OUT / str(pv)
    with stage(dest) as out:
        (out / "song.txt").write_bytes(part)
        for ref, buf in charts.items():
            (out / Path(ref).name).write_bytes(buf)
        summary = dict(
            method=method,
            package=package,
            pv=pv,
            source=digest(source),
            part=digest(out / "song.txt"),
            replacement={k: digest(out / Path(k).name) for k in charts},
        )
        save(out / "proof.json", dict(summary, detail=proof))
    return part, {k: dest / Path(k).name for k in charts}, summary

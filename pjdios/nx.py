"""Offline NXNative stages. No guest execution, network access, signing or keys."""

import os
import sys

from .common import (
    DLC,
    INDEX,
    INDEX_HASH,
    MODULES,
    AOC,
    EXEFS as EXE,
    ROMFS as ROM,
    MOUNTS,
    NX,
    MAC_PIN,
    GAME,
    LOCK,
    PACKAGE,
    WORK,
    ROLES,
    TITLE,
    VERSION,
    digest,
    inventory,
    read,
    require,
    save,
    tool_env,
    validate_nx,
)

OUT = WORK / "nx"
TABLES = ("shader_map.tsv", "shader_facts.tsv", "shader_pairs.tsv", "pso_pairs.tsv")


def setup(*, validator=validate_nx, output=OUT, revision=MAC_PIN):
    validator()
    output.mkdir(parents=True, exist_ok=True)
    for folder in ("dm/tools", "dm/games"):
        sys.path.insert(0, str(NX / folder))
    os.environ.update(tool_env())
    import game
    import npdm

    profile = game.Game(GAME)
    require(
        profile.title_id == int(TITLE, 16) == npdm.program_id((EXE / "main.npdm").read_bytes()),
        "JP NPDM or profile mismatch",
    )
    require(
        profile.words("modules") == list(MODULES) and profile.get("package") == PACKAGE,
        "profile module roles/version changed",
    )
    require(digest(INDEX) == INDEX_HASH, f"unexpected content index, need the frozen JP {VERSION} index")
    doc = read(INDEX)
    require(
        doc["titleId"] == TITLE and doc["gameVersion"] == VERSION and sorted(doc["dlc"]) == list(DLC),
        "title/version/DLC mismatch",
    )
    index = {f["path"]: (f["bytes"], f["sha256"]) for f in doc["files"]}
    require(len(index) == len(doc["files"]), "duplicate content path")
    require(set(inventory(EXE)) == {*ROLES, "main.npdm"}, "unexpected ExeFS files")
    builds = profile.builds()[PACKAGE]
    require(builds["display"] == VERSION, "display version mismatch")
    metadata = {}
    for role in (*ROLES, "main.npdm"):
        path = EXE / role
        size, sha = index["code/updated/exefs/" + role]
        require(path.stat().st_size == size and digest(path) == sha, f"module hash mismatch: {role}")
        with path.open("rb") as f:
            header = f.read(0x100)
        if role == "main.npdm":
            continue
        bid = header[64:80].hex()
        expected = LOCK["rtld"] if role == "rtld" else builds[role]
        require(header[:4] == b"NSO0" and bid == expected, f"build ID: {role}")
        metadata[role] = dict(
            sha256=sha,
            build=bid,
            full=header[64:96].hex(),
            bss=int.from_bytes(header[60:64], "little"),
            handling="host-loader" if role == "rtld" else "rewrite",
        )
    save(
        output / "modules.json",
        dict(nxnative=revision, title=TITLE, modules=metadata, profile=digest(GAME / "game.tsv")),
    )
    return index


def check_paths(index):
    actual = {
        prefix + "/" + path
        for prefix, folder in MOUNTS.items()
        for path in inventory(folder)
    }
    require(set(AOC) == set(DLC), "unexpected DLC set")
    require(actual == set(index), f"content path mismatch: {sorted(actual ^ set(index))[:8]}")

"""A small fixed asset pack for the selected costumes. Only generation consults PC sources."""

import hashlib

from . import modkit
from .common import PRIVATE, digest, read, require, save, stage
from .module_ids import (
    MAPPING,
    MODULE,
    NEW_FILES,
    OBJECT_PATHS,
    PHYSICS_PATHS,
    SPR,
    TABLE_PATHS,
)

READY = PRIVATE / "MOD/ready/assets/module-trio-physics"


def lock(doc):
    return modkit.call("module-assets-lock", dict(doc=doc))["lock"]


def prepare():
    from .garment_physics import prepare as bind_physics
    from .module_objects import merge_objects
    from .module_tables import ROM, merge_tables

    tables, refs = merge_tables((ROM / SPR).read_bytes())
    objects, proof = merge_objects()
    physics, physics_proof = bind_physics((objects, proof))
    require(
        tables.keys() == TABLE_PATHS
        and objects.keys() == OBJECT_PATHS
        and physics.keys() == PHYSICS_PATHS,
        "unexpected Module file set",
    )
    with stage(READY) as out:
        files = {}
        for name, buf in (tables | objects | physics).items():
            target = out / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(buf)
            files[name] = hashlib.sha256(buf).hexdigest()
            require(digest(target) == files[name], f"failed to write {name}")
        manifest = dict(format="a1-asset-pack/1", purpose=MODULE, files=files)
        save(out / "pack.json", manifest)
        verify_tables(tables)
    save(PRIVATE / "garment-physics/report.json", physics_proof)
    save(
        PRIVATE / "module-test/evidence.json",
        dict(lock=lock(manifest), tables=refs, objects=proof, physics=lock(physics_proof)),
    )
    print("Module assets:", len(files), "files", lock(manifest))
    return lock(manifest)


def assets(current, expected):
    with modkit.scratch() as tmp:
        (tmp / "current").write_bytes(current)
        result = modkit.call("module-assets-assets", dict(
            ready=str(READY), currentPath=str(tmp / "current"), expected=expected, out=str(tmp)))
        return {name: (tmp / str(i)).read_bytes() for i, name in enumerate(result["files"])}


def verify_tables(tables):
    with modkit.scratch() as tmp:
        paths = {}
        for i, (name, data) in enumerate(tables.items()):
            path = tmp / str(i)
            path.write_bytes(data)
            paths[name] = str(path)
        modkit.call("module-assets-verify-tables", dict(tablesPath=paths))


def verify_product(romfs, songs, manifest):
    from .module_ids import MOVIE_ACTORS, PILOT

    spec = read(READY / "pack.json")
    require(lock(spec) == manifest["assets"], "stale Module pack")
    for path in NEW_FILES:
        require(
            manifest["files"]["romfs/" + path]["sha256"] == spec["files"][path],
            "unexpected Module file revision",
        )
    verify_tables({path: (romfs / path).read_bytes() for path in TABLE_PATHS})
    for slot, (_, role, actor) in MOVIE_ACTORS.items():
        row = songs[slot]
        prefix = f"performer.{actor}."
        require(
            row[prefix + "chara"] == role
            and row[prefix + "pv_costume"] == str(MAPPING[role][1])
            and prefix + "costume" not in row,
            f"movie-only actor binding {slot}",
        )
    for (_, _, slot), (who, actor, _) in PILOT.items():
        row = songs[slot]
        prefix = f"performer.{actor}."
        require(
            row[prefix + "chara"] == who
            and row[prefix + "costume"] == row[prefix + "pv_costume"] == str(MAPPING[who][1]),
            "invalid performer binding",
        )


if __name__ == "__main__":
    prepare()

"""A small fixed asset pack for the selected costumes. Only generation consults PC sources."""

import hashlib

from .common import PRIVATE, canonical, digest, inventory, read, require, save, stage
from .cover import _db, _serialize, _unpack
from .module_ids import (
    HAIR,
    MAPPING,
    MODULE,
    NEW_FILES,
    OBJECT_PATHS,
    PHYSICS_PATHS,
    PREVIEWS,
    SPR,
    STRINGS,
    SW,
    TABLE_PATHS,
)

READY = PRIVATE / "MOD/ready/assets/module-trio-physics"
EXPECTED = NEW_FILES | {SPR}


def lock(doc):
    return hashlib.sha256(canonical(doc)).hexdigest()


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


def combine_sprites(current, pilot):
    old_sets, old_rows = _db(current)
    chosen, rows = _db(pilot)
    count = len(PREVIEWS)
    require(
        chosen[:-count] == old_sets[: len(chosen) - count]
        and rows[: -2 * count] == old_rows[: len(rows) - 2 * count],
        "different base sprite databases",
    )
    set_id = max(s[0] for s in old_sets) + 1
    row_id = max(r[0] for r in old_rows) + 1
    merged = list(old_sets)
    items = list(old_rows)
    tail = rows[-2 * count :]
    for i, (_, name, member, idx) in enumerate(chosen[-count:]):
        dst = len(merged)
        require(dst < 4096, "out of 12-bit sprite set slots")
        merged.append((set_id + i, name, member, dst))
        for _, symbol, info in tail[2 * i : 2 * i + 2]:
            require((info >> 16) & 4095 == idx, "preview set mismatch")
            items.append((row_id, symbol, (info & 0xF000FFFF) | (dst << 16)))
            row_id += 1
    output = _serialize(merged, items)
    require(_db(output) == (merged, items), "merged sprite records changed")
    return output


def assets(current, expected):
    spec = read(READY / "pack.json")
    require(
        lock(spec) == expected
        and spec["purpose"] == MODULE
        and spec["format"] == "a1-asset-pack/1"
        and spec["files"].keys() == EXPECTED
        and set(inventory(READY)) == EXPECTED | {"pack.json"},
        "wrong Module asset selection",
    )
    out = {}
    for name, sha in spec["files"].items():
        buf = (READY / name).read_bytes()
        require(hashlib.sha256(buf).hexdigest() == sha, f"changed Module asset {name}")
        out[name] = buf
    out[SPR] = combine_sprites(current, out[SPR])
    verify_tables(out)
    return out


def verify_tables(tables):
    import struct

    from .module_probe import CHARACTERS, costume_data, farc, properties
    from .module_tables import find_id

    menus = properties(farc(tables[SW + "gm_module_tbl.farc"])["gm_module_id.bin"])
    parts = farc(tables[SW + "chritm_prop.farc"])
    custom = properties(farc(tables[SW + "gm_customize_item_tbl.farc"])["gm_customize_item_id.bin"])
    labels = {}
    for chara, (_, cos, _, number) in MAPPING.items():
        role, member = CHARACTERS[chara]
        entry = find_id(menus, "module", number)
        require(entry["chara"] == role and entry["cos"] == f"COS_{cos:03d}", "wrong role or COS")
        labels[220 + number] = entry["name"]
        (data,) = costume_data(properties(parts[member]), cos - 1)
        require(len(data["items"]) == {"LUK": 4, "NER": 5, "MIK": 3}[chara], "missing costume items")
    hair = find_id(custom, "cstm_item", HAIR)
    require(
        hair["chara"] == "NERU"
        and hair["obj_id"] == "18500"
        and hair["bind_module"] == str(MAPPING["NER"][3]),
        "orphan customization",
    )
    labels[881 + HAIR] = hair["name"]
    for path in STRINGS:
        blob = tables[path]
        for idx, text in labels.items():
            if idx == 991 and "/jp/" not in path:
                text = "Mikudayo"
            pos = struct.unpack_from("<I", blob, idx * 4)[0]
            require(blob[pos : blob.index(0, pos)].decode() == text, "name binding changed")
    sets, items = _db(tables[SPR])
    indexes = {s[1]: s[3] for s in sets}
    sprites = {s[1]: s[2] for s in items}
    for _, slug, kind in PREVIEWS:
        name = "SPR_" + slug.upper()
        slot = indexes[name]
        member, _ = _unpack(tables[SW + "2d/spr_" + slug + ".farc"])
        require(
            sets[slot][2] == member
            and sprites[name + "_" + kind] == slot << 16
            and sprites["SPRTEX_" + slug.upper() + "_MERGE_BC5COMP_0"] == (slot | 4096) << 16,
            "wrong preview binding",
        )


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

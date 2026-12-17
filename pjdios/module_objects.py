"""Offline, in-memory JP/Module object database experiment; never writes a product."""

import struct
from hashlib import sha256

from .common import NS, STEAM, canonical, require
from .module_probe import costume_data, farc, object_db, properties

_P = "rom_switch/rom/objset/"
_NAMES = (
    "GUMITM001",
    "GUMITM301",
    "GUMITM500",
    "IAVITM001",
    "IAVITM301",
    "IAVITM500",
    "IAVITM750",
    "LUKITM19000",
    "NERITM18801",
    "MIKITM9886",
    "MIKITM13686",
    "MIKITM13952",
)
_HASHES = {
    "mikitm9886.farc": "8c03a41af81f5e533403d187fa0eeb2f25d8b0a3a72448bf47146de94f96ed19",
    "mikitm13686.farc": "e9fa73a96c7eb1687d329b61b5027415238a8edc1a4904739951c1b210c8b003",
    "mikitm13952.farc": "b751c43b5046f3250d39a68b63176f4846b8cd380c5ffaceae2bfc2481231d5b",
    "gumitm000.farc": "5d561133920c05772b95ad94ff3f9ff066fccfb418b9dbc3482ca67517902aab",
    "gumitm001.farc": "01282cd1a08e6a840c5d78343b5f29d31ed05327a031db01fcea73170213192c",
    "gumitm301.farc": "da32aacb18bdf19ce93f6cd71cbd1df00914a67e6a5760b863ed277b3b1de383",
    "gumitm500.farc": "d2047d2b923d65e3d29f643354001d41f9f462b30e5b769a1f87ad4416a8f678",
    "iavitm000.farc": "4eab6bc65f9a5c6b42b74a13e57d23d98e126dc127bf9c912af877ce84068cfe",
    "iavitm001.farc": "5dfd00f91f7d9813c58a81b18413b4f60e7b6c32c4f5c7ea2df629c2c56cce7f",
    "iavitm301.farc": "543b115703de1aaf05fd484b2e5c3550819d406891fdd31d61e3fb3a121000ba",
    "iavitm500.farc": "cd3c2aef46d2e1344ad1f0d47c6daa5e9a53acaaf3cfbebcf9a54307b664947a",
    "iavitm750.farc": "b59116a2ddb929673754abbe17492727148b097a03d1ef75c8aee87572c9d3cd",
}


def _checked(path, expected):
    data = path.read_bytes()
    require(sha256(data).hexdigest() == expected, f"changed input: {path}")
    return data


def _string(b, offset):
    require(0 < offset < len(b), "invalid string offset")
    end = b.find(b"\0", offset)
    require(end >= 0, "unterminated string")
    return b[offset:end].decode("ascii")


def _obj(b):
    require(len(b) >= 20, "short obj db")
    n, maximum, o, m, mo = struct.unpack_from("<5I", b)
    require(o >= 20 and o + 36 * n <= len(b) and mo >= 20 and mo + 8 * m <= len(b), "bad obj table")
    sets = []
    for i in range(n):
        row = struct.unpack_from("<9I", b, o + 36 * i)
        sets.append(
            (row[1], *(_string(b, x) if x else None for x in (row[0], row[2], row[3], row[4])), row[5:])
        )
    meshes = [
        (i, p, _string(b, s))
        for i, p, s in (struct.unpack_from("<HHI", b, mo + 8 * j) for j in range(m))
    ]
    return maximum, sets, meshes


def _tex(b):
    require(len(b) >= 8, "short tex db")
    n, o = struct.unpack_from("<II", b)
    require(o >= 8 and o + n * 8 <= len(b), "bad tex table")
    return [(i, _string(b, s)) for i, s in (struct.unpack_from("<II", b, o + 8 * j) for j in range(n))]


def _append_objects(base, additions):
    maximum, oldsets, oldmesh = _obj(base)
    used_ids = {x[0] for x in oldsets}
    used_names = {x[1].lower() for x in oldsets}
    require(
        len({x[0] for x in additions}) == len(additions)
        and len({x[1].lower() for x in additions}) == len(additions),
        "duplicate new set",
    )
    require(not used_ids.intersection(x[0] for x in additions), "set id collision")
    require(not used_names.intersection(x[1].lower() for x in additions), "set name collision")
    old_mesh_names = {x[2].lower() for x in oldmesh}
    new_mesh_names = [n.lower() for *_, objects in additions for _, n in objects]
    require(
        len(set(new_mesh_names)) == len(new_mesh_names)
        and not old_mesh_names.intersection(new_mesh_names),
        "mesh name collision",
    )
    out = bytearray(base)

    def put(s):
        if s is None:
            return 0
        off = len(out)
        out.extend(s.encode("ascii") + b"\0")
        return off

    rows = []
    meshes = []
    for ident, name, obj, tex, arc, objects in additions:
        rows.append((put(name), ident, put(obj), put(tex), put(arc), 0, 0, 0, 0))
        meshes.extend((i, ident, put(s)) for i, s in objects)
    out.extend(b"\0" * (-len(out) % 16))
    so = len(out)
    oldoff = struct.unpack_from("<I", base, 8)[0]
    out.extend(base[oldoff : oldoff + 36 * len(oldsets)])
    for row in rows:
        out.extend(struct.pack("<9I", *row))
    out.extend(b"\0" * (-len(out) % 16))
    mo = len(out)
    oldoff = struct.unpack_from("<I", base, 16)[0]
    out.extend(base[oldoff : oldoff + 8 * len(oldmesh)])
    for row in meshes:
        out.extend(struct.pack("<HHI", *row))
    struct.pack_into(
        "<5I",
        out,
        0,
        len(oldsets) + len(rows),
        max(maximum, *(x[0] for x in additions)),
        so,
        len(oldmesh) + len(meshes),
        mo,
    )
    result = bytes(out)
    _, ss, mm = _obj(result)
    require(
        ss[: len(oldsets)] == oldsets
        and mm[: len(oldmesh)] == oldmesh
        and result[20 : len(base)] == base[20:],
        "original object records or bytes changed",
    )
    require(
        ss[len(oldsets) :] == [(i, n, o, t, a, (0, 0, 0, 0)) for i, n, o, t, a, _ in additions],
        "new set readback mismatch",
    )
    require(
        mm[len(oldmesh) :]
        == [(i, parent, n) for parent, _, _, _, _, objects in additions for i, n in objects],
        "new mesh readback mismatch",
    )
    return result


def _append_textures(base, additions):
    old = _tex(base)
    ids = {i for i, _ in old}
    names = {n.lower() for _, n in old}
    require(len({i for i, _ in additions}) == len(additions), "duplicate added texture id")
    require(len({n.lower() for _, n in additions}) == len(additions), "duplicate added texture name")
    require(
        not ids.intersection(i for i, _ in additions)
        and not names.intersection(n.lower() for _, n in additions),
        "texture collision",
    )
    out = bytearray(base)
    entries = []
    for i, n in additions:
        s = len(out)
        out.extend(n.encode("ascii") + b"\0")
        entries.append((i, s))
    out.extend(b"\0" * (-len(out) % 16))
    offset = len(out)
    oldoff = struct.unpack_from("<I", base, 4)[0]
    out.extend(base[oldoff : oldoff + 8 * len(old)])
    for row in entries:
        out.extend(struct.pack("<II", *row))
    struct.pack_into("<II", out, 0, len(old) + len(entries), offset)
    result = bytes(out)
    require(
        _tex(result) == old + additions and result[8 : len(base)] == base[8:],
        "texture readback mismatch",
    )
    return result


def _model(b):
    require(len(b) >= 36, "short object set")
    magic, n, _, _, _, names, ids, tex, nt = struct.unpack_from("<9I", b)
    require(
        magic == 0x5062500
        and names + 4 * n <= len(b)
        and ids + 4 * n <= len(b)
        and tex + 4 * nt <= len(b),
        "invalid object set",
    )
    objects = [
        (
            struct.unpack_from("<I", b, ids + 4 * i)[0],
            _string(b, struct.unpack_from("<I", b, names + 4 * i)[0]),
        )
        for i in range(n)
    ]
    textures = [struct.unpack_from("<I", b, tex + 4 * i)[0] for i in range(nt)]
    return objects, textures


def merge_objects():
    """Return (overlay bytes by relative path, JSON-compatible evidence); no writes."""
    root = NS / "game/romfs/rom_switch/rom/objset"
    mod = STEAM / "EdenProject_Module/rom/objset"
    ob = _checked(
        root / "obj_db.bin", "9644eae5ff52f0d57e42a3f52e346c12f7dfae823822ef2f952f74b85e5988f0"
    )
    tb = _checked(
        root / "tex_db.bin", "1c3731680d10531cd9d46dca92c31b88eaccdfb23c843269d79ee84de2c12029"
    )
    mb = _checked(
        mod / "mod_obj_db.bin", "2d4eb8e9cb75e417004cd620f8e012d0ab6e908a401dd9d0b4ccc8b88617aa15"
    )
    mt = _checked(
        mod / "mod_tex_db.bin", "5ef3010d7f64216dacc4ac7a21d8cd80c96d262040254236ab508245064158e0"
    )
    picked = object_db(mb, set(_NAMES))
    require(set(picked) == set(_NAMES), "missing selected sets")
    # Check all known mounted object tables for collisions with the new ids and names.
    for layer, filename, expected in [
        ("rom_switch", "obj_db.bin", "9644eae5ff52f0d57e42a3f52e346c12f7dfae823822ef2f952f74b85e5988f0"),
        (
            "rom_ps4_patch",
            "obj_db.bin",
            "410e387e9aab5b241a6bbb4a4e7ad0735feb99319f5e2646496b47de9e3d8957",
        ),
        (
            "rom_ps4_dlc",
            "mdata_obj_db.bin",
            "56565438f8537e27e6246156a0ee07018ab808102e10e64207bfcf480c3b2536",
        ),
    ]:
        _, ss, _ = _obj(_checked(NS / "game/romfs" / layer / "rom/objset" / filename, expected))
        require(
            not {x[0] for x in ss}.intersection(range(3817, 3817 + len(_NAMES))),
            "mounted set id collision",
        )
        require(
            not {x[1].lower() for x in ss}.intersection(n.lower() for n in _NAMES),
            "mounted set name collision",
        )
    allids = set()
    additions = []
    output = {}
    detail = {}
    for new_id, name in enumerate(_NAMES, 3817):
        s = picked[name]
        arc = s["archive"]
        require(arc in _HASHES and arc not in detail, "unexpected archive")
        raw = _checked(mod / arc, _HASHES[arc])
        members = farc(raw, {s["obj"], s["tex"]})
        require(
            members.get(s["obj"]) is not None and members.get(s["tex"]) is not None,
            "missing archive member",
        )
        actual, tids = _model(members[s["obj"]])
        declared = [(r["id"], r["name"]) for r in s["objects"]]
        require(all((i, n.upper()) in declared for i, n in actual), "model mesh unresolved")
        aliases = set(declared) - {(i, n.upper()) for i, n in actual}
        require(
            (
                name == "LUKITM19000"
                and aliases
                == {
                    (140, "LUKITM19000_ATAM_HEAD_07_SP__DIVSKN"),
                    (161, "LUKITM19000_ATAM_HEAD_08_SP__DIVSKN"),
                }
            )
            or (name != "LUKITM19000" and not aliases),
            "unexpected mesh alias",
        )
        require(len(set(tids)) == len(tids), "duplicate model texture id")
        require(
            len(members[s["tex"]]) >= 8
            and members[s["tex"]][:4] == b"TXP\x03"
            and struct.unpack_from("<I", members[s["tex"]], 4)[0] == len(tids),
            "texture count mismatch",
        )
        allids.update(tids)
        additions.append((new_id, name, s["obj"], s["tex"], arc, declared))
        output[_P + arc] = raw
        detail[arc] = {
            "sha256": _HASHES[arc],
            "set": name,
            "old_id": s["id"],
            "new_id": new_id,
            "actual_meshes": len(actual),
            "declared_meshes": len(declared),
            "texture_ids": tids,
        }
    bt = _tex(tb)
    et = _tex(mt)
    base = {i: n for i, n in bt}
    extra = {i: n for i, n in et}
    require(len(extra) == len(et), "duplicate source texture id")
    shared = allids & base.keys()
    require(
        len(shared) == 23
        and sha256(canonical([(i, base[i]) for i in sorted(shared)])).hexdigest()
        == "4c6a6999a43b8579d8052073473143fd5c308807c32f8726431325fc5551f8d0",
        "shared texture names changed",
    )
    require(allids - base.keys() <= extra.keys(), "unresolved texture ids")
    newtex = sorted((i, extra[i]) for i in allids - base.keys())
    require(len(newtex) == 184, "unexpected texture count")
    raw = _checked(
        STEAM / "EdenProject_Module/rom/mod_chritm_prop.farc",
        "6de8914b51fa66c2da619bc214cd7a67c973ed0b2265759fb081af36bb8d0e33",
    )
    tables = farc(raw, {"lukitm_tbl.txt", "neritm_tbl.txt", "mikitm_tbl.txt"})
    costumes = [
        costume_data(properties(tables["lukitm_tbl.txt"]), 10450),
        costume_data(properties(tables["neritm_tbl.txt"]), 10460),
        costume_data(properties(tables["mikitm_tbl.txt"]), 9885),
    ]
    bn = {n: i for i, n in bt}
    en = {n: i for i, n in newtex}
    pairs = []
    uids = []
    for cos in costumes:
        for c in cos:
            for item in c["items"]:
                f = item["fields"]
                sets = [f[f"objset.{i}"] for i in range(int(f["objset.length"]))]
                for i in range(int(f.get("data.obj.length", "0"))):
                    uid = f[f"data.obj.{i}.uid"]
                    require(
                        any(uid in [v["name"] for v in picked[s]["objects"]] for s in sets),
                        "unresolved item UID",
                    )
                    uids.append(uid)
                for i in range(int(f.get("data.tex.length", "0"))):
                    org = f[f"data.tex.{i}.org"]
                    chg = f[f"data.tex.{i}.chg"]
                    require(org in bn and chg in en, "unresolved face texture")
                    pairs.append({"org": org, "org_id": bn[org], "chg": chg, "chg_id": en[chg]})
    require(len(pairs) == 12, "unexpected face pair count")
    output[_P + "obj_db.bin"] = _append_objects(ob, additions)
    output[_P + "tex_db.bin"] = _append_textures(tb, newtex)
    return output, {
        "archives": detail,
        "texture_count": len(allids),
        "new_texture_count": len(newtex),
        "shared_textures": {str(i): base[i] for i in sorted(shared)},
        "face_pairs": pairs,
        "item_uids": uids,
        "scope": "static Windows experiment; game loading not verified",
    }

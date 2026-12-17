"""Reviewed JP 1.0.8 module, costume, customization and preview bindings."""

import hashlib

from .common import require
from .garment_physics import PATHS as PHYSICS

MODULE = "eden-selected-costumes"
TRIO_LOCK = "805a98506f26a428884937b8709b0c7c6719b0376037d9bf5b851d187e8bbb99"
MOVIE_COSTUME = "eden-movie-costume"
# These movie records have only pv_costume. They do not request a fixed costume.
MOVIE_ACTORS = {
    864: ("edenbeginnerpack-1283/pv-1283", "LUK", 0),
    865: ("edenclubmixpack-1221/pv-1221", "LUK", 1),
    875: ("edenvibespack-1306/pv-1306", "NER", 0),
    924: ("edendarkpack-1274/pv-1274", "LUK", 0),
    942: ("edenrockpack-1290/pv-1290", "NER", 0),
    949: ("edenvibespack-1225/pv-1225", "LUK", 0),
}
PILOT = {
    ("EdenCatchyPopPack", 1027, 837): (
        "MIK",
        0,
        "ed2194fc39b119dd1e7c5c53a7943951aea858e4d25a2d0a9046b7ed4c8b9f40",
    ),
    ("EdenCutePack", 1357, 895): (
        "LUK",
        1,
        "331edcfa484df2dd14119ae8be7981b5226e1a5ce971a9efd3cd12bc03beedbf",
    ),
    ("EdenDarkPack", 1365, 896): (
        "LUK",
        0,
        "f31ca8e63704446c8e62c99ce932b59a8d23bbc9032da9213e14806c10b400d6",
    ),
    ("EdenMasochistPack", 1319, 897): (
        "NER",
        1,
        "43ac317a4f6dbc5b9e63ff27c79cd83164779fb76a5dfc779df2774cbec4426b",
    ),
    ("EdenHeavyMetalPack", 1378, 898): (
        "LUK",
        0,
        "f9b6e9427df72e42a9435c015d1055e30adf7685e458e4e88264b534b19cf574",
    ),
}
MAPPING = {"LUK": (10451, 451, 2149, 769), "NER": (10461, 461, 2004, 770), "MIK": (9886, 471, 342, 771)}
HAIR = 743
SW = "rom_switch/rom/"
SPR = SW + "2d/spr_db.bin"
STRINGS = [f"rom_switch/rom/lang2/{lang}/str_array.bin" for lang in ("cn", "en", "jp", "kr", "tw")] + [
    "rom_ps4/rom/lang2/jp/str_array.bin"
]
PREVIEWS = (
    ("sel_md2149cmn", "sel_md769cmn", "MD_IMG"),
    ("sel_md2004cmn", "sel_md770cmn", "MD_IMG"),
    ("cmnitm_thmb1286", f"cmnitm_thmb{HAIR:03d}", "ITM_IMG"),
    ("sel_md342cmn", "sel_md771cmn", "MD_IMG"),
)
OBJECT_PATHS = {
    SW + "objset/" + name
    for name in (
        "obj_db.bin",
        "tex_db.bin",
        "gumitm000.farc",
        "gumitm001.farc",
        "gumitm301.farc",
        "gumitm500.farc",
        "iavitm000.farc",
        "iavitm001.farc",
        "iavitm301.farc",
        "iavitm500.farc",
        "iavitm750.farc",
        "mikitm9886.farc",
        "mikitm13686.farc",
        "mikitm13952.farc",
    )
}
TABLE_PATHS = {
    SPR,
    *STRINGS,
    SW + "chritm_prop.farc",
    SW + "gm_module_tbl.farc",
    SW + "gm_customize_item_tbl.farc",
    *(SW + "2d/spr_" + new + ".farc" for old, new, kind in PREVIEWS),
}
PHYSICS_PATHS = {path for pair in PHYSICS.values() for path in pair}
NEW_FILES = OBJECT_PATHS | (TABLE_PATHS - {SPR}) | PHYSICS_PATHS
PILOT_KEYS = {(f"{p.lower()}-{n}/pv-{n}", slot) for p, n, slot in PILOT}


def costume_bindings(song, source):
    """Resolve PC IDs and already-translated A1 IDs in the character's own namespace."""
    bindings = {}
    for key, value in song.items():
        if not key.endswith((".costume", ".pv_costume")):
            continue
        actor, field = key.rsplit(".", 1)
        chara = song.get(actor + ".chara")
        where = f"{source} {key} ({chara} COS {value})"
        if field == "costume":
            require(song.get(actor + ".pv_costume") == value, f"{where} 与 pv_costume 不一致")
        if chara in MAPPING:
            original, target, module, menu = MAPPING[chara]
            if value in (str(original), str(target)):
                bindings[key] = dict(character=chara, source=int(value), costume=target,
                                     originalModule=module, module=menu)
                continue
        require(field == "pv_costume" and value.isdecimal() and int(value) <= 499,
                f"{where} 没有可用的衣装映射")
    return bindings


def bind_movie_actor(data, song):
    """Resolve an existing PV reference only in the build containing its matching assets."""
    slot = song["slot"]
    key, role, actor = MOVIE_ACTORS[slot]
    source, low, _, _ = MAPPING[role]
    prefix = f"pv_{slot}.performer.{actor}.".encode()
    old = prefix + f"pv_costume={source}".encode()
    rows = data.splitlines()
    require(
        song["key"] == key
        and prefix + b"chara=" + role.encode() in rows
        and rows.count(old) == 1
        and not any(r.startswith(prefix + b"costume=") for r in rows),
        f"unreviewed movie actor {slot}",
    )
    return data.replace(old, prefix + f"pv_costume={low}".encode(), 1)


def update_pv(data, entry):
    _, pv, _ = entry
    who, actor, sha = PILOT[entry]
    require(hashlib.sha256(data).hexdigest() == sha, f"stale PV{pv} database")
    source, target, modsrc, moddst = MAPPING[who]
    prefix = f"pv_{pv}.performer.{actor}.".encode()
    lines = data.splitlines(keepends=True)
    require(
        sum(line.rstrip(b"\r\n") == prefix + b"chara=" + who.encode() for line in lines) == 1,
        "wrong PV actor for module",
    )
    modified = []
    for name in ("costume", "pv_costume"):
        key = prefix + name.encode() + b"="
        (index,) = [i for i, s in enumerate(lines) if s.startswith(key)]
        require(lines[index].rstrip(b"\r\n") == key + str(source).encode(), "unexpected source costume")
        lines[index] = lines[index].replace(str(source).encode(), str(target).encode())
        modified.append(index + 1)
    return (
        b"".join(lines),
        {},
        dict(
            character=who,
            index=actor,
            old=source,
            new=target,
            originalModule=modsrc,
            newModule=moddst,
            lines=modified,
        ),
    )

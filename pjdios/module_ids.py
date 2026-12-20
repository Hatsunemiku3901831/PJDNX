"""Reviewed JP 1.0.8 module, costume, customization and preview bindings."""

from . import modkit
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
    return modkit.call("module-ids-costume-bindings", dict(song=list(song.items()), source=source))["bindings"]


def bind_movie_actor(data, song):
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        modkit.call("module-ids-bind-movie-actor", dict(dataPath=str(tmp / "data"), song=song, out=str(tmp / "out")))
        return (tmp / "out").read_bytes()


def update_pv(data, entry):
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        proof = modkit.call("module-ids-update-pv", dict(dataPath=str(tmp / "data"), entry=entry, out=str(tmp / "out")))
        return (tmp / "out").read_bytes(), {}, proof

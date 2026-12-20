"""A1 fixed combinations. This module imports no converter or Steam directory scanner."""

import argparse
import hashlib
import re
import shutil
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from . import features, modkit
from .common import (
    DLC,
    INDEX,
    INDEX_HASH,
    ROMFS as ROM, AOC, source,
    PRIVATE,
    PROFILE,
    TITLE,
    VERSION,
    canonical,
    check_plain,
    digest,
    inventory,
    read,
    require,
    save,
    stage,
)
from .module_ids import (
    MODULE,
    MOVIE_ACTORS,
    MOVIE_COSTUME,
    NEW_FILES,
    PILOT_KEYS,
    PREVIEWS,
    SPR,
    TRIO_LOCK,
    bind_movie_actor,
)
from .songs import merge_catalog, reserved_ids

MOD = PRIVATE / "MOD"
BUILD = PRIVATE / "products"
TARGET = {"title": TITLE, "version": VERSION}
ID = re.compile(r"[a-z][a-z0-9_-]{0,62}")
SHA = re.compile("[0-9a-f]{64}")
ALLOWED = {
    "charts": (".dsc", 2**21),
    "audio": (".ogg", 2**26),
    "movie": (".mp4", 2**28),
    "art": (".farc", 2**24),
    "database": (".txt", 2**21),
}
CAPABILITIES = ["normal-dsc", "single-vorbis", "h264-cover-test"]
LONG_LYRIC = features.HOOKS["lyricHook"]
LAB = "static-cover-extended-test"
RULES = {
    **features.PLAY,
    "testBackground": "static-cover",
    "scoreHook": False,
}
MISMATCH = "script_format 0x15122517 differs from header 0x14050921"


def fingerprint(data):
    return hashlib.sha256(canonical(data)).hexdigest()


def record(file):
    return {"bytes": file.stat().st_size, "sha256": digest(file)}


def payload_files(folder):
    return {name: record(folder / name) for name in sorted(inventory(folder)) if name != "manifest.json"}


def validate_output(root, expected=None):
    """Check the entire staged set. Only a previously pinned manifest may authorize signing."""
    check_plain(root / "manifest.json")
    if expected:
        require(digest(root / "manifest.json") == expected, "manifest changed since build")
    doc = read(root / "manifest.json")
    require(
        doc["format"] == "a1-fixed/1"
        and doc["target"] == TARGET
        and doc["dlc"] == list(DLC)
        and doc["base"] == INDEX_HASH,
        "target mismatch",
    )
    require(doc["profile"] == digest(PROFILE / "game.tsv"), "stale game profile")
    require(doc["files"] == payload_files(root), "payload changed, missing or extra file")
    require(doc["rules"] == fingerprint(read(root / "rules/active.json")), "rules changed")
    catalog = read(root / "catalog/songs.json")
    require(
        len(catalog) == len(doc["packs"]) and len({c["slot"] for c in catalog}) == len(catalog),
        "catalog size or slot conflict",
    )
    accepted = {"rules/active.json", "catalog/songs.json"}
    jp_overlay = doc.get("extension", {}).get("base") == "jp"
    if catalog or jp_overlay:
        accepted.update(
            {
                "romfs/rom_switch/rom/pv_db.txt",
                "romfs/rom_ps4/rom/gm_pv_list_tbl.farc",
                "romfs/rom_switch/rom/2d/spr_db.bin",
                "romfs/rom_switch/rom/2d/spr_sel_pvtmb.farc",
            }
        )
    for pack, c in zip(doc["packs"], catalog, strict=True):
        slot = c["slot"]
        require(
            pack["slot"] == slot and c["key"].startswith(pack["id"] + "/pv-") and 0 < slot < 1000,
            "pack identity mismatch",
        )
        accepted.add(f"romfs/rom_switch/rom/2d/spr_sel_pv{slot:03d}.farc")
        for path in c["resources"].values():
            require(
                re.fullmatch(
                    r"rom_switch/rom/(?:sound/song|movie|script)/pv_"
                    + f"{slot:03d}"
                    + r"(?:_[a-z0-9_]+)?\.(?:ogg|mp4|dsc)",
                    path,
                ),
                f"invalid resource path: {path}",
            )
            accepted.add(f"romfs/{path}")
    if doc["purpose"] == "static-cover-core-audio-test":
        require(doc["coreAudio"]["target"] == TARGET, "alternate track target mismatch")
        from .voice_selection import files

        accepted.update("romfs/rom_switch/rom/sound/song/" + n for _, n, _ in files("assets" in doc))
    if "moduleAssets" in doc:
        require(doc["moduleAssets"] == TRIO_LOCK and doc["extension"]["base"] == "jp"
                and doc["extension"]["modulePreviews"] == len(PREVIEWS)
                and any(c.get("moduleBindings") for c in catalog),
                "unbound JP module assets")
        accepted.update("romfs/" + path for path in NEW_FILES)
    if "assets" in doc:
        pairs = {(c["key"], c["slot"]) for c in catalog if MODULE in c.get("requires", [])}
        require(pairs == PILOT_KEYS and SHA.fullmatch(doc["assets"]), "unbound module assets")
        movies = {c["slot"]: c["key"] for c in catalog if MOVIE_COSTUME in c.get("requires", [])}
        require(
            movies == {slot: actor[0] for slot, actor in MOVIE_ACTORS.items()}, "unbound movie costume"
        )
        accepted.update("romfs/" + path for path in NEW_FILES)
    if "apple" in doc:
        from .cn_art import CN_FILES
        from .cn_font import FONTMAP
        from .common import LANGUAGE

        require((catalog or jp_overlay) and doc["apple"]["language"] == LANGUAGE and SHA.fullmatch(doc["apple"]["parent"]),
                "unrecognized localized overlay")
        if doc.get("extension", {}).get("base") != "jp" or str(FONTMAP) in doc["files"]:
            accepted.add(str(FONTMAP))
        accepted.update(CN_FILES)
        for name in CN_FILES:
            require(doc["files"][name] == doc["files"][name.replace("/rom_switch_cn/", "/rom_switch/")],
                    f"localized sprite differs: {name}")
    require(accepted == doc["files"].keys(), "unbound, executable or unlisted resource")
    return doc


def analyze_charts(song, blobs, name, *, long_lyrics=False, geometry=False, controls=False):
    with modkit.scratch() as tmp:
        paths = {}
        for i, (key, file) in enumerate(blobs.items()):
            if not isinstance(file, Path):
                data = file.read_bytes()
                file = tmp / str(i)
                file.write_bytes(data)
            paths[key] = str(file)
        result = modkit.call("fixed-analyze-charts", dict(
            song=list(song.items()), blobs=paths, name=name, long_lyrics=long_lyrics, geometry=geometry, controls=controls))
        return dict(result["charts"])


def audio_info(song, files):
    paths = {key: str(path) for key, path in files.items()}
    return dict(modkit.call("fixed-audio-info", dict(song=song, files=paths))["alternates"])


def safe_file(path):
    return modkit.call("fixed-safe-file", dict(path=path))["role"]


def load_pack(root, choice, *, bindings=None):
    with modkit.scratch() as tmp:
        result = modkit.call("fixed-load-pack", dict(
            root=str(root), choice=choice, bindings=bindings or {}, partPath=str(tmp / "part"),
            coverPath=str(tmp / "cover"), thumbsPath=str(tmp / "thumbs")))
        paths = {key: (Path(file), sha) for key, (file, sha) in result["resources"].items()}
        art = result["pv"], result["slot"], (tmp / "cover").read_bytes(), (tmp / "thumbs").read_bytes()
        return (tmp / "part").read_bytes(), result["catalog"], paths, art


def validate_base():
    require(digest(INDEX) == INDEX_HASH, "unrecognized baseline")
    expected = read(INDEX)
    require(set(expected["dlc"]) == set(AOC) == set(DLC), "DLC identity")
    from .module_probe import farc
    motion = farc((ROM / "rom_switch/rom/rob/mot_db.farc").read_bytes(), {"mot_db.bin"})["mot_db.bin"]
    require(
        hashlib.sha256(motion).hexdigest() == "ae7aa7bef0d544334d5b0fc8b6f6afda8c302db7018253d9331997f55cd39c06"
        and b"CMN_MRA00_13_01\0" in motion,
        "unverified JP motion",
    )
    require(
        {f"{k}/romfs/{name}" for k, folder in AOC.items() for name in inventory(folder)}
        == {r["path"][4:] for r in expected["files"] if r["path"].startswith("dlc/")},
        "DLC content mismatch",
    )
    require(
        set(inventory(ROM))
        == {r["path"][11:] for r in expected["files"] if r["path"].startswith("game/romfs/")},
        "RomFS path mismatch",
    )
    # All inputs to reserved_ids and merge_catalog, including the static list, must still be pinned.
    for row in expected["files"]:
        name = row["path"]
        if name.endswith(
            (
                "pv_db.txt",
                "pv_field.txt",
                "pv_db_switch.txt",
                "/spr_db.bin",
                "/mot_db.farc",
                "chritm_prop.farc",
                "/gm_pv_list_tbl.farc",
            )
        ):
            require(digest(source(name)) == row["sha256"], f"changed baseline table {name}")


def build(selection, output, *, root=MOD, workers=1, before_publish=None):
    asset_lock = selection.get("assets")
    require(
        selection["format"] == "a1-selection/1"
        and selection["target"] == TARGET
        and set(selection)
        == ({"format", "target", "purpose", "packs"} | ({"assets"} if asset_lock else set())),
        "invalid selection",
    )
    choices = selection["packs"]
    count = len(choices)
    require(
        (
            selection["purpose"] in ("static-cover-test", LAB)
            if count
            else selection["purpose"] == "baseline"
        ),
        "refuse empty, downgraded or unverified combination",
    )
    require(
        len({c["id"] for c in choices}) == count == len({c["slot"] for c in choices}),
        "duplicate package or slot",
    )
    parts, catalog, media, art = [], [], {}, []
    if choices:
        validate_base()
        reserved = reserved_ids(ROM, AOC)

        def validate(choice):
            pid = choice["id"]
            require(choice["slot"] not in reserved, f"{pid}: occupied JP slot {choice['slot']}")
            print("checking", pid, flush=True)
            return load_pack(root, choice)

        with ThreadPoolExecutor(max_workers=workers) as pool:
            for part, song, paths, sprites in pool.map(
                validate, sorted(choices, key=lambda c: c["slot"])
            ):
                require(
                    not media.keys() & paths.keys() and not any((ROM / r).exists() for r in paths),
                    f"{song['key']}: resource conflict",
                )
                if asset_lock and song["slot"] in MOVIE_ACTORS:
                    part = bind_movie_actor(part, song)
                    song.setdefault("requires", []).append(MOVIE_COSTUME)
                parts.append(part)
                catalog.append(song)
                media.update(paths)
                art.append(sprites)
    capabilities = sorted({cap for song in catalog for cap in song.get("requires", [])})
    require(bool(capabilities) == (selection["purpose"] == LAB), "wrong experimental capabilities")
    require(bool(asset_lock) == (MODULE in capabilities), "Module must have one fixed asset pack")
    diff = merge_catalog(ROM, AOC, parts, include_list=True)
    if art:
        from .cover import merge_art

        graphics = merge_art(ROM, art)
        require(
            graphics
            and all(
                p.startswith("rom_switch/rom/2d/")
                and re.fullmatch(r"spr_(?:db\.bin|sel_pv(?:[0-9]+(?:tmb)?|tmb)\.farc)", p.split("/")[-1])
                and p.count("/") == 3
                for p in graphics
            ),
            "invalid art output",
        )
        diff.update(graphics)
    if asset_lock:
        from .module_assets import assets

        paired = assets(diff[SPR], asset_lock)
        require(diff.keys() & paired.keys() == {SPR}, "unplanned Module override")
        diff.update(paired)
    rules = dict(RULES, testBackground="static-cover" if count else "none")
    if capabilities:
        rules.update(requires=capabilities, offlineTestOnly=True)
    with stage(output) as out:
        for rel, data in diff.items():
            dest = out / "romfs" / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(data)
        for rel, (src, expected) in media.items():
            dest = out / "romfs" / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, dest)
            require(digest(dest) == expected, f"copy mismatch {rel}")
        save(out / "catalog/songs.json", catalog)
        save(out / "rules/active.json", rules)
        save(
            out / "manifest.json",
            {
                "format": "a1-fixed/1",
                "target": TARGET,
                "dlc": DLC,
                "profile": digest(PROFILE / "game.tsv"),
                "base": INDEX_HASH,
                "purpose": selection["purpose"],
                **({"assets": asset_lock} if asset_lock else {}),
                "packs": sorted(choices, key=lambda c: c["slot"]),
                "rules": fingerprint(rules),
                "files": payload_files(out),
            },
        )
        doc = validate_output(out)
        if before_publish is not None:
            before_publish(out)
    print(output, len(doc["files"]), "payload files", digest(output / "manifest.json"))
    return doc


def baseline():
    return dict(format="a1-selection/1", target=TARGET, purpose="baseline", packs=[])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("baseline", "single", "selected", "verify"))
    opt = parser.parse_args()
    if opt.action == "verify":
        for variant in ("baseline", "single", "selected"):
            print(variant, validate_output(BUILD / variant / "MOD")["purpose"])
        return
    selection = baseline() if opt.action == "baseline" else read(MOD / "selection.json")
    if opt.action == "single":
        selection = dict(selection, packs=selection["packs"][:1])
    build(selection, BUILD / opt.action / "MOD")


if __name__ == "__main__":
    main()

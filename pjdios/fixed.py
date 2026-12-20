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
    ROMFS as ROM, AOC,
    PRIVATE,
    PROFILE,
    TITLE,
    VERSION,
    canonical,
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
    SPR,
    bind_movie_actor,
)
from .songs import merge_catalog, reserved_ids

MOD = PRIVATE / "MOD"
BUILD = PRIVATE / "products"
TARGET = {"title": TITLE, "version": VERSION}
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
    request = dict(root=str(root), inputs=merge_inputs())
    if expected is not None:
        request["expected"] = expected
    return modkit.call("fixed-validate-output", request)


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


def merge_inputs():
    from . import eden_preset, module_assets
    from .common import JP

    return dict(rom=str(ROM), dlc={k: str(path) for k, path in AOC.items()}, jp=str(JP),
                index=str(INDEX), profile=str(PROFILE / "game.tsv"),
                modules=str(module_assets.READY), preset=str(eden_preset.OUTPUT))


def validate_base():
    modkit.call("fixed-validate-base", dict(inputs=merge_inputs()))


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

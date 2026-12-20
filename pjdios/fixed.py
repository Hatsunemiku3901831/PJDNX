"""A1 fixed combinations. This module imports no converter or Steam directory scanner."""

import argparse
import hashlib
from pathlib import Path

from . import features, modkit
from .common import (
    INDEX,
    ROMFS as ROM, AOC,
    PRIVATE,
    PROFILE,
    TITLE,
    VERSION,
    canonical,
    digest,
    inventory,
    read,
    stage,
)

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
    with stage(output) as out:
        doc = modkit.call("fixed-build", dict(inputs=merge_inputs(), selection=selection, root=str(root), out=str(out)))
        if before_publish is not None:
            before_publish(out)
    print(output, len(doc["files"]), "payload files", digest(output / "manifest.json"))
    return doc


def baseline():
    return modkit.call("fixed-baseline")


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

"""Shared JP 1.0.8 inputs for NXNative on Apple Silicon and iOS."""

import shutil
import subprocess

from . import apple
from .common import DLC, INDEX, INDEX_HASH, NX, PRIVATE, TITLE, digest, read, require, stage

IMAGE_ROOT = PRIVATE / "nx/images"
IMAGE_INDEX = "a6b12b4bb8aa7560a7c1c758a33d414280e9a2fbad4acf3608b900466308764d"
ROM = "extract/v524288/RomFS.img"
AOC = tuple(f"{int(k, 16) - int(TITLE, 16) - 0x1000}.img" for k in DLC)


def images():
    index = IMAGE_ROOT / "readback.json"
    require(digest(index) == IMAGE_INDEX and digest(INDEX) == INDEX_HASH, "unexpected JP image index")
    rows = read(index)
    require(set(rows) == {ROM, *(f"aoc/{name}" for name in AOC)}, "unexpected image set")
    return rows


def clone(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["/bin/cp", "-cpR", source, target], check=True)


def export_nx(src):
    """Keep generated headers, build objects and local game data out of the runtime."""
    shutil.copytree(NX, src, dirs_exist_ok=True, ignore=shutil.ignore_patterns("__pycache__", ".DS_Store"))
    (src / "dm/games" / TITLE).mkdir()


def prepare_images(destination):
    """Publish only the 21 verified images and JP metadata. Omit *.inputs.json."""
    rows = images()
    with stage(destination) as data:
        for rel, row in rows.items():
            source = IMAGE_ROOT / rel
            target = data / rel
            clone(source, target)
            require(target.stat().st_size == row["bytes"] and digest(target) == row["sha256"],
                    f"image differs from JP readback: {rel}")
        for name, expected in apple.CONTROLS.values():
            source = PRIVATE / "jp108" / name
            require(digest(source) == expected, f"unexpected JP control file: {name}")
            clone(source, data / "extract/v524288" / name)

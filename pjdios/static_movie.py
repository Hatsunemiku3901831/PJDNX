"""Render a song's own static cover for offline test builds."""

from pathlib import Path
import shutil

from PIL import Image

from . import modkit
from .common import PRIVATE, stage
from .media import _frames, verify


def _cover(path):
    with modkit.scratch() as tmp:
        out = tmp / "pixels"
        jacket = modkit.call("static-movie-cover", dict(path=str(path), out=str(out)))
        return Image.frombytes("RGBA", (jacket["width"], jacket["height"]), out.read_bytes()), jacket["name"]


def prepare(cover: Path, ogg: Path, end_ticks: int, dest: Path, *, repeat_still=False) -> dict:
    with modkit.scratch() as tmp:
        report = modkit.call("static-movie-prepare", dict(
            cover=str(cover), ogg=str(ogg), end_ticks=end_ticks, dest=str(dest), media=str(PRIVATE / "media"),
            repeat_still=repeat_still, out=str(tmp)))
        with stage(dest) as out:
            for file in tmp.iterdir():
                shutil.copyfile(file, out / file.name)
        return report

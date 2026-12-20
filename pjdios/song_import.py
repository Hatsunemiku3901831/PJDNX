"""Import ordinary DML song folders into the fixed song-pack format."""

from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory

from . import modkit
from .common import PRIVATE, stage

MEDIA = PRIVATE / "media/mods"


@contextmanager
def movie_stage(root):
    with TemporaryDirectory(dir=root) as folder:
        yield folder
        for result in Path(folder).iterdir():
            with stage(MEDIA / result.name) as out:
                for file in result.iterdir():
                    file.rename(out / file.name)


def _sources(folder):
    result = modkit.call("song-import-sources", dict(folder=str(folder)))
    return result["config"], [Path(p) for p in result["roots"]]


@dataclass(frozen=True)
class DmlSong:
    pid: str
    pv: int
    folder: Path
    song: dict

    def convert(self, slot: int, root: Path, bindings) -> dict:
        return _convert(self, slot, root, bindings)


def discover(folder: Path) -> list[DmlSong]:
    result = modkit.call("song-import-discover", dict(folder=str(folder)))
    return [DmlSong(row["pid"], row["pv"], Path(folder), row["song"]) for row in result["songs"]]


def _convert(item: DmlSong, slot: int, root: Path, bindings) -> dict:
    with stage(root / "ready/songs" / item.pid) as out, movie_stage(root) as movies:
        return modkit.call("song-import-convert", dict(
            folder=str(item.folder), pv=item.pv, slot=slot, root=str(root), bindings=bindings or {},
            out=str(out), media=str(MEDIA), movies=movies))

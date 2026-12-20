"""Import ordinary DML song folders into the fixed song-pack format."""

from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from tempfile import TemporaryDirectory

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


@dataclass(frozen=True)
class DmlSong:
    pid: str
    pv: int
    folder: Path
    song: dict

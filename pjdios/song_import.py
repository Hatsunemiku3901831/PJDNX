"""Import ordinary DML song folders into the fixed song-pack format."""

from dataclasses import dataclass
from pathlib import Path

from . import modkit
from .common import PRIVATE, digest, read, stage
from .static_movie import prepare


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
    pid, root = item.pid, Path(root)
    request = dict(folder=str(item.folder), pv=item.pv, slot=slot, root=str(root), bindings=bindings or {})
    inputs = modkit.call("song-import-inputs", request)
    cover_path, audio, end = Path(inputs["cover"]), Path(inputs["audio"]), inputs["end_ticks"]
    media = PRIVATE / "media/mods" / pid
    movie = media / "movie.mp4"
    # Reuse only the exact same still, audio and chart duration. load_pack
    # independently decodes and checks the staged file before accepting it.
    cached = media / "report.json"
    report = read(cached) if cached.is_file() else {}
    if not (report.get("end_ticks") == end and report.get("cover_sha256") == digest(cover_path)
            and report.get("ogg_sha256") == digest(audio) and movie.is_file()
            and report.get("movie_sha256") == digest(movie)):
        report = prepare(cover_path, audio, end, media, repeat_still=True)
    with stage(root / "ready/songs" / pid) as out:
        return modkit.call("song-import-convert", dict(request, movie=str(movie), report=report, out=str(out)))

"""Build a fixed MOD from JP and an explicit inbox, with an optional Eden preset."""

from dataclasses import dataclass
from pathlib import Path

from . import cover, eden_preset, fixed, modkit, song_import
from .common import INDEX_HASH
from .mac_product import EdanExpansion
from .songs import reserved_ids

PRESETS = {"jp": INDEX_HASH, "eden144": eden_preset.MANIFEST}


@dataclass(frozen=True)
class ReadySong:
    pid: str
    pv: int
    folder: Path
    lock: str
    song: dict

    def convert(self, slot, root, bindings):
        return modkit.call("edan-mods-ready-song", dict(
            folder=str(self.folder), pid=self.pid, root=str(root), slot=slot, lock=self.lock))


def discover(mods, scratch):
    """Only top-level items in the designated inbox are candidates."""
    pending = {}
    for row in modkit.call("edan-mods-discover", dict(mods=str(mods), scratch=str(scratch)))["pending"]:
        item = dict(pid=row["pid"], pv=row["pv"], folder=Path(row["folder"]), song=row["song"])
        song = ReadySong(**item, lock=row["lock"]) if "lock" in row else song_import.DmlSong(**item)
        pending[song.pid] = (row["label"], song)
    return pending


def plan(pending, previous, *, preset="jp"):
    fixed.validate_base()
    occupied, art_space = cover.art_limits(fixed.ROM, from_jp=True)
    reserved = reserved_ids(fixed.ROM, fixed.AOC)
    items = [(pid, item and dict(label=item[0], pv=item[1].pv, song=item[1].song)) for pid, item in pending.items()]
    result = modkit.call("edan-mods-plan", dict(
        pending=items, previous=previous, preset=preset, occupied=sorted(occupied),
        reserved=sorted(reserved), art_space=art_space))
    for line in result["notices"]:
        print(line)
    return result["plan"]


def prepare(pending, selection, scratch):
    inputs = fixed.merge_inputs()
    if selection["songs"] and selection["preset"] == "eden144":
        inputs["preset"] = str(eden_preset.prepare())
    packages = {pid: dict(folder=str(item.folder), **({"lock": item.lock} if isinstance(item, ReadySong) else {}))
                for pid, (_, item) in pending.items()}
    for row in selection["songs"]:
        print(f"转制 {row['source']}  PV{row['original']} → PV{row['slot']}", flush=True)
    if selection["songs"] or selection["preset"] == "jp":
        print("校验谱面、视频时间戳和音轨。", flush=True)
    with song_import.movie_stage(scratch) as movies:
        result = modkit.call("edan-mods-prepare", dict(
            inputs=inputs, pending=packages, selection=selection, scratch=str(scratch),
            media=str(song_import.MEDIA), movies=movies))
    if not result:
        return None
    return EdanExpansion(scratch / "MOD", result["manifest"], tuple(map(tuple, result["additions"])),
                         result["from_jp"], result["previews"])

"""Build a fixed MOD from JP and an explicit inbox, with an optional Eden preset."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
import shutil
from zipfile import ZipFile

from . import cover, eden_preset, features, fixed, modkit, song_import
from .common import INDEX_HASH, check_plain, require
from .eden import safe_relative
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


def _unzip(archive, target):
    with ZipFile(archive) as z:
        for member in z.infolist():
            if member.is_dir() or member.filename.startswith("__MACOSX/"):
                continue
            rel = safe_relative(member.filename)
            if rel.lower().endswith(".usm"):
                # The fixed edition uses a silent MP4 of the jacket; never stage a PC movie.
                continue
            path = target / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            with z.open(member) as src, path.open("xb") as dst:
                shutil.copyfileobj(src, dst)


def discover(mods, scratch):
    """Only top-level items in the designated inbox are candidates."""
    check_plain(mods)
    require(mods.is_dir(), f"歌曲输入目录无效：{mods}")
    entries = []
    for entry in sorted(mods.iterdir()):
        if entry.name in (".DS_Store", ".gitkeep", "__MACOSX") or entry.name.startswith("._"):
            continue
        check_plain(entry)
        folder = entry
        if entry.suffix.lower() == ".dll":
            raise ValueError(features.dll_message([entry.name], entry.name))
        if entry.is_file():
            require(entry.suffix.lower() == ".zip", f"{entry.name} 需要先解压成完整歌曲包目录")
            folder = scratch / "archives" / entry.stem
            folder.mkdir(parents=True)
            _unzip(entry, folder)
        entries.append((entry.name, str(folder)))
    pending = {}
    for row in modkit.call("edan-mods-discover", dict(entries=entries))["pending"]:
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
    """Materialize the selected records before the fixed merge reads a single pack."""
    def convert(row):
        pid, pv, slot = row["id"], row["original"], row["slot"]
        print(f"转制 {row['source']}  PV{pv} → PV{slot}", flush=True)
        try:
            return pending[pid][1].convert(slot, scratch, selection["moduleBindings"].get(pid))
        except (OSError, KeyError, ValueError, TypeError) as exc:
            raise ValueError(f"{row['source']} / PV{pv} 转制失败，{exc}") from exc
    with ThreadPoolExecutor(max_workers=3) as pool:
        choices = list(pool.map(convert, selection["songs"]))
    inputs = fixed.merge_inputs()
    if choices and selection["preset"] == "eden144":
        inputs["preset"] = str(eden_preset.prepare())
    labels = {pid: f"{label} PV{item.pv}" for pid, (label, item) in pending.items()}
    if choices or selection["preset"] == "jp":
        print("校验谱面、视频时间戳和音轨。", flush=True)
    result = modkit.call("edan-mods-prepare", dict(
        inputs=inputs, selection=selection, choices=choices, scratch=str(scratch), labels=labels))
    if not result:
        return None
    return EdanExpansion(scratch / "MOD", result["manifest"], tuple(map(tuple, result["additions"])),
                         result["from_jp"], result["previews"])

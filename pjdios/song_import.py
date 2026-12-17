"""Import ordinary DML song folders into the fixed song-pack format."""

import hashlib
import re
import tomllib
from dataclasses import dataclass
from pathlib import Path

from .common import PRIVATE, check_plain, digest, read, require, save, stage
from .eden import checked_file
from .fixed import (CAPABILITIES, LONG_LYRIC, TARGET, analyze_charts, audio_info,
                    fingerprint, record, safe_file)
from .mac_inputs import clone
from .import_fields import DOATZ, import_song
from . import import_charts, cover, features
import struct
from .songs.catalog import _parse
from .static_movie import prepare


def _sources(folder):
    folder = Path(folder)
    check_plain(folder)
    config = tomllib.loads(checked_file(folder, "config.toml").read_text("utf-8-sig"))
    require(config.get("enabled", True) is True, f"{folder.name} 在 config.toml 中已停用，请移出 MODS 或启用")
    dlls = config.get("dll", [])
    names = [dlls] if isinstance(dlls, str) else list(dlls)
    names.extend(path.name for path in folder.rglob("*.dll", case_sensitive=False))
    if names:
        raise ValueError(features.dll_message(names, config.get("name", folder.name)))
    for key in ("dependencies", "depends", "dependency"):
        dependencies = config.get(key, [])
        require(isinstance(dependencies, list), f"{folder}: invalid {key}={dependencies}")
        for name in dependencies:
            features.dependency(name)
    includes = config.get("include", ["."])
    require(isinstance(includes, list) and includes, f"{folder}: invalid include")
    roots = []
    for item in includes:
        require(isinstance(item, str), f"{folder}: invalid include")
        base = folder if item == "." else checked_file(folder, item)
        check_plain(base)
        require(base.is_dir() and base not in roots, f"{folder}: invalid or duplicate include {item}")
        roots.append(base)
    return config, roots


def _resolve(roots, name):
    found = [p for root in roots if (p := checked_file(root, name)).is_file()]
    require(found, f"missing dependency: {name}")
    for path in found:
        check_plain(path)
    if len(found) > 1:
        require(len({digest(p) for p in found}) == 1, f"conflicting include resource: {name}")
    return found[0]


def _databases(roots):
    dbs = []
    for base in roots:
        path = checked_file(base, "rom/mod_pv_db.txt")
        if path.is_file():
            check_plain(path)
            data = path.read_bytes()
            songs, rows = _parse(data, str(path))
            dbs.append((path, data, songs, rows))
    require(dbs, "missing rom/mod_pv_db.txt")
    seen = set()
    for path, _, songs, _ in dbs:
        require(not seen.intersection(songs), f"{path}: overlapping PV records in include paths")
        seen.update(songs)
    return dbs


@dataclass(frozen=True)
class DmlSong:
    pid: str
    pv: int
    config: dict
    roots: tuple[Path, ...]
    source_hash: str
    fragment: bytes
    song: dict

    def convert(self, slot: int, root: Path, bindings) -> dict:
        return _convert(self, slot, root, bindings)


def discover(folder: Path) -> list[DmlSong]:
    folder = Path(folder)
    config, roots = _sources(folder)
    identity = str(config.get("id") or "\0".join((str(config.get("name") or folder.name),
                                               str(config.get("author") or ""))))
    stem = re.sub(r"[^a-z0-9]+", "-", identity.lower()).strip("-")[:32] or "pack"
    tag = hashlib.sha256(identity.encode()).hexdigest()[:8]
    result = []
    for path, data, songs, rows in _databases(roots):
        source_hash = hashlib.sha256(data).hexdigest()
        fragments = {pv: bytearray() for pv in songs}
        for pv, key, value, eol, _ in rows:
            fragments[pv].extend(f"pv_{pv:03d}.{key}={value}".encode() + eol)
        for pv, song in sorted(songs.items()):
            result.append(DmlSong(f"mods-{stem}-{tag}-{pv}", pv, config, tuple(roots),
                                  source_hash, bytes(fragments[pv]), song))
    return result


def _convert(item: DmlSong, slot: int, root: Path, bindings) -> dict:
    pid, pv, config, roots, song = item.pid, item.pv, item.config, item.roots, item.song
    root = Path(root)
    require(type(slot) is int and 1 <= slot <= 999, f"invalid slot {slot}")
    part, song, files, changes = import_song(item, _resolve, bindings)
    require("pre_play_script" not in song, f"{pid}: unreviewed pre-play dependency")
    audio, movie = song["song_file_name"], song["movie_file_name"]
    derived = root / "converted" / pid
    derived.mkdir(parents=True, exist_ok=True)
    revisions = import_charts.revise_charts(files, derived)
    if item.source_hash == DOATZ:
        files["cover"] = _doatz_rectangles(files["cover"], derived)
    wide = any(k.startswith("lyric.") and len(v.encode()) > 75 for k, v in song.items())
    charts = analyze_charts(song, files, pid, long_lyrics=wide)
    alternates = audio_info(song, files)
    end = max(c["end_ticks"] for c in charts.values())
    media = PRIVATE / "media/mods" / pid
    files[movie] = media / "movie.mp4"
    # Reuse only the exact same still, audio and chart duration. load_pack
    # independently decodes and checks the staged file before accepting it.
    cached = media / "report.json"
    report = read(cached) if cached.is_file() else {}
    if not (report.get("end_ticks") == end and report.get("cover_sha256") == digest(files["cover"])
            and report.get("ogg_sha256") == digest(files[audio]) and files[movie].is_file()
            and report.get("movie_sha256") == digest(files[movie])):
        report = prepare(files["cover"], files[audio], end, media, repeat_still=True)
    actual = {k: v for k, v in report.items()
              if k not in {"cover_sha256", "sprite", "preview_sha256", "purpose"}}
    resources = {"db": "database/song.txt", "cover": "art/cover.farc",
                 "thumbs": "art/thumbs.farc", movie: "movie/cover.mp4", audio: "audio/song.ogg"}
    for index, script in enumerate(charts, 1):
        resources[script] = f"charts/chart_{index}.dsc"
    for index, ref in enumerate(alternates, 1):
        resources[ref] = f"audio/alternate_{index}.ogg"
    pack = dict(format="a1-song-pack/1", id=pid, version=config.get("version") or "1",
                target=TARGET, purpose="static-cover-test",
                requires=CAPABILITIES + (["another-song"] if alternates else []) + ([LONG_LYRIC] if wide else []),
                dependencies=[], maker="pjdios.song_import/1", sourceSha256=item.source_hash)
    if changes:
        pack["fieldChanges"] = changes
    if revisions:
        pack["chartChanges"] = revisions
    item = dict(title=song["song_name"], original=pv, charts=charts, media=actual, resources=resources)
    if alternates:
        item["alternates"] = alternates
    with stage(root / "ready/songs" / pid) as out:
        declarations = {}
        for key, rel in resources.items():
            role = safe_file(rel)
            dest = out / rel
            dest.parent.mkdir(exist_ok=True)
            if key == "db":
                dest.write_bytes(part)
            else:
                clone(files[key], dest)
            declarations[rel] = {"role": role, **record(dest)}
        docs = {"files.json": declarations, "pack.json": pack, "songs.json": [item]}
        for name, obj in docs.items():
            save(out / name, obj)
    return {"id": pid, "slot": slot, "lock": fingerprint(docs)}


def _doatz_rectangles(path: Path, folder: Path) -> Path:
    """Align stale normalized coordinates to the actual pixel extents. Keep all TXP bytes."""
    raw = path.read_bytes()
    member, data = cover._unpack(raw)
    payload = bytearray(data)
    _, txp, nt, ns, rect, _, sn, _ = struct.unpack_from("<8I", data)
    require((nt, ns) == (2, 3), f"{member} 封面布局不符")
    pv = member.removeprefix("spr_sel_pv").removesuffix(".bin")
    for i, kind in enumerate(("BG", "JK", "LOGO")):
        offset = struct.unpack_from("<I", data, sn + 4*i)[0]
        old = cover._str(data, offset)
        canonical = f"SONG_{kind}{pv}"
        require(re.fullmatch(rf"SONG_{kind}[0-9]{{4}}", old) and len(old) == len(canonical),
                f"{member} 未知精灵 {old}")
        payload[offset:offset + len(old)] = canonical.encode()
        pos = rect + 40*i
        tex, _, _, _, _, _, x, y, w, h = struct.unpack_from("<II8f", data, pos)
        require(tex < nt, f"{member} 无效纹理索引")
        base = txp + struct.unpack_from("<I", data, txp + 12 + 4*tex)[0]
        level = base + struct.unpack_from("<I", data, base + 12)[0]
        tw, th = struct.unpack_from("<II", data, level + 4)
        if i == 2 and (x, y, w, h, tw, th) == (2, 2, 800, 360, 800, 360):
            require(cover._hash(raw) == "ab017bf0c41e5a27327821486159528e59a452db86c9050fa2c323bc9a4f3397",
                    "未核准的整幅 Logo")
            x = y = 0
        require(0 < w <= tw - x and 0 < h <= th - y, f"{member} 选图矩形越界")
        struct.pack_into("<8f", payload, pos+8, x/tw, y/th, (x+w)/tw, (y+h)/th, x, y, w, h)
    if payload == data:
        return path
    output = folder / path.name
    output.write_bytes(cover._pack(member, payload))
    return output

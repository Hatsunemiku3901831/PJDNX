"""Build a fixed MOD from JP and an explicit inbox, with an optional Eden preset."""

from bisect import bisect_left
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
import shutil
from zipfile import ZipFile

from . import binding, check_catalog, cover, eden_preset, features, fixed, module_assets, song_import
from .common import DLC, INDEX_HASH, PROFILE, check_plain, digest, inventory, read, require, save
from .eden import safe_relative
from .mac_inputs import clone
from .mac_product import EdanExpansion, localized
from .module_ids import PREVIEWS, SPR, TRIO_LOCK
from .module_probe import farc, properties, rows
from .songs import reserved_ids
from .songs.catalog import DATABASE, LIST, _extend, _parse
from .songs.pvlist import append_list

PRESETS = {"jp": INDEX_HASH, "eden144": eden_preset.MANIFEST}
METADATA = ("pack.json", "songs.json", "files.json")


@dataclass(frozen=True)
class ReadySong:
    pid: str
    pv: int
    folder: Path
    lock: str
    song: dict

    def convert(self, slot, root, bindings):
        target = root / "ready/songs" / self.pid
        shutil.copytree(self.folder, target, ignore=shutil.ignore_patterns(".DS_Store", "._*"))
        return dict(id=self.pid, slot=slot, lock=self.lock)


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


def _folders(root):
    """Allow a wrapper directory but never treat a nested package as an overlay."""
    check_plain(root)
    if (root / "config.toml").is_file() or (root / "pack.json").is_file():
        yield root
        return
    children = sorted(root.iterdir())
    for sub in children:
        if sub.is_dir() and sub.name != "__MACOSX" and not sub.name.startswith("."):
            yield from _folders(sub)


def _inspect(folder):
    # Check every member before using metadata or copying prepared content.
    members = set(inventory(folder))
    if "pack.json" not in members:
        return song_import.discover(folder)
    require("config.toml" not in members, "同一目录混放了 DML 和 A1 包")
    docs = {key: read(folder / key) for key in METADATA}
    pack, rows = docs["pack.json"], docs["songs.json"]
    require(pack["format"] == "a1-song-pack/1" and len(rows) == 1 and fixed.ID.fullmatch(pack["id"]),
            "需要单曲 a1-song-pack/1 格式和有效包名")
    pv, db = rows[0]["original"], rows[0]["resources"]["db"]
    require(fixed.safe_file(db) == "database", f"{pack['id']}: invalid database")
    song = _parse((folder / db).read_bytes(), pack["id"])[0][pv]
    return [ReadySong(pack["id"], pv, folder, fixed.fingerprint(docs), song)]


def discover(mods, scratch):
    """Only top-level items in the designated inbox are candidates."""
    check_plain(mods)
    require(mods.is_dir(), f"歌曲输入目录无效：{mods}")
    pending = {}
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
        packages = list(_folders(folder))
        if not packages:
            dlls = [p.name for p in folder.rglob("*.dll", case_sensitive=False)]
            if dlls:
                raise ValueError(features.dll_message(dlls, entry.name))
        require(packages, f"{entry.name} 中找不到 config.toml 或 pack.json")
        for package in packages:
            label = entry.name
            if package != folder:
                label += "/" + package.relative_to(folder).as_posix()
            try:
                songs = _inspect(package)
                require(songs, "歌曲包没有可导入的歌曲")
            except (KeyError, ValueError, OSError, TypeError) as exc:
                raise ValueError(f"{label} 无法读取歌曲包，{exc}") from exc
            for song in songs:
                require(type(song.pv) is int and 0 < song.pv <= features.MODS["SongIDPatch"]["maxSourcePV"],
                        f"{label} 封面编号无效 PV{song.pv}")
                if song.pid in pending:
                    raise ValueError(f"同一歌曲重复放入 {pending[song.pid][0]} 与 {label}，PV{song.pv}")
                pending[song.pid] = (label, song)
    return pending


def plan(pending, previous, *, preset="jp"):
    from_jp = preset == "jp"
    fixed.validate_base()
    occupied, art_space = cover.art_limits(fixed.ROM, from_jp=True)
    occupied |= reserved_ids(fixed.ROM, fixed.AOC)
    if not from_jp:
        packs = eden_preset.packs()
        conflicts = {c["id"] for c in packs} & pending.keys()
        require(not conflicts, f"与 Eden 预设曲包身份冲突：{sorted(conflicts)}")
        occupied.update(c["slot"] for c in packs)
        art_space = cover.WIDE_CAPACITY - cover.EDAN_SETS
    bindings = features.DEFAULT.content(None, "plan", pending=pending, bindings={})["bindings"]
    previews = len(PREVIEWS) if from_jp and bindings else 0
    bits = 13 if cover.wide_sprites(len(pending) + previews, from_jp=from_jp) else 12
    allocation = features.REGISTRIES[bits].content(None, "allocate", pending=pending, previous=previous,
                                                  occupied=occupied, art_space=art_space - previews)
    rows, capacity = allocation["rows"], allocation["capacity"]
    return dict(format="pjdios-mods-plan/3", preset=preset, parent=PRESETS[preset], capacity=capacity,
                spriteSetBits=bits,
                songs=rows, moduleBindings=bindings, functionMods=features.MODS,
                **({"customSongs": 0, "previousSongs": previous} if not pending and from_jp else {}))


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
    preset = selection["preset"]
    lock = dict(format="pjdios-mods-selection/3", preset=preset, parent=PRESETS[preset],
                features=fixed.fingerprint(features.CONFIG), packs=choices, moduleBindings=selection["moduleBindings"])
    if lock["moduleBindings"]:
        lock["moduleAssets"] = TRIO_LOCK
    ledger = {}
    for choice in choices:
        pack = read(scratch / "ready/songs" / choice["id"] / "pack.json")
        notes = {k: pack[k] for k in ("fieldChanges", "chartChanges") if pack.get(k)}
        if notes:
            ledger[choice["id"]] = notes
    lock["changes"] = ledger
    frozen = scratch / "selection.json"
    save(frozen, lock)
    if not choices and preset == "eden144":
        return None
    labels = {pid: f"{label} PV{item.pv}" for pid, (label, item) in pending.items()}
    return _merge(scratch, read(frozen), labels)


def _verified_packs(root, choices, bindings):
    def load(choice):
        try:
            return fixed.load_pack(root, choice, bindings=bindings.get(choice["id"]))
        except (KeyError, ValueError, TypeError, OSError) as exc:
            raise ValueError(f"歌曲 {choice['id']} 校验失败，{exc}") from exc

    print("校验谱面、视频时间戳和音轨。", flush=True)
    with ThreadPoolExecutor(max_workers=3) as pool:
        yield from zip(choices, pool.map(load, choices), strict=True)


def _merge(root, selection, labels):
    choices, preset, bindings = selection["packs"], selection["preset"], selection["moduleBindings"]
    from_jp = preset == "jp"
    assets = {}
    if from_jp:
        parent = None
        rom = fixed.ROM
        records = []
        rules = dict(fixed.RULES, offlineTestOnly=True)
        doc = dict(format="a1-fixed/1", target=fixed.TARGET, dlc=DLC,
                   profile=digest(PROFILE / "game.tsv"), base=INDEX_HASH,
                   purpose="jp-custom-songs", packs=[], files={})
        if bindings:
            if not (module_assets.READY / "pack.json").is_file():
                pid = next(iter(bindings))
                key, ref = next(iter(bindings[pid].items()))
                raise ValueError(f"{labels[pid]} {key} {ref['character']} COS {ref['source']} 缺少 {module_assets.READY}/pack.json")
            doc["moduleAssets"] = selection["moduleAssets"]
            assets = module_assets.assets((rom / SPR).read_bytes(), doc["moduleAssets"])
    else:
        parent = eden_preset.prepare()
        doc = fixed.validate_output(parent, eden_preset.MANIFEST)
        rom = parent / "romfs"
        records = read(parent / "catalog/songs.json")
        rules = read(parent / "rules/active.json")
    inherited = doc["files"]
    # A new package name must not duplicate an existing chart set.
    known = {binding.song_identity(row)[2]: row["key"] for row in records}
    additions, art, parts, media = [], [], [], {}
    fields, shared_thumbs = {}, {}
    costumes = _costumes(rom, assets)
    for choice, result in _verified_packs(root, choices, bindings):
        pid, slot = choice["id"], choice["slot"]
        part, row, paths, images = result
        if fixed.MODULE in row.get("requires", []):
            require(pid in bindings, f"{pid} 缺少绑定的衣装")
        identity = binding.song_identity(row)
        revision = identity[2]
        require(revision not in known, f"{pid} 与 {known.get(revision)} 的谱面完全重复")
        known[revision] = row["key"]
        require(not media.keys() & paths.keys(), f"{pid} 资源重名")
        song = fields[slot] = _parse(part, pid)[0][slot]
        if pid in bindings:
            row["moduleBindings"] = bindings[pid]
            for key, ref in bindings[pid].items():
                require(song[key] == str(ref["costume"]) and
                        song[key.rsplit(".", 1)[0] + ".chara"] == ref["character"],
                        f"{pid} 衣装回读不符 {key}")
        for key, value in song.items():
            if key.endswith(".pv_costume"):
                chara = song.get(key.removesuffix("pv_costume") + "chara")
                require(value.isdecimal() and (chara, int(value)) in costumes,
                        f"{labels[pid]} 缺少角色衣装 {chara} COS {value}，请核对 {key}")
        records.append(row)
        additions.append(identity)
        parts.append(part)
        src, dst, large, thumb = images
        art.append((src, dst, large, shared_thumbs.setdefault(thumb, thumb)))
        media.update(paths)

    current = (rom / DATABASE).read_bytes()
    gm = (rom / LIST).read_bytes()
    previews = len(PREVIEWS) if assets else 0
    wide = cover.wide_sprites(len(choices) + previews, from_jp=from_jp)
    if not choices:
        patch = {SPR: (rom / SPR).read_bytes(), check_catalog.ALBUM: cover._pack("spr_sel_pvtmb.bin", cover.jp_atlas())}
    elif from_jp:
        patch = assets | cover.merge_art(rom, art, wide=wide, sprite_db=assets.get(SPR))
    else:
        patch = cover.extend_art(rom, art)
    patch[DATABASE] = _extend(current, parts) if parts else current
    patch[LIST] = append_list(gm, fields) if fields else gm
    matched, _ = check_catalog.check_menu(gm, patch[LIST], set(fields))
    if fields:
        _verify_pv(current, patch[DATABASE], fields)
    for song in records[-len(choices):]:
        slot = song["slot"]
        check_catalog.check_chart_rows(fields[slot], matched[slot], song)

    mod = root / "MOD"
    if parent:
        clone(parent, mod)
    for rel, data in patch.items():
        dst = mod / "romfs" / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(data)
    for rel, (source, expected) in media.items():
        dst = mod / "romfs" / rel
        require(not dst.exists() and not (fixed.ROM / rel).exists(), f"文件冲突 {rel}")
        dst.parent.mkdir(parents=True, exist_ok=True)
        clone(source, dst)
        require(digest(dst) == expected, f"文件回读不符 {rel}")
    doc["packs"].extend(choices)
    doc["extension"] = dict(base=preset, parent=PRESETS[preset], selection=fixed.fingerprint(choices),
                            spriteSetBits=13 if wide else 12, modulePreviews=previews)
    if from_jp:
        rules["requires"] = sorted({cap for row in records for cap in row.get("requires", [])})
    doc["rules"] = fixed.fingerprint(rules)
    save(mod / "rules/active.json", rules)
    save(mod / "catalog/songs.json", records)
    doc["files"] = fixed.payload_files(mod)
    mutable = {"catalog/songs.json", *("romfs/" + rel for rel in patch)}
    for name, original in inherited.items():
        if name not in mutable:
            require(doc["files"][name] == original, f"母版文件被意外修改 {name}")
    save(mod / "manifest.json", doc)
    # Generate font and localized sprites from the expanded JP product.
    active, localized_doc = localized("ensemble", doc, rules, expanded=mod)
    features.REGISTRIES[13 if wide else 12].content(mod, "overlay", from_jp=from_jp)
    save(mod / "rules/active.json", active)
    save(mod / "manifest.json", localized_doc)
    manifest = digest(mod / "manifest.json")
    fixed.validate_output(mod, manifest)
    cover.check_extension(mod / "romfs", list(fields), wide=wide, from_jp=from_jp, previews=previews)
    return EdanExpansion(mod, manifest, tuple(additions), from_jp, previews)


def _verify_pv(parent, result, fields):
    # JP contains a bare "reading=" line. Preserve every original byte and
    # parse only the new records with the strict song-pack grammar.
    prefixes = {f"pv_{pv:03d}".encode() for pv in fields}
    added, retained, keys = bytearray(), bytearray(), []
    for line in result.splitlines(keepends=True):
        if line.startswith(b"pv_"):
            keys.append(line.partition(b"=")[0])
        target = added if line.partition(b".")[0] in prefixes else retained
        target.extend(line)
    require(retained == parent and _parse(bytes(added), DATABASE)[0] == fields,
            "PV 数据库回读不符，原始记录或新增曲目有变化")
    for pv, song in fields.items():
        for field in song:
            key = f"pv_{pv:03d}.{field}".encode()
            index = bisect_left(keys, key)
            require(index < len(keys) and keys[index] == key, f"PV 数据库索引无法定位 {key!r}")


def _costumes(rom, assets):
    path = "rom_switch/rom/chritm_prop.farc"
    sources = (assets[path] if assets else (rom / path).read_bytes(),
               (fixed.ROM / "rom_ps4_patch/rom/chritm_prop.farc").read_bytes(),
               (fixed.ROM / "rom_ps4_dlc/rom/mdata_chritm_prop.farc").read_bytes())
    known = set()
    for source in sources:
        for name, blob in farc(source).items():
            if name.endswith("itm_tbl.txt"):
                for value in rows(properties(blob), "cos", "id").values():
                    known.add((name[:3].upper(), int(value) + 1))
    return known

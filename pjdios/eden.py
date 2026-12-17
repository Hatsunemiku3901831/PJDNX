"""Read-only Eden Project inventory for the JP 1.0.8 integration."""

from __future__ import annotations

import argparse
import json
import os
import re
import tempfile
import tomllib
import unicodedata
from collections import Counter, defaultdict
from hashlib import file_digest, sha256
from pathlib import Path, PurePosixPath

from .common import INDEX, NS, ROOT, STEAM

REPORT_ROOT = ROOT / "private/eden"
PV_DB = "rom/mod_pv_db.txt"
TITLE_KEYS = frozenset({"song_name", "song_name_en", "song_name_en2", "song_name_ro"})
PV_LINE = re.compile(r"\s*pv_(\d+)\.([^=]+?)\s*=\s*(.*?)\s*$")
DIFFICULTY_LENGTH = re.compile(r"difficulty\.([^.]+)\.length$")
DECLARED_ROM_PATH = re.compile(r"rom[/\\]", re.IGNORECASE)
SYMBOLIC_PREFIXES = ("auth_3d", "motion", "stage", "field", "performer", "hand_item", "chara", "effect")
EDEN_PACKS = (
    "EdenBeginnerPack",
    "EdenCatchyPopPack",
    "EdenClubMixPack",
    "EdenCutePack",
    "EdenDarkPack",
    "EdenEditPVPack",
    "EdenF2ndPack",
    "EdenHeavyMetalPack",
    "EdenHighOctanePack",
    "EdenMasochistEditPack",
    "EdenMasochistPack",
    "EdenProject_Core",
    "EdenProject_Module",
    "EdenRockPack",
    "EdenVibesPack",
    "EdenXPack",
)
CORE_HINTS = {
    "! MegaMixThumbnailManager": "shared selection thumbnails",
    "ExPatch": "Extreme and Extra Extreme visibility",
    "LyricsPatch": "extended lyric length and line breaks",
    "MissingEditMotionsOPD": "edit osage playback data",
    "ModuleIDPatch": "module ID range",
    "SongIDPatch": "PV ID range",
    "SongLimitPatch": "song capacity and an alternate save",
}
RELATED_MODS = tuple(CORE_HINTS)
SHARED_ASSETS = (
    PV_DB,
    "rom/mod_pv_field.txt",
    "rom/pv_field.txt",
    "rom/lyrics.txt",
    "rom/mod_stage_data.bin",
    "rom/2d/mod_spr_db.bin",
    "rom/2d/spr_sel_pvtmb.farc",
    "rom/fontmap.farc",
    "rom/mod_gm_module_tbl.farc",
    "rom/mod_gm_customize_item_tbl.farc",
    "rom/mod_chritm_prop.farc",
    "rom/mod_hand_item_data.txt",
    "rom/gm_module_pose_tbl.toml",
)


def safe_relative(path: str) -> str:
    normalized = path.replace("\\", "/")
    parts = normalized.split("/")
    if any(part in {"", ".", ".."} or ":" in part or "\0" in part for part in parts):
        raise ValueError(f"unsafe relative path {path!r}")
    return normalized


def is_link(path: Path) -> bool:
    return path.is_symlink() or path.is_junction()


def checked_file(root: Path, relative: str) -> Path:
    path = root
    for part in safe_relative(relative).split("/"):
        path = path / part
        if is_link(path):
            raise ValueError(f"linked input {path}")
    return path


def parse_catalog(blob: bytes, path: Path) -> tuple[dict, str, list[dict]]:
    for encoding in ("utf-8-sig", "cp932"):
        try:
            text = blob.decode(encoding)
            break
        except UnicodeDecodeError:
            continue
    else:
        raise ValueError(f"unsupported text encoding: {path}")
    rows: dict[int, dict] = {}
    findings = []
    for number, line in enumerate(text.splitlines(), 1):
        if match := PV_LINE.fullmatch(line):
            raw_id, key, value = match.groups()
            row = rows.setdefault(int(raw_id), {})
            if key in row:
                findings.append(
                    {
                        "pv": int(raw_id),
                        "key": key,
                        "line": number,
                        "previous_line": row[key][1],
                        "different_values": row[key][0] != value,
                    }
                )
            row[key] = (value, number)
        elif line.lstrip().startswith("pv_"):
            issue = {"line": number, "issue": "unparsed PV line"}
            if owner := re.match(r"^\s*pv_([0-9]+)\.", line):
                issue["pv"] = int(owner[1])
            findings.append(issue)
    return rows, encoding, findings


def names(row: dict) -> dict[str, str]:
    return {key: item[0] for key, item in row.items() if key in TITLE_KEYS and item[0]}


def normalized_title(title: str) -> str:
    return unicodedata.normalize("NFKC", title).strip().strip('"').casefold()


def target_catalog(target_root: Path, index: Path) -> tuple[dict, dict, dict]:
    blob = index.read_bytes()
    document = json.loads(blob)
    dlc = document["dlc"]
    if (
        document["titleId"] != "0100F3100DA46000"
        or document["gameVersion"] != "1.0.8"
        or len(dlc) != 20
        or len(set(dlc)) != 20
    ):
        raise ValueError(f"unexpected JP 1.0.8 + 20 DLC identity in {index}")
    target_ids: dict[int, list] = defaultdict(list)
    target_names: dict[str, list] = defaultdict(list)
    verified = []
    for item in document["files"]:
        relative = item["path"]
        basename = PurePosixPath(relative).name.lower()
        if not basename.endswith(".txt") or "pv_db" not in basename:
            continue
        path = checked_file(target_root, relative)
        data = path.read_bytes()
        if len(data) != item["bytes"] or sha256(data).hexdigest() != item["sha256"]:
            raise ValueError(f"PV database identity differs from baseline: {path}")
        rows, encoding, findings = parse_catalog(data, path)
        verified.append({**item, "encoding": encoding, "text_ids": len(rows), "findings": findings})
        for pv, row in rows.items():
            titles = names(row)
            hit = {"pv": pv, "path": relative, "names": titles}
            target_ids[pv].append(hit)
            for name in sorted(set(map(normalized_title, titles.values()))):
                target_names[name].append(hit)
    if not verified or not target_ids:
        raise ValueError(f"no indexed baseline PV records in {index}")
    return (
        {
            "index_sha256": sha256(blob).hexdigest(),
            "title_id": document["titleId"],
            "game_version": document["gameVersion"],
            "dlc_ids": dlc,
            "verified_pv_text": verified,
            "text_ids": len(target_ids),
            "root": str(target_root),
        },
        target_ids,
        target_names,
    )


def raise_walk_error(error: OSError) -> None:
    raise error


def filesystem_inventory(root: Path) -> tuple[dict, list, dict]:
    files = {}
    skipped = []
    kinds = Counter()
    for directory, dirs, filenames in os.walk(root, onerror=raise_walk_error):
        parent = Path(directory)
        for name in sorted(dirs):
            path = parent / name
            if is_link(path):
                skipped.append(path.relative_to(root).as_posix())
                dirs.remove(name)
        dirs.sort()
        for name in sorted(filenames):
            path = parent / name
            relative = path.relative_to(root).as_posix()
            if is_link(path) or not path.is_file():
                skipped.append(relative)
                continue
            key = relative.casefold()
            if key in files:
                raise ValueError(
                    f"case-insensitive input path collision: {path} and {files[key]['path']}"
                )
            size = path.stat().st_size
            files[key] = {"path": relative, "bytes": size}
            kinds[path.suffix.casefold() or "(none)"] += 1
    return files, skipped, dict(sorted(kinds.items()))


def prefix(root: Path, entry: dict) -> bytes:
    with checked_file(root, entry["path"]).open("rb") as stream:
        return stream.read(4)


def find_reference(root: Path, files: dict, key: str, item: tuple) -> dict:
    declared, line = item
    result = {"field": key, "declared": declared, "line": line}
    try:
        relative = safe_relative(declared)
    except ValueError:
        return {**result, "status": "unsafe"}
    entry = files.get(relative.casefold())
    status = "literal"
    if entry is None and key == "movie_file_name" and relative.lower().endswith(".mp4"):
        entry = files.get(relative[:-4].casefold() + ".usm")
        status = "same-stem USM, alias unverified"
    if entry is None:
        return {**result, "status": "missing"}
    header = prefix(root, entry)
    return {
        **result,
        "status": status,
        **entry,
        "first_four_bytes": header.hex(),
        "size_at_least_four": len(header) == 4,
    }


def package_inventory(root: Path, priority: dict, loader_enabled: bool) -> tuple[dict, dict, dict]:
    config_file = checked_file(root, "config.toml")
    config_blob = config_file.read_bytes()
    config = tomllib.loads(config_blob.decode("utf-8-sig"))
    files, skipped, kinds = filesystem_inventory(root)
    include = config.get("include", ["."])
    enabled = bool(config.get("enabled", True))
    configured_dlls = [x for x in config.get("dll", []) if x]
    dll_files = []
    for entry in files.values():
        if entry["path"].lower().endswith(".dll"):
            path = checked_file(root, entry["path"])
            with path.open("rb") as stream:
                dll_files.append({**entry, "sha256": file_digest(stream, "sha256").hexdigest()})
    info = {
        "package": root.name,
        "name": config.get("name"),
        "version": config.get("version"),
        "author": config.get("author"),
        "description": config.get("description"),
        "config_sha256": sha256(config_blob).hexdigest(),
        "enabled": enabled,
        "loader_enabled": loader_enabled,
        "priority_index": priority.get(root.name),
        "include": include,
        "dll_declaration": configured_dlls,
        "dll_files": dll_files,
        "unresolved_dll_declarations": [x for x in configured_dlls if x.casefold() not in files],
        "files": len(files),
        "bytes": sum(entry["bytes"] for entry in files.values()),
        "file_suffix_counts": kinds,
        "skipped_links_or_special_files": skipped,
        "logical_paths_skipped": include != ["."],
        "shared_assets": [files[p] for p in SHARED_ASSETS if p in files],
    }
    if root.name == "EdenProject_Core" and "settings.toml" in files:
        settings = tomllib.loads(checked_file(root, "settings.toml").read_text(encoding="utf-8-sig"))
        info["settings"] = {
            key: settings[key]
            for key in (
                "romaji_lyrics",
                "disable_pvs",
                "hide_pv_watermark",
                "lite_version",
                "custom_module_poses",
                "cover_preview",
            )
            if key in settings
        }
    if root.name == "EdenProject_Module" and "meta.json" in files:
        meta = json.loads(checked_file(root, "meta.json").read_bytes())
        info["mod_manager_metadata"] = {
            key: meta[key]
            for key in ("descriptionLong", "binaries", "loadBefore", "loadAfter")
            if key in meta
        }
    rows = {}
    if include == ["."] and PV_DB in files:
        path = checked_file(root, files[PV_DB]["path"])
        data = path.read_bytes()
        rows, encoding, findings = parse_catalog(data, path)
        info["pv_database"] = {
            **files[PV_DB],
            "sha256": sha256(data).hexdigest(),
            "encoding": encoding,
            "text_ids": len(rows),
            "findings": findings,
        }
    return info, rows, files


def catalog_entry(root: Path, files: dict, pv: int, row: dict) -> dict:
    refs = {}
    for key, item in row.items():
        if key.endswith("_file_name") or DECLARED_ROM_PATH.match(item[0]):
            refs[key] = find_reference(root, files, key, item)
    charts = []
    chart_issues = []
    for key, item in row.items():
        match = DIFFICULTY_LENGTH.fullmatch(key)
        if not match:
            continue
        difficulty = match[1]
        length = item[0]
        if not re.fullmatch(r"\d{1,2}", length):
            chart_issues.append({"field": key, "value": length, "line": item[1]})
            continue
        for slot in range(int(length)):
            base = f"difficulty.{difficulty}.{slot}."
            reference = refs.get(base + "script_file_name")
            if reference is None:
                chart_issues.append(
                    {"field": base + "script_file_name", "issue": "declared slot has no script"}
                )
            charts.append(
                {
                    "difficulty": difficulty,
                    "slot": slot,
                    "script": reference,
                    "edition": row.get(base + "edition", (None,))[0],
                    "version": row.get(base + "version", (None,))[0],
                    "declared_format": row.get(base + "script_format", (None,))[0],
                    "little_endian_header": (
                        f"0x{int.from_bytes(bytes.fromhex(reference['first_four_bytes']), 'little'):08x}"
                        if reference and reference.get("size_at_least_four")
                        else None
                    ),
                }
            )
    art = []
    for n in sorted({str(pv), f"{pv:03}"}):
        if jacket := files.get(f"rom/2d/spr_sel_pv{n}.farc"):
            art.append({**jacket, "first_four_bytes": prefix(root, jacket).hex()})
    return {
        "pv": pv,
        "names": names(row),
        "movie_type": row.get("movie_pv_type", (None,))[0],
        "alternate_song_count_field": row.get("another_song.length", (None,))[0],
        "path_references": refs,
        "active_chart_slots": charts,
        "chart_issues": chart_issues,
        "art_candidates": art,
        "declared_symbolic_dependencies": {
            key: {"value": item[0], "line": item[1]}
            for key, item in row.items()
            if key.startswith(SYMBOLIC_PREFIXES)
        },
        "max_inline_lyric_codepoints": max(
            (len(item[0]) for key, item in row.items() if key.startswith("lyric.")), default=0
        ),
    }


def sample_reasons(entry: dict, info: dict) -> list[str]:
    refs = entry["path_references"]
    sound = refs.get("song_file_name", {})
    video = refs.get("movie_file_name", {})
    charts = entry["active_chart_slots"]
    reasons = []
    if not info["enabled"] or not info["loader_enabled"] or info["dll_files"] or info["dll_declaration"]:
        reasons.append("package disabled or contains a Windows code dependency")
    if entry["target_id_hits"] or entry["target_exact_title_hits"] or entry["other_eden_owners"]:
        reasons.append("PV or exact title overlap requires review")
    movie_is_usm = video.get("first_four_bytes") == "43524944"
    movie_is_literal_mp4 = video.get("status") == "literal" and video.get("path", "").lower().endswith(
        ".mp4"
    )
    if entry["movie_type"] != "ONLY" or not (movie_is_usm or movie_is_literal_mp4):
        reasons.append("missing movie-only USM or literal MP4 candidate")
    if sound.get("first_four_bytes") != "4f676753":
        reasons.append("main audio absent or without an OggS signature")
    if entry["alternate_song_count_field"] not in (None, "0", "1") or any(
        key.startswith("another_song.") for key in refs
    ):
        reasons.append("multiple vocal/audio variants")
    if any(ref["status"] not in {"literal", "same-stem USM, alias unverified"} for ref in refs.values()):
        reasons.append("one or more literal references unresolved")
    if (
        not charts
        or entry["chart_issues"]
        or any(not chart["little_endian_header"] or not chart["declared_format"] for chart in charts)
    ):
        reasons.append("active chart-slot metadata or header missing")
    if not entry["art_candidates"]:
        reasons.append("no individual jacket archive identified by filename")
    if any(
        key.startswith(("auth_3d", "stage", "field", "hand_item", "effect"))
        or key.startswith("motion")
        and item["value"] != "CMN_POSE_DEFAULT_T"
        for key, item in entry["declared_symbolic_dependencies"].items()
    ):
        reasons.append("scene dependency beyond the default pose")
    return reasons


def other_catalogs(mods: Path, registered: dict) -> tuple[dict, list]:
    owners: dict[int, list] = defaultdict(list)
    skipped = []
    for root in sorted(mods.iterdir()):
        if root.name in registered or not root.is_dir() or is_link(root):
            continue
        config = checked_file(root, "config.toml")
        pv_file = checked_file(root, PV_DB)
        if not config.is_file() or not pv_file.is_file():
            continue
        try:
            config_data = tomllib.loads(config.read_text(encoding="utf-8-sig"))
            if config_data.get("include", ["."]) != ["."]:
                skipped.append({"package": root.name, "issue": "non-default include scope"})
                continue
            rows, _, findings = parse_catalog(pv_file.read_bytes(), pv_file)
        except (ValueError, OSError) as exc:
            skipped.append({"package": root.name, "issue": str(exc)})
            continue
        if findings:
            skipped.append({"package": root.name, "findings": findings})
        for pv, row in rows.items():
            owners[pv].append(
                {"package": root.name, "enabled": config_data.get("enabled", True), "names": names(row)}
            )
    return owners, skipped


def build_report(mods: Path, dml_config: Path, target_root: Path, index: Path) -> dict:
    mods = mods.resolve(strict=True)
    blob = dml_config.read_bytes()
    dml = tomllib.loads(blob.decode("utf-8-sig"))
    priority = {name: i for i, name in enumerate(dml.get("priority", []))}
    enabled = bool(dml.get("enabled", True))
    target, target_ids, target_names = target_catalog(target_root, index)
    folders = {path.name: path for path in mods.iterdir() if path.is_dir() and not is_link(path)}
    eden = sorted(name for name in folders if name.startswith("Eden"))
    catalog = {}
    infos = {}
    assets = {}
    eden_owners: dict[int, list] = defaultdict(list)
    for folder in sorted(set(eden).union(name for name in RELATED_MODS if name in folders)):
        info, rows, files = package_inventory(folders[folder], priority, enabled)
        catalog[folder] = rows
        infos[folder] = info
        assets[folder] = files
        if folder in eden:
            for pv in rows:
                eden_owners[pv].append(folder)
    external, skipped = other_catalogs(mods, infos)
    for folder in infos:
        if folder not in eden:
            for pv, row in catalog[folder].items():
                external[pv].append(
                    {"package": folder, "enabled": infos[folder]["enabled"], "names": names(row)}
                )

    candidates = []
    records = []
    for folder in eden:
        info = infos[folder]
        for pv, row in sorted(catalog[folder].items()):
            entry = catalog_entry(folders[folder], assets[folder], pv, row)
            title_hits = {}
            for title in entry["names"].values():
                for hit in target_names.get(normalized_title(title), []):
                    title_hits[(hit["pv"], hit["path"])] = hit
            entry.update(
                {
                    "package": folder,
                    "target_id_hits": target_ids.get(pv, []),
                    "target_exact_title_hits": [title_hits[key] for key in sorted(title_hits)],
                    "other_eden_owners": [name for name in eden_owners[pv] if name != folder],
                    "external_steam_owners": external.get(pv, []),
                }
            )
            entry["sample_filter_reasons"] = sample_reasons(entry, info)
            if not entry["sample_filter_reasons"]:
                candidates.append(
                    {
                        "package": folder,
                        "pv": pv,
                        "names": entry["names"],
                        "chart_slots": len(entry["active_chart_slots"]),
                        "easy": any(
                            chart["difficulty"] == "easy" for chart in entry["active_chart_slots"]
                        ),
                        "external_steam_owners": entry["external_steam_owners"],
                    }
                )
            records.append(entry)
    asset_owners = defaultdict(list)
    for folder in eden:
        for path in assets[folder]:
            if path.startswith("rom/"):
                asset_owners[path].append(folder)
    return {
        "schema": "pjdios-eden-inventory/1",
        "result": "static-evidence-only",
        "mods_root": str(mods),
        "dml_config_sha256": sha256(blob).hexdigest(),
        "dml_config_enabled": enabled,
        "dml_mods_setting": dml.get("mods", "mods"),
        "target_text_baseline": target,
        "local_eden_packages": [infos[name] for name in eden],
        "missing_expected_eden_packages": sorted(set(EDEN_PACKS) - set(eden)),
        "additional_eden_named_packages": sorted(set(eden) - set(EDEN_PACKS)),
        "related_steam_packages": [
            {**infos[name], "capability_lead": CORE_HINTS.get(name)}
            for name in RELATED_MODS
            if name in infos
        ],
        "other_catalog_findings": skipped,
        "records": records,
        "eden_pv_duplicates": [
            {
                "pv": pv,
                "owners": owners,
                "same_property_map": all(
                    {k: v[0] for k, v in catalog[owner][pv].items()}
                    == {k: v[0] for k, v in catalog[owners[0]][pv].items()}
                    for owner in owners[1:]
                ),
            }
            for pv, owners in sorted(eden_owners.items())
            if len(owners) > 1
        ],
        "eden_same_path_assets": {
            path: owners for path, owners in sorted(asset_owners.items()) if len(owners) > 1
        },
        "sample_candidates": sorted(
            candidates,
            key=lambda item: (
                not item["easy"],
                bool(item["external_steam_owners"]),
                item["chart_slots"],
                item["pv"],
            ),
        ),
    }


def write_report(report: dict, output: Path) -> None:
    resolved = output.resolve()
    if not resolved.is_relative_to(REPORT_ROOT.resolve()) or resolved.suffix.casefold() != ".json":
        raise ValueError(f"output must be a JSON file within {REPORT_ROOT}")
    resolved.parent.mkdir(parents=True, exist_ok=True)
    stream = tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", newline="\n", dir=resolved.parent, delete=False
    )
    temporary = Path(stream.name)
    try:
        with stream:
            json.dump(report, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
        temporary.replace(resolved)
    finally:
        temporary.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mods", type=Path, default=STEAM)
    parser.add_argument("--dml-config", type=Path)
    parser.add_argument("--target-root", type=Path, default=NS)
    parser.add_argument("--target-index", type=Path, default=INDEX)
    parser.add_argument("--output", type=Path, default=REPORT_ROOT / "inventory.json")
    args = parser.parse_args()
    try:
        report = build_report(
            args.mods,
            args.dml_config or args.mods.parent / "config.toml",
            args.target_root,
            args.target_index,
        )
        write_report(report, args.output)
    except (OSError, ValueError, KeyError) as exc:
        parser.exit(1, f"Eden inventory failed: {exc}\n")
    print(
        f"Eden packages: {len(report['local_eden_packages'])}, PV records: {len(report['records'])}, "
        f"static sample candidates: {len(report['sample_candidates'])}"
    )
    print(f"Private report: {args.output.resolve()}")


if __name__ == "__main__":
    main()

"""Read-only cross-package evidence for the three Eden movie PV costumes."""

import re
import struct
import tomllib
import zlib
from hashlib import sha256
from pathlib import Path

from .common import NS, PRIVATE, STEAM, check_plain, digest, require, save
from .cover import _db, _str
from .eden import checked_file, parse_catalog
from .eligibility import _active

CANDIDATES = {1357: "EdenCutePack", 1365: "EdenDarkPack", 1319: "EdenMasochistPack"}
CHARACTERS = {
    "LUK": ("LUKA", "lukitm_tbl.txt"),
    "NER": ("NERU", "neritm_tbl.txt"),
    "MIK": ("MIKU", "mikitm_tbl.txt"),
}
COS = {("LUK", 10451), ("NER", 10461)}
MODULE_PACK = "EdenProject_Module"
ROM = "game/romfs"
MAIN = "code/updated/exefs/main"
MAIN_HASH = "fd61b057421968e121cbf22801f1898e6599daea1f50db10601be8e8bf5682ce"
MAIN_BUILD = "e2c90615267660a5a9d164454fdc99ca1c348268000000000000000000000000"


def farc(blob, members=None):
    """Read named members of the plaintext classic directory; report all member names."""
    signature = blob[:4]
    require(len(blob) >= 12 and signature in (b"FArc", b"FArC"), "expected plain classic FArc/FArC")
    size, alignment = struct.unpack_from(">2I", blob, 4)
    offset, end = 12, size + 8
    require(12 < end <= len(blob) and alignment > 0, "invalid FArc directory bounds")
    result = {}
    fmt = struct.Struct(">3I" if signature == b"FArC" else ">2I")
    while offset < end:
        nul = blob.find(b"\0", offset, end)
        require(offset < nul and nul + 1 + fmt.size <= end, "truncated FArc member entry")
        name = blob[offset:nul].decode("ascii")
        require(name not in result, "duplicate FArc member")
        start, packed, *logical = fmt.unpack_from(blob, nul + 1)
        offset = nul + 1 + fmt.size
        require(end <= start <= start + packed <= len(blob), "invalid FArc member bounds")
        result[name] = None
        if members is not None and name not in members:
            continue
        raw = blob[start : start + packed]
        if logical and logical[0]:
            require(logical[0] <= 128 * 1024 * 1024, "FArC logical size exceeds probe limit")
            stream = zlib.decompressobj(31)
            try:
                raw = stream.decompress(raw, logical[0] + 1)
            except zlib.error as error:
                raise ValueError("invalid FArC gzip member") from error
            require(
                stream.eof
                and not stream.unused_data
                and not stream.unconsumed_tail
                and len(raw) == logical[0],
                "FArC member size mismatch",
            )
        result[name] = raw
    return result


def properties(blob):
    result = {}
    for line in blob.decode("utf-8-sig").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, separator, value = line.partition("=")
        key = key.strip()
        require(separator and key and key not in result, f"invalid or repeated property {key!r}")
        result[key] = value.strip()
    return result


def rows(entries, group, field):
    pattern = re.compile(rf"{re.escape(group)}\.(\d+)\.{re.escape(field)}")
    return {int(match[1]): value for key, value in entries.items() if (match := pattern.fullmatch(key))}


def record(entries, group, index):
    prefix = f"{group}.{index}."
    return {key.removeprefix(prefix): value for key, value in entries.items() if key.startswith(prefix)}


def costume_data(entries, int_cos):
    sets = []
    item_indices = rows(entries, "item", "no")
    for index, id_value in rows(entries, "cos", "id").items():
        if int(id_value) != int_cos:
            continue
        cos = record(entries, "cos", index)
        item_numbers = [int(cos[f"item.{i}"]) for i in range(int(cos["item.length"]))]
        items = []
        for number in item_numbers:
            matches = [i for i, value in item_indices.items() if int(value) == number]
            require(len(matches) == 1, f"COS {int_cos}: missing or ambiguous item {number}")
            row = record(entries, "item", matches[0])
            items.append({"index": matches[0], "number": number, "fields": row})
        sets.append({"index": index, "items": items})
    require(len(sets) < 2, f"ambiguous COS {int_cos}")
    return sets


def object_db(blob, wanted, watched_ids=()):
    """Classic object DB set and mesh references. Preserve repeated mesh aliases as evidence."""
    require(len(blob) >= 20, "short object DB")
    set_count, _, set_offset, mesh_count, mesh_offset = struct.unpack_from("<5I", blob)
    require(
        20 <= set_offset <= set_offset + set_count * 36 <= len(blob)
        and 20 <= mesh_offset <= mesh_offset + mesh_count * 8 <= len(blob),
        "invalid object DB table bounds",
    )
    by_parent = {}
    found = {}
    for i in range(set_count):
        name, id_value, obj, tex, arc = struct.unpack_from("<5I", blob, set_offset + 36 * i)
        key = _str(blob, name)
        if key not in wanted and id_value not in watched_ids:
            continue
        require(key not in found and id_value not in by_parent, "ambiguous object set name or ID")
        entry = {
            "id": id_value,
            "obj": _str(blob, obj) if obj else None,
            "tex": _str(blob, tex) if tex else None,
            "archive": _str(blob, arc) if arc else None,
            "objects": [],
        }
        found[key] = entry
        by_parent[id_value] = entry
    for i in range(mesh_count):
        id_value, parent, name = struct.unpack_from("<HHI", blob, mesh_offset + i * 8)
        if parent in by_parent:
            by_parent[parent]["objects"].append({"id": id_value, "name": _str(blob, name)})
    return found


def evidence(blob):
    return {"bytes": len(blob), "sha256": sha256(blob).hexdigest(), "first_8_hex": blob[:8].hex()}


def preview_header(blob):
    """Read the fixed one-image module preview shape, including ATI2 planes."""
    require(len(blob) >= 32, "short module preview")
    magic, txp, textures, sprites, rect, tn, sn, modes = struct.unpack_from("<8I", blob)
    require(
        (magic, textures, sprites) == (0, 1, 1)
        and txp + 16 <= len(blob)
        and blob[txp : txp + 4] == b"TXP\x03"
        and rect + 40 <= len(blob)
        and tn + 4 <= len(blob)
        and sn + 4 <= len(blob)
        and modes + 8 <= len(blob),
        "unexpected module preview header",
    )
    start = txp + struct.unpack_from("<I", blob, txp + 12)[0]
    require(txp + 16 <= start <= len(blob) - 12, "bad module texture offset")
    signature, count, flags = struct.unpack_from("<3I", blob, start)
    require(
        signature in (0x04505854, 0x05505854)
        and 0 < count <= 32
        and start + 12 + 4 * count <= len(blob),
        "bad module texture header",
    )
    planes = []
    for i in range(count):
        pos = start + struct.unpack_from("<I", blob, start + 12 + 4 * i)[0]
        require(start + 12 + 4 * count <= pos <= len(blob) - 24, "bad module texture plane offset")
        signature, w, h, fmt, mip, size = struct.unpack_from("<6I", blob, pos)
        require(
            signature == 0x02505854 and w > 0 and h > 0 and pos + 24 + size <= len(blob),
            "bad module texture plane",
        )
        planes.append({"width": w, "height": h, "format": fmt, "mip": mip, "bytes": size})
    return {
        "sprite": _str(blob, struct.unpack_from("<I", blob, sn)[0]),
        "texture": _str(blob, struct.unpack_from("<I", blob, tn)[0]),
        "rect": struct.unpack_from("<4f", blob, rect + 24),
        "texture_flags": flags,
        "planes": planes,
    }


def input_file(root, relative):
    return checked_file(root, relative).read_bytes()


def archive_tables(root, relative, members):
    blob = input_file(root, relative)
    listing = farc(blob, members)
    return {"path": relative, **evidence(blob), "members": list(listing)}, {
        name: properties(data) for name, data in listing.items() if data is not None
    }


def module_rows(entries):
    return [
        dict(index=i, **record(entries, "module", i))
        for i, value in rows(entries, "module", "cos").items()
        if value in {"COS_10451", "COS_10461"}
    ]


def resource_reference(mods, pack, ref):
    path = checked_file(mods, f"{pack}/{ref}")
    if path.is_file():
        return {"declared": ref, "present": True, "sha256": digest(path), "bytes": path.stat().st_size}
    result = {"declared": ref, "present": False}
    if not ref.endswith(".mp4"):
        return result
    usm = ref.removesuffix(".mp4") + ".usm"
    path = checked_file(mods, f"{pack}/{usm}")
    if path.is_file():
        with path.open("rb") as stream:
            magic = stream.read(4).hex()
        result["pc_usm"] = {
            "path": usm,
            "sha256": digest(path),
            "bytes": path.stat().st_size,
            "magic_hex": magic,
        }
    return result


def inspect_sources(ns, mods):
    out = {
        "scope": "JP 1.0.8 Windows host static evidence",
        "songs": [],
        "module_sources": [],
        "costume_sources": [],
        "object_sources": [],
        "preview_sources": [],
    }
    main = checked_file(ns, MAIN)
    require(digest(main) == MAIN_HASH, "JP 1.0.8 main hash mismatch")
    with main.open("rb") as file:
        header = file.read(96)
    require(header[:4] == b"NSO0" and header[64:96].hex() == MAIN_BUILD, "JP main build ID mismatch")
    out["main_sha256"] = MAIN_HASH
    out["main_build_id"] = MAIN_BUILD
    actual_cos = set()
    for pv, pack in CANDIDATES.items():
        file = f"{pack}/rom/mod_pv_db.txt"
        blob = input_file(mods, file)
        table, encoding, issues = parse_catalog(blob, Path(file))
        require(not any(issue.get("pv") == pv for issue in issues), f"ambiguous PV{pv} source")
        fields = {key: value[0] for key, value in table[pv].items()}
        refs = [fields[k] for k in ("song_file_name", "movie_file_name")]
        refs.extend(v for k, v in _active(fields).items() if k.endswith(".script_file_name"))
        resources = [resource_reference(mods, pack, ref) for ref in sorted(set(refs))]
        performers = []
        for index in range(int(fields["performer.num"])):
            performer = record(fields, "performer", index)
            if int(performer.get("costume", 1)) > 1:
                actual_cos.add((performer["chara"], int(performer["costume"])))
            performers.append(performer)
        out["songs"].append(
            {
                "pv": pv,
                "source": file,
                "source_sha256": evidence(blob)["sha256"],
                "encoding": encoding,
                "performers": performers,
                "motion": {k: v for k, v in fields.items() if re.match(r"motion(?:2P)?\.", k)},
                "movie": {k: v for k, v in fields.items() if k.startswith("movie_")},
                "use_osage_play_data": fields.get("use_osage_play_data"),
                "resources": resources,
            }
        )
    require(actual_cos == COS, f"candidate COS references changed: {actual_cos}")
    filenames = {member for _, member in CHARACTERS.values()}
    source_rows = {}
    for root, prefix, scope in (
        (mods, f"{MODULE_PACK}/rom", "EdenProject_Module"),
        (mods, "X Song Pack/rom", "X Song Pack"),
        (ns, f"{ROM}/rom_switch/rom", "JP Switch"),
        (ns, f"{ROM}/rom_ps4/rom", "JP PS4"),
        (ns, f"{ROM}/rom_ps4_patch/rom", "JP PS4 patch"),
        (ns, f"{ROM}/rom_ps4_dlc/rom", "JP built-in mdata"),
    ):
        stem = "mod_" if root == mods else "mdata_" if scope.endswith("mdata") else ""
        chritm = f"{prefix}/{stem}chritm_prop.farc"
        if checked_file(root, chritm).is_file():
            archive, tables = archive_tables(root, chritm, filenames)
            matches = {
                f"{chara}_{number}": costume_data(tables.get(CHARACTERS[chara][1], {}), number - 1)
                for chara, number in sorted(COS)
            }
            out["costume_sources"].append({"scope": scope, **archive, "cos": matches})
            source_rows[scope] = matches
        module = f"{prefix}/{stem}gm_module_tbl.farc"
        if checked_file(root, module).is_file():
            archive, tables = archive_tables(root, module, {"gm_module_id.bin"})
            table = tables["gm_module_id.bin"]
            nearby = [int(v) for v in rows(table, "module", "id").values()]
            matches = module_rows(table)
            if scope == MODULE_PACK:
                for chara, cos in COS:
                    require(
                        sum(
                            m["chara"] == CHARACTERS[chara][0] and m["cos"] == f"COS_{cos}"
                            for m in matches
                        )
                        == 1,
                        f"Eden module row not unique for {chara} COS {cos}",
                    )
            out["module_sources"].append(
                {
                    "scope": scope,
                    **archive,
                    "matches": matches,
                    "count": len(nearby),
                    "max_module_id": max(nearby),
                    "target_ids_present": sorted({2004, 2144, 2149} & set(nearby)),
                }
            )
    return out, source_rows


def inspect_dependencies(ns, mods, out, source_rows):
    eden = f"{MODULE_PACK}/rom"
    items = [
        item
        for costumes in source_rows[MODULE_PACK].values()
        for costume in costumes
        for item in costume["items"]
    ]
    objsets = {v for item in items for k, v in item["fields"].items() if re.fullmatch(r"objset\.\d+", k)}
    pc_object_path = f"{eden}/objset/mod_obj_db.bin"
    blob = input_file(mods, pc_object_path)
    objects = object_db(blob, objsets)
    out["object_sources"].append({"path": pc_object_path, **evidence(blob), "sets": objects})
    require(set(objects) == objsets, "unresolved Eden object set")
    archives = {}
    effects = {}
    for item in items:
        fields = item["fields"]
        for i in range(int(fields["objset.length"])):
            obj = objects[fields[f"objset.{i}"]]
            name = obj["archive"]
            if name not in archives:
                path = f"{eden}/objset/{name}"
                raw = input_file(mods, path)
                contents = farc(raw, {obj["obj"], obj["tex"]})
                require(
                    all(contents.get(k) is not None for k in (obj["obj"], obj["tex"])),
                    f"object archive missing required member: {path}",
                )
                archives[name] = {
                    "path": path,
                    **evidence(raw),
                    "members": {k: evidence(v) for k, v in contents.items() if v is not None},
                }
        for key, uid in fields.items():
            if not re.fullmatch(r"data\.obj\.\d+\.uid", key):
                continue
            item_sets = [fields[k] for k in fields if re.fullmatch(r"objset\.\d+", k)]
            require(
                any(row["name"] == uid for s in item_sets for row in objects[s]["objects"]),
                f"item mesh not registered in its object set: {uid}",
            )
            if uid in effects:
                continue
            refs = []
            for directory, basename in (
                ("osage_play_data", uid.lower() + ".farc"),
                ("skin_param", f"ext_skp_{uid.lower()}.txt"),
            ):
                rel = f"{eden}/{directory}/{basename}"
                if checked_file(mods, rel).is_file():
                    refs.append({"path": rel, **evidence(input_file(mods, rel))})
            effects[uid] = refs
    out["archives"] = archives
    out["optional_effect_files"] = effects
    for layer, name in (
        ("rom_switch", "obj_db.bin"),
        ("rom_ps4_patch", "obj_db.bin"),
        ("rom_ps4_dlc", "mdata_obj_db.bin"),
    ):
        path = f"{ROM}/{layer}/rom/objset/{name}"
        blob = input_file(ns, path)
        matches = object_db(blob, objsets, {obj["id"] for obj in objects.values()})
        out["object_sources"].append({"path": path, **evidence(blob), "sets": matches})

    for root, prefix, filename in (
        (mods, eden, "mod_spr_db.bin"),
        (ns, f"{ROM}/rom_switch/rom", "spr_db.bin"),
        (ns, f"{ROM}/rom_ps4_patch/rom", "spr_db.bin"),
    ):
        path = f"{prefix}/2d/{filename}"
        blob = input_file(root, path)
        sets, sprites = _db(blob)
        matches = []
        wanted = {f"SPR_SEL_MD{i}CMN" for i in (2004, 2144, 2149)}
        for id_value, name, member, index in sets:
            if name not in wanted:
                continue
            archive = f"{prefix}/2d/{Path(member).stem}.farc"
            raw = input_file(root, archive)
            payload = farc(raw, {member})[member]
            info = preview_header(payload)
            matches.append(
                {
                    "name": name,
                    "member": member,
                    "id": id_value,
                    "items": [r for r in sprites if (r[2] >> 16) & 0xFFF == index],
                    "archive": {"path": archive, **evidence(raw)},
                    "image": {**evidence(payload), **info},
                }
            )
        out["preview_sources"].append({"path": path, **evidence(blob), "matches": matches})

    member = "spr_sel_md039cmn.bin"
    path = f"assets/{ROM}/rom_switch/rom/2d/{Path(member).stem}.farc.unpacked/{member}"
    blob = input_file(ns, path)
    out["jp_preview_example"] = {"path": path, **evidence(blob), **preview_header(blob)}

    motion = "assets/game/romfs/rom_switch/rom/rob/mot_db.farc.unpacked/mot_db.bin"
    blob = input_file(ns, motion)
    out["motion_symbols"] = {
        "path": motion,
        **evidence(blob),
        "offsets": {v: blob.find(v.encode() + b"\0") for v in ("CMN_POSE_DEFAULT_T", "CMN_MRA00_13_01")},
    }
    config = input_file(mods, f"{MODULE_PACK}/config.toml")
    patch = input_file(mods, "ModuleIDPatch/config.toml")
    out["pc_loader_declarations"] = {
        "module": tomllib.loads(config.decode("utf-8-sig")),
        "module_id_patch": tomllib.loads(patch.decode("utf-8-sig")),
    }
    paths = sorted(ns.glob("dlc/*/romfs/**/*module_info.txt"))
    out["module_dlc_declarations"] = []
    for file in paths:
        path = file.relative_to(ns).as_posix()
        raw = input_file(ns, path)
        table = properties(raw)
        values = {int(table[k]) for k in table if re.fullmatch(r"module\.\d+", k)}
        out["module_dlc_declarations"].append(
            {
                "path": path,
                **evidence(raw),
                "ids": sorted(values),
                "colliding_ids": sorted(values & {2004, 2144, 2149}),
            }
        )


def main():
    out, sources = inspect_sources(NS, STEAM)
    inspect_dependencies(NS, STEAM, out, sources)
    require(PRIVATE.is_dir(), "private parent missing")
    check_plain(PRIVATE)
    dest = PRIVATE / "module"
    dest.mkdir(exist_ok=True)
    check_plain(dest)
    save(dest / "report.json", out)
    print(
        f"PV rows: {len(out['songs'])}; costume archives: {len(out['archives'])}; {dest / 'report.json'}"
    )


if __name__ == "__main__":
    main()

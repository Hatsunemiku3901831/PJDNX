"""Read-only Eden module dependency inventory and JP slot dry run."""

import re
import struct
import tomllib
from collections import Counter, defaultdict
from functools import cache
from pathlib import PurePosixPath

from .common import (
    DLC,
    INDEX,
    INDEX_HASH,
    NS,
    PRIVATE,
    STEAM,
    TITLE,
    VERSION,
    check_plain,
    digest,
    read,
    require,
    save,
)
from .cover import _db, _str
from .eden import EDEN_PACKS, checked_file, parse_catalog
from .module_probe import (
    MAIN,
    MAIN_BUILD,
    MAIN_HASH,
    MODULE_PACK,
    ROM,
    evidence,
    farc,
    input_file,
    preview_header,
    properties,
    record,
    rows,
)

CHARACTERS = {
    "MIKU": "mik",
    "RIN": "rin",
    "LEN": "len",
    "LUKA": "luk",
    "NERU": "ner",
    "HAKU": "hak",
    "KAITO": "kai",
    "MEIKO": "mei",
    "SAKINE": "sak",
    "TETO": "tet",
}
LAYER_ARCHIVES = (("rom_switch", ""), ("rom_ps4", ""), ("rom_ps4_patch", ""), ("rom_ps4_dlc", "mdata_"))
NAME_BASE, CUSTOMIZE_NAME_BASE, NAME_LIMIT = 220, 881, 0x822
PLAN = ((2149, "LUKA", 10451, 769, 451), (2004, "NERU", 10461, 770, 461))
CHECK_MODULE_IDS = (661, 662, 751, 752, 769, 770, 2004, 2149)
CUSTOMIZE_PLAN = (1286, 743)
PREVIEW = re.compile(r"(?:SPR_SEL_MD|spr_sel_md)(\d+)(?:CMN|cmn)?(?:\.(?:farc|bin))?$", re.I)
CUSTOM_PREVIEW = re.compile(r"spr_cmnitm_thmb(\d+)(?:\.(?:farc|bin))?$", re.I)
PERFORMER = re.compile(r"performer\.(\d+)\.(?:pv_)?costume(?:\..*)?$")


def plain_string_array(blob):
    """Little-endian Classic string offsets; preserve whitespace and exact aliases."""
    require(len(blob) >= 4, "short str_array")
    table_end = struct.unpack_from("<I", blob)[0]
    require(4 <= table_end < len(blob) and table_end % 4 == 0, "invalid str_array table boundary")
    offsets = []
    decode = {}
    for (offset,) in struct.iter_unpack("<I", blob[:table_end]):
        if offset == 0:
            break
        require(table_end <= offset < len(blob), "invalid str_array string offset")
        offsets.append(offset)
        if offset not in decode:
            decode[offset] = _utf8_string(blob, offset)
    return offsets, decode


def _utf8_string(blob, offset):
    end = blob.find(b"\0", offset)
    require(end >= 0, "unterminated str_array string")
    return blob[offset:end].decode("utf-8")


def plan_name_update(blob, names, occupied_customize, custom_names=None):
    offsets, decode = plain_string_array(blob)
    shared = Counter(offsets)
    result = bytearray(blob)
    patches = []
    for id_value in names:
        require(0 <= id_value <= 1023, f"module ID outside native range: {id_value}")
        require(
            NAME_BASE + id_value - CUSTOMIZE_NAME_BASE not in occupied_customize,
            f"name slot used by customize ID: {id_value}",
        )
    slots = {NAME_BASE + mdl: ("module", mdl, name) for mdl, name in names.items()}
    for id_value, name in (custom_names or {}).items():
        index = CUSTOMIZE_NAME_BASE + id_value
        require(
            index not in slots and id_value not in occupied_customize,
            f"customize name collision: {id_value}",
        )
        slots[index] = ("customize", id_value, name)
    for index, (role, id_value, new_name) in sorted(slots.items()):
        require(0 <= index < min(len(offsets), NAME_LIMIT), f"name slot outside native range: {index}")
        pointer = offsets[index]
        require(decode[pointer] in ("", "BLANK"), f"name slot occupied: {index}")
        require(new_name and "\0" not in new_name, "invalid new module name")
        replacement = len(result)
        result.extend(new_name.encode("utf-8") + b"\0")
        struct.pack_into("<I", result, 4 * index, replacement)
        patches.append(
            {
                "role": role,
                "id": id_value,
                "index": index,
                "pointer_offset": 4 * index,
                "old_pointer": pointer,
                "old_text": decode[pointer],
                "old_alias_count": shared[pointer],
                "new_pointer": replacement,
                "new_text": new_name,
            }
        )
    new_offsets, new_decode = plain_string_array(result)
    changed = {p["index"] for p in patches}
    require(
        len(new_offsets) == len(offsets)
        and all(
            new_offsets[i] == old and new_decode[old] == decode[old]
            for i, old in enumerate(offsets)
            if i not in changed
        ),
        "unrelated string changed",
    )
    require(
        all(new_decode[new_offsets[p["index"]]] == p["new_text"] for p in patches),
        "module string readback",
    )
    return {
        "source": evidence(blob),
        "tables": len(offsets),
        "changes": patches,
        "in_memory_result": evidence(result),
    }


def table_rows(entries, group, field):
    return [(i, record(entries, group, i)) for i in sorted(rows(entries, group, field))]


def cos_from_label(label):
    require(re.fullmatch(r"COS_[0-9]+", label), f"unknown COS label: {label}")
    return int(label[4:])


def append_text_rows(original, additions):
    """Simulate simple additive table changes and read all old keys back exactly."""
    result = dict(original)
    before = dict(original)
    appended = []
    for group, length_key, id_key, new_rows in additions:
        size = int(result[length_key])
        require(
            set(rows(result, group, id_key)) == set(range(size)), f"non-contiguous base {group} rows"
        )
        for i, row in enumerate(new_rows, size):
            require(id_key in row, f"missing {group} row identity")
            require(
                row[id_key] not in rows(result, group, id_key).values(),
                f"duplicate {group} ID {row[id_key]}",
            )
            for key, value in row.items():
                name = f"{group}.{i}.{key}"
                require(name not in result, f"output row already present: {name}")
                result[name] = value
            appended.append({"group": group, "row": i, "id": row[id_key]})
        result[length_key] = str(size + len(new_rows))
        before.pop(length_key)
    content = "".join(f"{k}={v}\n" for k, v in sorted(result.items())).encode("utf-8")
    reread = properties(content)
    require(
        reread == result and all(reread[k] == value for k, value in before.items()),
        "text table readback changed original keys",
    )
    return {
        "appended": appended,
        "original_key_count": len(original),
        "original_keys_checked": len(before),
        "result_key_count": len(result),
        "in_memory_text": evidence(content),
    }


def item_sets(item):
    return {v for k, v in item.items() if re.fullmatch(r"objset\.\d+", k)}


def object_index(blob):
    """Preserve all physical rows, including duplicate names and mesh aliases."""
    require(len(blob) >= 20, "short object DB")
    sets, _, offset, meshes, mesh_offset = struct.unpack_from("<5I", blob)
    require(
        20 <= offset <= offset + 36 * sets <= len(blob)
        and 20 <= mesh_offset <= mesh_offset + 8 * meshes <= len(blob),
        "invalid object DB tables",
    )

    def string(at):
        return _str(blob, at) if at else None

    groups = defaultdict(list)
    by_id = defaultdict(list)
    for i in range(sets):
        name, id_value, obj, tex, archive = struct.unpack_from("<5I", blob, offset + 36 * i)
        name = string(name)
        group = {
            "row": i,
            "name": name,
            "id": id_value,
            "obj": string(obj),
            "tex": string(tex),
            "archive": string(archive),
            "meshes": defaultdict(list),
        }
        groups[name].append(group)
        by_id[id_value].append(group)
    for i in range(meshes):
        id_value, parent, name = struct.unpack_from("<HHI", blob, mesh_offset + 8 * i)
        for group in by_id[parent]:
            group["meshes"][string(name)].append(id_value)
    return groups, by_id


def input_sources(ns):
    require(digest(INDEX) == INDEX_HASH, "baseline index identity mismatch")
    index = read(INDEX)
    require(
        index["titleId"] == TITLE and index["gameVersion"] == VERSION and set(index["dlc"]) == set(DLC),
        "baseline title/version or DLC mismatch",
    )
    require(
        {p.name for p in checked_file(ns, "dlc").iterdir()} == set(DLC),
        "DLC directory identity mismatch",
    )
    manifest = {r["path"]: r for r in index["files"] if r["path"].startswith((ROM + "/", "dlc/"))}

    @cache
    def aligned_read(path):
        data = input_file(ns, path)
        info = evidence(data)
        require(
            info["sha256"] == manifest[path]["sha256"] and info["bytes"] == manifest[path]["bytes"],
            f"indexed file mismatch: {path}",
        )
        return data

    binary = checked_file(ns, MAIN)
    require(digest(binary) == MAIN_HASH, "unexpected JP main")
    with binary.open("rb") as file:
        require(file.read(96)[64:96].hex() == MAIN_BUILD, "unexpected JP main build-ID")
    return manifest, aligned_read


def _add_catalog_costumes(paths, read_bytes, taken):
    for path in sorted(paths):
        catalog, _, _ = parse_catalog(read_bytes(path), PurePosixPath(path))
        for pv, fields in catalog.items():
            for key, (value, line) in fields.items():
                performer = PERFORMER.fullmatch(key)
                if not performer or not value.isdecimal():
                    continue
                actor = f"performer.{performer[1]}.chara"
                if actor in fields:
                    chara = fields[actor][0]
                    chara = {
                        "MIK": "MIKU",
                        "LUK": "LUKA",
                        "NER": "NERU",
                        "HAK": "HAKU",
                        "KAI": "KAITO",
                        "MEI": "MEIKO",
                        "SAK": "SAKINE",
                        "TET": "TETO",
                    }.get(chara, chara)
                    taken[(chara, int(value))].append(
                        {"path": path, "pv": pv, "field": key, "line": line}
                    )


def inspect_base(manifest, read_bytes):
    baseline = {
        "module": defaultdict(list),
        "cos": defaultdict(list),
        "item": defaultdict(list),
        "customize": defaultdict(list),
        "bind": defaultdict(list),
        "preview": defaultdict(list),
        "custom_preview": defaultdict(list),
        "path_names": defaultdict(list),
        "object_names": defaultdict(list),
        "object_ids": defaultdict(list),
        "strings": {},
        "sources": {},
        "dlc": {id_value: [] for id_value in DLC},
    }
    for path in sorted(manifest):
        leaf = PurePosixPath(path).name
        baseline["path_names"][leaf.lower()].append(path)
        if match := PREVIEW.fullmatch(leaf):
            baseline["preview"][int(match[1])].append(path)
        if match := CUSTOM_PREVIEW.fullmatch(leaf):
            baseline["custom_preview"][int(match[1])].append(path)
        if leaf.endswith("_module_info.txt") or leaf.endswith("_customize_item_info.txt"):
            kind = "customize_item" if "_customize_item_" in leaf else "module"
            values = properties(read_bytes(path))
            column = "customize" if kind == "customize_item" else "module"
            ids = [int(v) for k, v in values.items() if re.fullmatch(rf"{kind}\.\d+", k)]
            for id_value in ids:
                baseline[column][id_value].append(path)
            baseline["sources"][path] = {"ids": sorted(ids), **evidence(read_bytes(path))}
            if path.startswith("dlc/"):
                baseline["dlc"][path.split("/")[1]].append(path)
        elif leaf == "str_array.bin":
            baseline["strings"][path] = read_bytes(path)
        elif leaf in ("spr_db.bin", "mdata_spr_db.bin"):
            data = read_bytes(path)
            sets, _ = _db(data)
            for _, name, _, _ in sets:
                if hit := PREVIEW.fullmatch(name):
                    baseline["preview"][int(hit[1])].append(f"{path}:{name}")
                if hit := CUSTOM_PREVIEW.fullmatch(name):
                    baseline["custom_preview"][int(hit[1])].append(f"{path}:{name}")
            baseline["sources"][path] = {"set_count": len(sets), **evidence(data)}
        elif leaf in ("obj_db.bin", "mdata_obj_db.bin"):
            data = read_bytes(path)
            groups, ids = object_index(data)
            for name, entries in groups.items():
                baseline["object_names"][name].extend(dict(path=path, **entry) for entry in entries)
            for id_value, entries in ids.items():
                baseline["object_ids"][id_value].extend(
                    {"path": path, "name": e["name"]} for e in entries
                )
            baseline["sources"][path] = {"set_count": sum(map(len, groups.values())), **evidence(data)}
    for layer, pref in LAYER_ARCHIVES:
        d = f"{ROM}/{layer}/rom"
        for name, column, member, kind in (
            ("gm_module_tbl.farc", "module", "gm_module_id.bin", "module"),
            ("gm_customize_item_tbl.farc", "customize", "gm_customize_item_id.bin", "cstm_item"),
        ):
            path = f"{d}/{pref}{name}"
            if path not in manifest:
                continue
            blob = read_bytes(path)
            table = properties(farc(blob, {member})[member])
            found = table_rows(table, kind, "id")
            baseline["sources"][path] = {"rows": len(found), **evidence(blob)}
            for index, row in found:
                at = {"path": path, "index": index}
                baseline[column][int(row["id"])].append(at)
                if column == "module":
                    baseline["cos"][(row["chara"], cos_from_label(row["cos"]))].append(at)
                if int(row.get("bind_module", "-1")) >= 0:
                    baseline["bind"][int(row["bind_module"])].append(at)
        path = f"{d}/{pref}chritm_prop.farc"
        if path not in manifest:
            continue
        blob = read_bytes(path)
        members = farc(blob)
        baseline["sources"][path] = {"members": list(members), **evidence(blob)}
        for chara, code in CHARACTERS.items():
            member = f"{code}itm_tbl.txt"
            if member not in members:
                continue
            table = properties(members[member])
            for index, row in table_rows(table, "cos", "id"):
                baseline["cos"][(chara, int(row["id"]) + 1)].append(
                    {"path": path, "member": member, "index": index}
                )
            for index, row in table_rows(table, "item", "no"):
                baseline["item"][(chara, int(row["no"]))].append(
                    {"path": path, "member": member, "index": index, "objsets": sorted(item_sets(row))}
                )
    paths = [p for p in manifest if "pv_db" in PurePosixPath(p).name.lower() and p.endswith(".txt")]
    _add_catalog_costumes(paths, read_bytes, baseline["cos"])
    baseline["catalog_paths"] = sorted(paths)
    return baseline


def inspect_eden(mods, baseline):
    prefix = f"{MODULE_PACK}/rom"
    source = {}

    def load(relative):
        path = f"{prefix}/{relative}"
        blob = input_file(mods, path)
        source[path] = evidence(blob)
        return blob

    registered = properties(farc(load("mod_gm_module_tbl.farc"))["gm_module_id.bin"])
    modules = table_rows(registered, "module", "id")
    require(
        int(registered["module.data_list.length"]) == len(modules) == 118,
        "unexpected Eden module table count",
    )
    chars = {k: properties(v) for k, v in farc(load("mod_chritm_prop.farc")).items()}
    customize = table_rows(
        properties(farc(load("mod_gm_customize_item_tbl.farc"))["gm_customize_item_id.bin"]),
        "cstm_item",
        "id",
    )
    local_names = tomllib.loads(load("lang2/mod_str_array.toml").decode("utf-8-sig"))
    preview_sets, sprite_rows = _db(load("2d/mod_spr_db.bin"))
    previews = defaultdict(list)
    for id_value, name, filename, index in preview_sets:
        if (match := PREVIEW.fullmatch(name)) or (match := CUSTOM_PREVIEW.fullmatch(name)):
            kind = "customize" if CUSTOM_PREVIEW.fullmatch(name) else "module"
            children = [
                {"id": r[0], "name": r[1], "index": r[2] & 0xFFFF, "texture": bool(r[2] & 0x10000000)}
                for r in sprite_rows
                if (r[2] >> 16) & 0xFFF == index
            ]
            previews[(kind, int(match[1]))].append(
                {
                    "id": id_value,
                    "name": name,
                    "member": filename,
                    "set_index": index,
                    "sprites": children,
                }
            )
    object_names, _ = object_index(load("objset/mod_obj_db.bin"))

    @cache
    def archive_check(file, members):
        relative = f"{prefix}/{file}"
        path = checked_file(mods, relative)
        result = {
            "path": relative,
            "present": path.is_file(),
            "same_name_in_jp": baseline["path_names"].get(path.name.lower(), []),
        }
        if not path.is_file():
            return result
        blob = path.read_bytes()
        result.update(evidence(blob))
        try:
            contents = farc(blob, set(members))
        except ValueError as error:
            result["plaintext_check"] = str(error)
            return result
        result["members"] = {name: evidence(data) for name, data in contents.items() if data is not None}
        result["missing_members"] = sorted(set(members) - result["members"].keys())
        if file.startswith("2d/") and len(members) == 1 and contents.get(members[0]) is not None:
            try:
                result["preview_shape"] = preview_header(contents[members[0]])
            except ValueError as error:
                result["preview_shape_check"] = str(error)
        return result

    archive_rows = {}
    groups = {}
    items = {}
    item_references = defaultdict(set)
    object_references = defaultdict(set)
    archive_references = defaultdict(set)
    module_ids = defaultdict(list)
    module_cos = defaultdict(list)
    item_rows = {key: defaultdict(list) for key in chars}
    cos_rows = {key: defaultdict(list) for key in chars}
    for member, table in chars.items():
        for index, row in table_rows(table, "item", "no"):
            item_rows[member][int(row["no"])].append({"row": index, "fields": row})
        for index, row in table_rows(table, "cos", "id"):
            cos_rows[member][int(row["id"])].append({"row": index, "fields": row})

    def add_archive(file, members, module_id):
        archive_rows[file] = archive_check(file, tuple(sorted(members)))
        archive_references[file].add(module_id)
        return file

    found = []
    for index, fields in modules:
        module_id = int(fields["id"])
        chara = fields["chara"]
        cos = cos_from_label(fields["cos"])
        member = CHARACTERS[chara] + "itm_tbl.txt"
        costumes = cos_rows[member][cos - 1]
        module_ids[module_id].append(index)
        module_cos[(chara, cos)].append(module_id)
        issues = []
        if len(costumes) != 1:
            issues.append({"costume_record_count": len(costumes)})
        module_items = set()
        for option in costumes:
            costume = option["fields"]
            for ordinal in range(int(costume["item.length"])):
                number = int(costume[f"item.{ordinal}"])
                key = f"{chara}:{number}"
                module_items.add(key)
                item_references[key].add(module_id)
                definitions = item_rows[member][number]
                jp_items = baseline["item"].get((chara, number), [])
                items[key] = {"member": member, "number": number, "eden": definitions, "jp": jp_items}
                if len(definitions) != 1:
                    issues.append(
                        {
                            "item": number,
                            "eden_item_count": len(definitions),
                            "jp_item_count": len(jp_items),
                        }
                    )
                for item in definitions:
                    row = item["fields"]
                    meshes = {v for k, v in row.items() if re.fullmatch(r"data\.obj\.\d+\.uid", k)}
                    set_names = sorted(item_sets(row))
                    known = set()
                    for group in set_names:
                        object_references[group].add(module_id)
                        models = object_names.get(group, [])
                        original = baseline["object_names"].get(group, [])
                        collisions = {
                            entry["id"]: baseline["object_ids"].get(entry["id"], [])
                            for entry in models
                            if entry["id"] in baseline["object_ids"]
                        }
                        groups[group] = {
                            "eden": models,
                            "jp": original,
                            "jp_set_id_collisions": list(collisions.values()),
                        }
                        known.update(mesh for model in [*models, *original] for mesh in model["meshes"])
                        if len(models) > 1 or (not models and not original):
                            issues.append(
                                {
                                    "object_set": group,
                                    "eden_count": len(models),
                                    "jp_count": len(original),
                                }
                            )
                        for model in models:
                            if model["archive"]:
                                name = add_archive(
                                    "objset/" + model["archive"],
                                    {k for k in (model["obj"], model["tex"]) if k},
                                    module_id,
                                )
                                if not archive_rows[name]["present"] or archive_rows[name].get(
                                    "missing_members"
                                ):
                                    issues.append({"object_archive_needs_review": name})
                    if "NULL" in meshes:
                        item["literal_null_mesh_uid"] = True
                    if missing := meshes - known - {"NULL"}:
                        issues.append(
                            {"item": number, "mesh_not_in_declared_object_sets": sorted(missing)}
                        )
                    optional = []
                    for uid in sorted(meshes):
                        for file in (
                            f"skin_param/ext_skp_{uid.lower()}.txt",
                            f"osage_play_data/{uid.lower()}.farc",
                        ):
                            path = checked_file(mods, f"{prefix}/{file}")
                            if path.is_file():
                                optional.append(
                                    {
                                        "path": path.relative_to(mods).as_posix(),
                                        "bytes": path.stat().st_size,
                                    }
                                )
                    item["optional_skin_and_osage"] = optional
        module_previews = previews[("module", module_id)]
        if not module_previews:
            issues.append({"no_module_preview_registration": True})
        for preview in module_previews:
            file = f"2d/{PurePosixPath(preview['member']).stem}.farc"
            preview["archive_reference"] = add_archive(file, {preview["member"]}, module_id)
            if not archive_rows[file]["present"] or archive_rows[file].get("missing_members"):
                issues.append({"module_preview_needs_review": file})
        bindings = [
            {"row": i, **row} for i, row in customize if int(row.get("bind_module", "-1")) == module_id
        ]
        for binding in bindings:
            for preview in previews[("customize", int(binding["id"]))]:
                file = f"2d/{PurePosixPath(preview['member']).stem}.farc"
                preview["archive_reference"] = add_archive(file, {preview["member"]}, module_id)
            binding["previews"] = previews[("customize", int(binding["id"]))]
        found.append(
            {
                "row": index,
                "id": module_id,
                "character": chara,
                "text_cos": cos,
                "internal_cos": cos - 1,
                "fields": fields,
                "costume_member": member,
                "costume_records": costumes,
                "items": sorted(module_items),
                "preview": module_previews,
                "bound_customize": bindings,
                "jp_module_registration": baseline["module"].get(module_id, []),
                "jp_cos_registration": baseline["cos"].get((chara, cos), []),
                "jp_preview_registration_or_file": baseline["preview"].get(module_id, []),
                "findings": issues,
            }
        )
    return {
        "modules": found,
        "items": items,
        "object_groups": groups,
        "archives": archive_rows,
        "pc_input_files": source,
        "shared_items": {k: sorted(v) for k, v in item_references.items() if len(v) > 1},
        "shared_object_groups": {k: sorted(v) for k, v in object_references.items() if len(v) > 1},
        "shared_archives": {k: sorted(v) for k, v in archive_references.items() if len(v) > 1},
        "duplicates_in_eden_module_id": {k: v for k, v in module_ids.items() if len(v) > 1},
        "duplicates_in_same_eden_character_cos": {
            f"{k[0]}:{k[1]}": v for k, v in module_cos.items() if len(v) > 1
        },
        "eden_module_ids": sorted(module_ids),
        "eden_costume_keys": [
            f"{ch}:{cos + 1}"
            for ch, code in CHARACTERS.items()
            for cos in sorted(cos_rows[code + "itm_tbl.txt"])
        ],
        "eden_customize_ids": sorted(int(row["id"]) for _, row in customize),
        "eden_customize_name_ids": sorted(int(k) for k in local_names.get("customize", {})),
        "eden_string_names": [local_names.get("module", {}), local_names.get("customize", {})],
        "eden_preview_keys": sorted(f"{kind}:{num}" for (kind, num), v in previews.items() if v),
    }


def make_dry_run(mods, baseline, eden, read_jp):
    result = {
        "recommendations": [],
        "module_name_slot_examples": {},
        "character_cos_occupancy": {},
        "customize_name_slot_examples": {},
        "unresolved_runtime_checks": [
            "module choice, equipment, renderer, unlock/buy state and persistence",
            "object texture ID resolution after registering all donor assets",
            "JP host equivalent for PC resources or optional physics not covered by the module tables",
        ],
    }
    names = {}
    inserted_modules = []
    text_tables = {}
    all_taken_preview = set(eden["eden_preview_keys"])
    taken_customize = (
        set(baseline["customize"])
        | set(eden["eden_customize_ids"])
        | set(eden["eden_customize_name_ids"])
    )
    free_aliases = set(eden["eden_costume_keys"])
    used_pc_costumes = defaultdict(list)
    _add_catalog_costumes(
        [
            f"{p}/rom/mod_pv_db.txt"
            for p in EDEN_PACKS
            if checked_file(mods, f"{p}/rom/mod_pv_db.txt").is_file()
        ],
        lambda p: input_file(mods, p),
        used_pc_costumes,
    )
    for original_id, chara, original_cos, target_id, target_cos in PLAN:
        rows_for_source = [entry for entry in eden["modules"] if entry["id"] == original_id]
        require(len(rows_for_source) == 1, f"ambiguous source module {original_id}")
        row = rows_for_source[0]
        require(
            row["character"] == chara
            and row["text_cos"] == original_cos
            and len(row["costume_records"]) == 1,
            f"source changed for module {original_id}",
        )
        require(
            not (
                target_id in baseline["module"]
                or target_id in baseline["bind"]
                or target_id in baseline["preview"]
                or target_id in eden["eden_module_ids"]
                or f"module:{target_id}" in all_taken_preview
            ),
            f"target module ID occupied: {target_id}",
        )
        require(
            1 <= target_cos <= 499
            and (chara, target_cos) not in baseline["cos"]
            and (chara, target_cos) not in used_pc_costumes
            and f"{chara}:{target_cos}" not in free_aliases,
            f"target character COS occupied: {chara}:{target_cos}",
        )
        require(not row["findings"], f"local dependency issue for module {original_id}")
        items = [eden["items"][key] for key in row["items"]]
        require(not any(item["jp"] for item in items), f"native item.no collision: {original_id}")
        for item in items:
            for entry in item["eden"]:
                for name in item_sets(entry["fields"]):
                    obj = eden["object_groups"][name]
                    require(
                        not obj["jp"] and not obj["jp_set_id_collisions"],
                        f"native object set conflict: {name}",
                    )
        names[target_id] = row["fields"]["name"]
        inserted_modules.append(dict(row["fields"], id=str(target_id), cos=f"COS_{target_cos:03d}"))
        actual_chritm = f"{ROM}/rom_switch/rom/chritm_prop.farc"
        char_members = farc(read_jp(actual_chritm), {row["costume_member"]})
        target_props = properties(char_members[row["costume_member"]])
        costume = dict(row["costume_records"][0]["fields"], id=str(target_cos - 1))
        text_tables[f"{actual_chritm}:{row['costume_member']}"] = append_text_rows(
            target_props,
            [
                ("cos", "cos.length", "id", [costume]),
                ("item", "item.length", "no", [item["eden"][0]["fields"] for item in items]),
            ],
        )
        result["recommendations"].append(
            {
                "character": chara,
                "source_module": original_id,
                "target_module": target_id,
                "module_row": row["row"],
                "source_cos": original_cos,
                "target_cos": target_cos,
                "source_internal_cos": original_cos - 1,
                "target_internal_cos": target_cos - 1,
                "costume_member": row["costume_member"],
                "costume_row": row["costume_records"][0]["row"],
                "preserve_item_numbers": sorted(item["number"] for item in items),
                "source_pv_fields": used_pc_costumes[(chara, original_cos)],
                "module_preview_old": f"SPR_SEL_MD{original_id:03d}CMN",
                "module_preview_new": f"SPR_SEL_MD{target_id:03d}CMN",
                "name_slot": NAME_BASE + target_id,
                "bound_customize": row["bound_customize"],
            }
        )
        result["character_cos_occupancy"][chara] = {
            str(cos): taken
            for (c, cos), taken in baseline["cos"].items()
            if c == chara and 1 <= cos <= 499
        }
    old_custom, new_custom = CUSTOMIZE_PLAN
    ia = result["recommendations"][1]
    bound = [r for r in ia["bound_customize"] if int(r["id"]) == old_custom]
    require(len(bound) == 1, "ambiguous IA hair customize row")
    hair = bound[0]
    require(
        hair["obj_id"] == "18500" and len(hair["previews"]) == 1, "unexpected IA hair part or preview"
    )
    require(
        new_custom not in taken_customize
        and new_custom not in baseline["custom_preview"]
        and f"customize:{new_custom}" not in all_taken_preview,
        "proposed customize ID occupied",
    )
    require(
        CUSTOMIZE_NAME_BASE + new_custom - NAME_BASE not in baseline["module"],
        "proposed customize name slot used by a native module",
    )
    result["ia_hair"] = {
        "source_customize_id": old_custom,
        "target_customize_id": new_custom,
        "source_bind_module": int(hair["bind_module"]),
        "target_bind_module": ia["target_module"],
        "retain_chritm_item_no_and_obj_id": int(hair["obj_id"]),
        "name_slot": CUSTOMIZE_NAME_BASE + new_custom,
        "source_name": hair["name"],
        "preview_old": f"SPR_CMNITM_THMB{old_custom}",
        "preview_new": f"SPR_CMNITM_THMB{new_custom}",
        "source_registration": hair,
    }
    path = f"{ROM}/rom_switch/rom/gm_module_tbl.farc"
    member = "gm_module_id.bin"
    module_props = properties(farc(read_jp(path), {member})[member])
    text_tables[f"{path}:{member}"] = append_text_rows(
        module_props,
        [
            ("module", "module.data_list.length", "id", inserted_modules),
        ],
    )
    path = f"{ROM}/rom_switch/rom/gm_customize_item_tbl.farc"
    member = "gm_customize_item_id.bin"
    customize_props = properties(farc(read_jp(path), {member})[member])
    customize_row = {key: value for key, value in hair.items() if key not in {"previews", "row"}}
    customize_row.update(id=str(new_custom), bind_module=str(ia["target_module"]))
    text_tables[f"{path}:{member}"] = append_text_rows(
        customize_props,
        [
            ("cstm_item", "cstm_item.data_list.length", "id", [customize_row]),
        ],
    )
    result["jp_table_dry_run"] = text_tables
    for path, blob in sorted(baseline["strings"].items()):
        offsets, decode = plain_string_array(blob)
        counts = Counter(offsets)

        def inspect(index):
            if index >= len(offsets):
                return {"index": index, "outside": True}
            pointer = offsets[index]
            return {
                "index": index,
                "offset": 4 * index,
                "pointer": pointer,
                "value": decode[pointer],
                "aliases": counts[pointer],
                "outside_native_getter": index >= NAME_LIMIT,
            }

        result["module_name_slot_examples"][path] = {
            str(id_value): inspect(NAME_BASE + id_value) for id_value in CHECK_MODULE_IDS
        }
        result["customize_name_slot_examples"][path] = {
            str(id_value): inspect(CUSTOMIZE_NAME_BASE + id_value) for id_value in (741, 742, 743, 1286)
        }
    custom_names = {new_custom: hair["name"]}
    result["string_array_dry_run"] = {
        path: plan_name_update(blob, names, taken_customize, custom_names)
        for path, blob in sorted(baseline["strings"].items())
    }
    result["dlc_coverage"] = {
        id_value: {
            "module_or_customize_lists": paths,
            "pv_tables": [p for p in baseline["catalog_paths"] if p.startswith(f"dlc/{id_value}/")],
        }
        for id_value, paths in baseline["dlc"].items()
    }
    return result


def main():
    manifest, read_bytes = input_sources(NS)
    baseline = inspect_base(manifest, read_bytes)
    eden = inspect_eden(STEAM, baseline)
    dry_run = make_dry_run(STEAM, baseline, eden, read_bytes)
    for id_value, coverage in dry_run["dlc_coverage"].items():
        coverage["paths_in_index"] = sum(p.startswith(f"dlc/{id_value}/") for p in manifest)
    eden["dry_run"] = dry_run
    eden["jp_input_files"] = baseline["sources"]
    eden["jp_pv_files"] = baseline["catalog_paths"]
    eden["jp_identity"] = {
        "main_sha256": MAIN_HASH,
        "main_build_id": MAIN_BUILD,
        "index_sha256": INDEX_HASH,
        "title_id": TITLE,
        "version": VERSION,
        "dlc_count": len(DLC),
    }
    require(PRIVATE.is_dir(), "private parent missing")
    check_plain(PRIVATE)
    dest = PRIVATE / "module-slots"
    dest.mkdir(exist_ok=True)
    check_plain(dest)
    save(dest / "report.json", eden)
    print(
        f"Eden modules: {len(eden['modules'])}; object groups: {len(eden['object_groups'])}; {dest / 'report.json'}"
    )


if __name__ == "__main__":
    main()

"""Selected Eden costume and menu experiments. No live game inputs are modified."""

import gzip
import hashlib
import struct
import tomllib
from bisect import bisect_left

from .common import INDEX, INDEX_HASH, NS, STEAM, digest, read, require
from .cover import _db, _pack, _serialize, _unpack
from .eden import checked_file
from .module_ids import HAIR, MAPPING, PREVIEWS, SPR, STRINGS, SW
from .module_probe import (
    CHARACTERS,
    costume_data,
    farc,
    preview_header,
    properties,
    record,
    rows,
)

SOURCE = STEAM / "EdenProject_Module/rom"
ROM = NS / "game/romfs"
PINS = {
    "lang2/mod_str_array.toml": "8ff7b95d026991972666a090bcdf7f55980df55813be4fe91f9f2c47370668fc",
    "2d/spr_sel_md342cmn.farc": "e7123307fa2f5d83b66b5008156c5af14c429d4dc0ae35c59ee3d05b80d159a9",
    "mod_gm_module_tbl.farc": "bab4ff80bbe6934f1c2a73ec84fe4afbed378c28e2bc409bf95e1c6a952e869b",
    "mod_chritm_prop.farc": "6de8914b51fa66c2da619bc214cd7a67c973ed0b2265759fb081af36bb8d0e33",
    "mod_gm_customize_item_tbl.farc": "b97cc41aee28e09a70e8e1809bf08c28fc98439f37e88a02e7e67e8fc7f3b515",
    "2d/mod_spr_db.bin": "03824ede08c07552982e26a4389dba91b8f68884058e15d56e79964cb9d19b99",
    "2d/spr_sel_md2149cmn.farc": "1fe2913a29210c82a850cda70e8f913835425bf8fa623439645e5f004875ff95",
    "2d/spr_sel_md2004cmn.farc": "8c5cbd8a72b68c5de82a218540977ee453205a58c3c5e9fd8c350c82e5aebbed",
    "2d/spr_cmnitm_thmb1286.farc": "609131efafb7c7c4d69b0b072568789093a96708e3dc3f9ac87e6f40f7b501ef",
}


def pc_bytes(relative):
    path = checked_file(SOURCE, relative)
    require(digest(path) == PINS[relative], f"changed Eden Module file: {relative}")
    return path.read_bytes()


def merge_rows(blob, groups):
    """Interleave byte keys, preserving exact lines outside the declared count fields."""
    original = properties(blob)
    counts, additions = {}, {}
    for group, marker, new in groups:
        size_key = group + "." + marker
        start = int(original[size_key])
        counts[size_key] = str(start + len(new))
        for i, fields in enumerate(new, start):
            for k, v in fields.items():
                key = f"{group}.{i}.{k}"
                require(key not in original and key not in additions, "new record overwrites original")
                require(
                    isinstance(v, str) and not any(c in v for c in "\0\r\n"), "invalid property field"
                )
                additions[key] = v
    pending = sorted((key.encode(), value.encode()) for key, value in additions.items())
    updated = bytearray()
    for line in blob.splitlines(keepends=True):
        if line.startswith(b"#") or not line.strip():
            updated.extend(line)
            continue
        key = line.split(b"=", 1)[0]
        while pending and pending[0][0] < key:
            k, v = pending.pop(0)
            updated.extend(k + b"=" + v + b"\n")
        if key.decode() in counts:
            line = key + b"=" + counts[key.decode()].encode() + b"\n"
        updated.extend(line)
    require(not pending, "new key beyond count row")
    result = bytes(updated)
    check = properties(result)
    require(check == original | counts | additions, "merged rows differ")
    keys = [k.encode() for k in check]
    require(keys == sorted(keys), "unordered property table")
    for name in additions:
        key = name.encode()
        require(keys[bisect_left(keys, key)] == key, "new property not visible")
    return result


def archive(members):
    """Classic aligned-1 multi-member FArC. Preserve each unmodified member's payload."""
    encoded = []
    size = 4
    for name, buf in members.items():
        label = name.encode("ascii") + b"\0"
        require(b"/" not in label and b"\\" not in label and buf, "invalid archive member")
        enc = gzip.compress(buf, compresslevel=9, mtime=0)
        size += len(label) + 12
        encoded.append((label, enc, len(buf)))
    head = bytearray(b"FArC" + struct.pack(">II", size, 1))
    body = bytearray()
    for name, enc, n in encoded:
        head.extend(name + struct.pack(">III", 8 + size + len(body), len(enc), n))
        body.extend(enc)
    data = bytes(head + body)
    require(farc(data) == members, "archive payload mismatch")
    return data


def strings(blob, names):
    """Redirect only explicitly empty entries. All other aliases must keep the shared string."""
    original_count = struct.unpack_from("<I", blob)[0] // 4
    require(0 < original_count <= len(blob) // 4, "bad name directory")
    out = bytearray(blob)
    for idx, label in names.items():
        require(0 <= idx < original_count and label and "\0" not in label, "bad menu name")
        pos = struct.unpack_from("<I", blob, 4 * idx)[0]
        require(blob[pos : pos + 6] == b"BLANK\0", f"occupied name slot {idx}")
        struct.pack_into("<I", out, idx * 4, len(out))
        out.extend(label.encode() + b"\0")
    out.extend(bytes(-len(out) % 16))
    restored = bytearray(out[: len(blob)])
    for idx, label in names.items():
        pos = struct.unpack_from("<I", out, 4 * idx)[0]
        require(out[pos : out.index(0, pos)].decode() == label, "name lookup failed")
        restored[idx * 4 : idx * 4 + 4] = blob[idx * 4 : idx * 4 + 4]
    require(restored == blob, "changed unrelated string or pointer")
    return bytes(out)


def find_id(table, prefix, number):
    found = [n for n, v in rows(table, prefix, "id").items() if int(v) == number]
    require(len(found) == 1, f"{prefix}: number {number} absent or ambiguous")
    return record(table, prefix, found[0])


def append_costume(original, donor, old, low):
    jp = properties(original)
    pc = properties(donor)
    require(1 <= low <= 499 and str(low - 1) not in rows(jp, "cos", "id").values(), "COS unavailable")
    (source,) = costume_data(pc, old - 1)
    items = [v["fields"] for v in source["items"]]
    require(
        not ({v["no"] for v in items} & set(rows(jp, "item", "no").values())),
        "colliding costume item numbers",
    )
    cos = dict(record(pc, "cos", source["index"]), id=str(low - 1))
    updated = merge_rows(original, [("cos", "length", [cos]), ("item", "length", items)])
    (reread,) = costume_data(properties(updated), low - 1)
    require([r["fields"] for r in reread["items"]] == items, "changed costume item references")
    return updated, items


def previews(blob):
    """Append the original inner preview bytes using JP registration names and unused set slots."""
    sets, entries = _db(blob)
    old_sets = len(sets)
    resources = {}
    set_id = max(r[0] for r in sets) + 1
    row_id = max(r[0] for r in entries) + 1
    for old, new, expected in PREVIEWS:
        src, b = _unpack(pc_bytes("2d/spr_" + old + ".farc"))
        require(src == "spr_" + old + ".bin" and len(sets) < 4096, "preview member or capacity")
        header = preview_header(b)
        require(
            header["sprite"] == expected
            and header["texture"] == "MERGE_BC5COMP_0"
            and [(p["format"], p["width"], p["height"]) for p in header["planes"]]
            == [(11, 512, 512), (11, 256, 256)],
            "unexpected module image",
        )
        target = "spr_" + new
        name = target.upper()
        idx = len(sets)
        sets.append((set_id, name, target + ".bin", idx))
        entries.append((row_id, "SPRTEX_" + new.upper() + "_" + header["texture"], (idx | 0x1000) << 16))
        entries.append((row_id + 1, name + "_" + expected, idx << 16))
        resources[SW + "2d/" + target + ".farc"] = _pack(target + ".bin", b)
        set_id += 1
        row_id += 2
    merged = _serialize(sets, entries)
    require(
        _db(merged) == (sets, entries) and len(sets) == old_sets + len(PREVIEWS),
        "preview registrations changed",
    )
    resources[SPR] = merged
    return resources


def merge_tables(sprite_db):
    require(digest(INDEX) == INDEX_HASH, "unexpected JP content index")
    known = {d["path"]: d["sha256"] for d in read(INDEX)["files"]}

    def jp(path):
        f = checked_file(ROM, path)
        require(digest(f) == known["game/romfs/" + path], f"changed JP table: {path}")
        return f.read_bytes()

    menus = "gm_module_tbl.farc"
    costume = "chritm_prop.farc"
    custom = "gm_customize_item_tbl.farc"
    module = farc(jp(SW + menus))
    parts = farc(jp(SW + costume))
    hair = farc(jp(SW + custom))
    pc_modules = properties(farc(pc_bytes("mod_" + menus))["gm_module_id.bin"])
    pc_parts = farc(pc_bytes("mod_" + costume))
    pc_custom = properties(farc(pc_bytes("mod_" + custom))["gm_customize_item_id.bin"])
    old = properties(module["gm_module_id.bin"])
    old_hair = properties(hair["gm_customize_item_id.bin"])
    require(str(HAIR) not in rows(old_hair, "cstm_item", "id").values(), "customization ID collision")
    added, names, links = [], {}, {}
    for short, (original, low, source, number) in MAPPING.items():
        character, member = CHARACTERS[short]
        require(
            str(number) not in rows(old, "module", "id").values() and number < 1024,
            "module ID collision",
        )
        entry = find_id(pc_modules, "module", source)
        require(
            entry["chara"] == character and entry["cos"] == f"COS_{original}", "donor character mismatch"
        )
        added.append(dict(entry, id=str(number), cos=f"COS_{low:03d}"))
        names[220 + number] = entry["name"]
        parts[member], items = append_costume(parts[member], pc_parts[member], original, low)
        links[short] = dict(
            source=source,
            number=number,
            sourceCos=original,
            cos=low,
            itemNumbers=[int(x["no"]) for x in items],
        )
    new_hair = find_id(pc_custom, "cstm_item", 1286)
    require(
        new_hair["chara"] == "NERU"
        and new_hair["bind_module"] == "2004"
        and int(new_hair["obj_id"]) in links["NER"]["itemNumbers"],
        "wrong hair binding",
    )
    hair_entry = dict(new_hair, id=str(HAIR), bind_module=str(links["NER"]["number"]))
    names[881 + HAIR] = hair_entry["name"]
    module["gm_module_id.bin"] = merge_rows(
        module["gm_module_id.bin"], [("module", "data_list.length", added)]
    )
    hair["gm_customize_item_id.bin"] = merge_rows(
        hair["gm_customize_item_id.bin"], [("cstm_item", "data_list.length", [hair_entry])]
    )
    result = {SW + menus: archive(module), SW + custom: archive(hair), SW + costume: archive(parts)}
    translations = tomllib.loads(pc_bytes("lang2/mod_str_array.toml").decode("utf-8-sig"))
    localized = {}
    for path in STRINGS:
        lang = path.split("/")[-2]
        labels = names.copy()
        if lang != "jp":
            labels[991] = translations[lang]["module"]["342"]
        result[path] = strings(jp(path), labels)
        localized[lang] = labels[991]
    additions = previews(sprite_db)
    for path in additions:
        if path != SPR:
            require(
                not any(k.endswith("/" + path.removeprefix("rom_switch/")) for k in known),
                f"preview file conflict {path}",
            )
    result.update(additions)
    return result, dict(
        mappings=links,
        hair=hair_entry,
        labels=names,
        mikudayo=localized,
        hashes={p: hashlib.sha256(v).hexdigest() for p, v in result.items()},
    )

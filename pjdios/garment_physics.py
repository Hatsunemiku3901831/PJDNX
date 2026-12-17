"""Offline-only, plaintext garment physics conversion; no guest execution."""

import json
import re
import struct
import zlib
from hashlib import sha256

from .common import INDEX, INDEX_HASH, NS, PRIVATE, STEAM, require, save

PINS = {
    "GUMITM500_ATAM_ATAMA_00__DIVSKN": (
        "9f33c43c5fb7741fe0694220fb30ada325b892388cf0d93635e2fbba318180fb",
        "da38c58977fd3060dc7588f008d2475f7fbc757c53326ae8708727e64b11053d",
    ),
    "GUMITM001_JOHA_OUTER_01__DIVSKN": (
        "3d6c621d48128f5fe496875f57cbe2fe9cca7f84e70eaa8f25851d1799c700f8",
        "54f3514da66730f77bfd52ff75447e0e7c647fe34b704b6e58eeff3c457bf261",
    ),
    "IAVITM750_JOHA_NECK_50__DIVSKN": (
        "08ab4e66825095301cd60562c3e56c11f9050c97e79a82c8a25df5739ab706d2",
        "be9d3bd787fa5a82b2a5149b6df1e33413992e50523404746273c117fabc54d4",
    ),
    "IAVITM500_ATAM_ATAMA_00__DIVSKN": (
        "5c6517f4ad0dd4fed7e66a47a29fb224859dc140aacf9739e91dd385ed878e82",
        "5faac035b962093eed324b962309fae8c5572875ce28c41808a7ec0984cc9690",
    ),
    "IAVITM001_JOHA_OUTER_01__DIVSKN": (
        "1f00dd1f4952e5fc81ca7944ace9b5c1418fe1cb87e250e622334032a50be4df",
        "f8b5e71a70a8756179460bd66a5d131b3e2935ee189509c4069db8170c252499",
    ),
    "MIKITM13686_ATAM_ATAMA_186__DIVSKN": (
        "41ba111b859e9981ffcdbf5ab9ab8b1688b088b5ba365ff197086489b4f0b016",
        "cd4ae654275679b98cb45335018a4bafc4b07a3e0a019cebe72d55eb63832814",
    ),
    "MIKITM9886_JOHA_OUTER_186__DIVSKN": (
        "70e69fa54571e41af03dbbaab4d69aff3dcf11ed54997e9700fad5eb1c65b44b",
        "904415257764e8e4a873242b6f33385f6f80ff6611f3da53ff6e10567a329f93",
    ),
}


def digest(b):
    return sha256(b).hexdigest()


def parse_plain_farc2(blob, uid):
    """Read only observed FARC v1 clear directory; reject every encryption flag."""
    require(len(blob) >= 32 and blob[:4] == b"FARC", "expected clear FARC")
    size, flags, pad, alignment, version, count, entrysize = struct.unpack_from(">7I", blob, 4)
    require(
        flags == 2 and pad == 0 and alignment == 16 and version == 1 and entrysize == 16,
        "unsupported or encrypted FARC header",
    )
    end = size + 8
    require(32 <= end <= len(blob) and 0 < count <= 10000, "invalid directory bounds")
    offset = 32
    result = []
    names = set()
    intervals = []
    for _ in range(count):
        nul = blob.find(b"\0", offset, end)
        require(nul > offset and nul + 17 <= end, "invalid member entry")
        name = blob[offset:nul].decode("ascii")
        require(
            re.fullmatch(re.escape(uid.lower()) + r"_[a-z0-9_]+\.opd", name) and name not in names,
            "unexpected or duplicate OPD member",
        )
        names.add(name)
        start, packed, unpacked, memberflags = struct.unpack_from(">4I", blob, nul + 1)
        offset = nul + 17
        require(memberflags in (0, 2), "unsupported or encrypted member")
        require(
            end <= start and 0 < packed <= len(blob) - start and 0 < unpacked <= 128 * 1024 * 1024,
            "bad member bounds",
        )
        data = blob[start : start + packed]
        intervals.append((start, start + packed))
        if memberflags == 2:
            require(data.startswith(b"\x1f\x8b"), "non-gzip compressed member")
            stream = zlib.decompressobj(31)
            try:
                value = stream.decompress(data, unpacked + 1)
            except zlib.error as e:
                raise ValueError("invalid gzip member") from e
            require(
                stream.eof
                and not stream.unused_data
                and not stream.unconsumed_tail
                and len(value) == unpacked,
                "gzip member mismatch",
            )
        else:
            require(packed == unpacked, "bad plain member length")
            value = data
        result.append(
            {
                "name": name,
                "flags": memberflags,
                "offset": start,
                "packed_size": packed,
                "unpacked_size": unpacked,
                "sha256": digest(value),
                "packed": data,
            }
        )
    require(offset == end, "unexpected directory tail")
    intervals.sort()
    require(all(a[1] <= b[0] for a, b in zip(intervals, intervals[1:])), "overlapping members")
    return result


def classic_farc(entries):
    """Wrap the original clear/gzip streams in standard classic FArC."""
    from .module_probe import farc

    size = 4 + sum(len(e["name"].encode("ascii")) + 1 + 12 for e in entries)
    pos = 8 + size
    out = bytearray(b"FArC" + struct.pack(">II", size, 16))
    payload = bytearray()
    for e in entries:
        aligned = (pos + 15) & ~15
        payload.extend(b"\x78" * (aligned - pos))
        pos = aligned
        out.extend(e["name"].encode("ascii") + b"\0")
        out.extend(
            struct.pack(">3I", pos, len(e["packed"]), e["unpacked_size"] if e["flags"] == 2 else 0)
        )
        payload.extend(e["packed"])
        pos += len(e["packed"])
    out.extend(payload)
    data = bytes(out)
    readback = farc(data, {e["name"] for e in entries})
    require(
        len(readback) == len(entries)
        and all(digest(readback[e["name"]]) == e["sha256"] for e in entries),
        "classic archive member mismatch",
    )
    return data


def validate_skin(data):
    keys = set()
    count = 0
    for line in data.splitlines():
        if not line.strip() or line.startswith(b"#"):
            continue
        key, sep, value = line.partition(b"=")
        require(
            sep and re.fullmatch(rb"[A-Za-z0-9_.]+", key) and re.fullmatch(rb"[-+A-Za-z0-9_.]+", value),
            "invalid skin parameter line",
        )
        require(key not in keys, "duplicate skin parameter")
        keys.add(key)
        count += 1
    require(count > 0, "empty skin parameters")
    return count


PATHS = {
    uid: (
        "rom_switch/rom/skin_param/ext_skp_" + uid.lower() + ".txt",
        "rom_switch/rom/osage_play_data/" + uid.lower() + ".farc",
    )
    for uid in PINS
}


def prepare(objects=None):
    """Validate the UID pairs against the same in-memory models used by the packer."""
    from .eden import checked_file
    from .module_objects import _model, merge_objects
    from .module_probe import farc

    indexraw = INDEX.read_bytes()
    require(digest(indexraw) == INDEX_HASH, "JP index changed")
    index = json.loads(indexraw)["files"]
    names = {f["path"].lower() for f in index}
    assets, proof = objects if objects is not None else merge_objects()
    uids = proof["item_uids"]
    require(len(uids) == 12 and set(PINS) <= set(uids), "UID evidence changed")
    root = STEAM / "EdenProject_Module/rom"
    output = {}
    details = []
    for uid, (skin_hash, archive_hash) in PINS.items():
        setname = uid.split("_", 1)[0]
        models = [a for a, d in proof["archives"].items() if d["set"] == setname]
        require(len(models) == 1, "missing object archive")
        model_name = models[0].removesuffix(".farc") + "_obj.bin"
        model_archive = assets["rom_switch/rom/objset/" + models[0]]
        member = farc(model_archive, {model_name}).get(model_name)
        require(member is not None, "missing model member")
        meshes, _ = _model(member)
        require(any(name.upper() == uid for _, name in meshes), "UID not present in actual model")
        skinpath, arcpath = PATHS[uid]
        skinname = skinpath.rsplit("/", 1)[1]
        arcname = arcpath.rsplit("/", 1)[1]
        raw = checked_file(root, "osage_play_data/" + arcname).read_bytes()
        skin = checked_file(root, "skin_param/" + skinname).read_bytes()
        require(digest(raw) == archive_hash and digest(skin) == skin_hash, "source physics changed")
        count = validate_skin(skin)
        entries = parse_plain_farc2(raw, uid)
        packed = classic_farc(entries)
        for kind, basename in [("skin_param", skinname), ("osage_play_data", arcname)]:
            require(
                not any(p.endswith("/" + kind + "/" + basename) for p in names),
                "JP indexed path collision",
            )
            layers = ("rom", "rom_switch/rom", "rom_ps4/rom", "rom_ps4_patch/rom", "rom_ps4_dlc/rom")
            physical = [NS / "game/romfs" / layer / kind / basename for layer in layers]
            physical.extend((NS / "dlc").glob("*/romfs/rom_switch_dlc/*/rom/" + kind + "/" + basename))
            require(not any(p.exists() for p in physical), "JP physical path collision")
        output[skinpath] = skin
        output[arcpath] = packed
        details.append(
            {
                "uid": uid,
                "model_archive": models[0],
                "model_archive_sha256": digest(model_archive),
                "skin_output_path": skinpath,
                "archive_output_path": arcpath,
                "skin_sha256": skin_hash,
                "skin_entries": count,
                "input_archive_sha256": archive_hash,
                "output_archive_sha256": digest(packed),
                "members": [{k: v for k, v in e.items() if k != "packed"} for e in entries],
            }
        )
    return output, {
        "pairs": details,
        "pair_count": len(details),
        "jp_index_sha256": INDEX_HASH,
        "scope": "proposed explicit Switch paths only; native loading and animation semantics unverified",
    }


if __name__ == "__main__":
    files, report = prepare()
    save(PRIVATE / "garment-physics/report.json", report)
    print(
        "pairs",
        len(report["pairs"]),
        "outputs",
        len(files),
        "members",
        sum(len(p["members"]) for p in report["pairs"]),
    )

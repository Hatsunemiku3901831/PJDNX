"""Read-only normal-mode DSC scene projection. No chart or catalog is published."""

import re
import struct
from collections import Counter
from hashlib import sha256

from .common import NS, PRIVATE, STEAM, check_plain, require, save
from .lyrics import _metadata
from .score_hooks import BUILD, MAIN_SHA
from .songs.dsc import _ARGC, inspect_dsc

PACKS = ("EdenEditPVPack", "EdenMasochistEditPack", "EdenF2ndPack", "EdenXPack")

# The protected stream always includes control, audio, lyrics and all TIME words.
# Scenes are candidates for visual substitution only in an isolated simulation.
KEEP = {
    0: "END",
    1: "TIME",
    6: "TARGET",
    24: "LYRIC",
    25: "MUSIC_PLAY",
    26: "MODE_SELECT",
    28: "BAR_TIME_SET",
    32: "PV_END",
    58: "TARGET_FLYING_TIME",
    65: "PV_BRANCH_MODE",
    73: "SE_EFFECT",
    83: "PV_END_FADEOUT",
}
SCENE = {
    2: "MIKU_MOVE",
    3: "MIKU_ROT",
    4: "MIKU_DISP",
    5: "MIKU_SHADOW",
    7: "SET_MOTION",
    8: "SET_PLAYDATA",
    13: "DATA_CAMERA",
    14: "CHANGE_FIELD",
    19: "MOUTH_ANIM",
    20: "HAND_ANIM",
    22: "EXPRESSION",
    29: "SHADOWHEIGHT",
    37: "SET_CHARA",
    39: "EDIT_SHADOW",
    42: "EDIT_ITEM",
    43: "EDIT_EFFECT",
    44: "EDIT_DISP",
    48: "EDIT_BLUSH",
    49: "NEAR_CLIP",
    52: "SCENE_FADE",
    57: "PARTS_DISP",
    59: "CHARA_SIZE",
    61: "ITEM_ANIM",
    64: "EDIT_MOT_SMOOTH_LEN",
    66: "DATA_CAMERA_START",
    69: "WIND",
    70: "OSAGE_STEP",
    71: "OSAGE_MV_CCL",
    72: "CHARA_COLOR",
    74: "EDIT_MOVE_XYZ",
    75: "EDIT_EYELID_ANIM",
    76: "EDIT_INSTRUMENT_ITEM",
    78: "EDIT_EXPRESSION",
    79: "EDIT_EYE_ANIM",
    80: "EDIT_MOUTH_ANIM",
    81: "EDIT_CAMERA",
    88: "LIGHT_POS",
    89: "FACE_TYPE",
    91: "EDIT_MOTION_F",
    92: "FOG",
    93: "BLOOM",
    95: "DOF",
    100: "SHIMMER",
}
REVIEW = {67: "MOVIE_PLAY", 68: "MOVIE_DISP", 106: "PSE"}
NAMES = KEEP | SCENE | REVIEW


def _handlers():
    """Read actual JP relative dispatch table, independently of Ghidra case labels."""
    data = (NS / "code/updated/exefs/main").read_bytes()
    require(
        sha256(data).hexdigest() == MAIN_SHA and data[64:96].hex() == BUILD,
        "unexpected main SHA-256/build ID",
    )
    text, text_rva, text_size = struct.unpack_from("<3I", data, 0x10)
    ro, ro_rva, _ = struct.unpack_from("<3I", data, 0x20)
    require(data[:4] == b"NSO0" and not data[12] & 3 and text_rva == 0, "expected JP plain sections")
    require(data[text + 0x183EC0 : text + 0x183EC4] == bytes.fromhex("20011fd6"), "wrong dispatch")
    table = 0xB027E0
    offsets = struct.unpack_from("<107i", data, ro + table - ro_rva)
    result = {}
    for op, name in sorted(NAMES.items()):
        address = table + offsets[op]
        require(0 <= address < text_size and address % 4 == 0, f"bad handler {op}")
        result[op] = {
            "name": name,
            "rva": hex(address),
            "word": data[text + address : text + address + 4].hex(),
            "arguments_ft": _ARGC[op],
            "policy": "keep" if op in KEEP else "scene-hypothesis" if op in SCENE else "hold",
        }
    return result


def _events(data):
    # Called only after inspect_dsc has validated the entire file and END.
    tick = 0
    pos = 4
    while pos < len(data):
        op = struct.unpack_from("<I", data, pos)[0]
        size = 4 * (1 + _ARGC[op])
        if op == 1:
            tick = struct.unpack_from("<i", data, pos + 4)[0]
        yield pos, tick, op, data[pos : pos + size]
        pos += size


def _trace(data):
    """Byte stream plus original TIME and adjacency of each TARGET."""
    trace = []
    previous = None
    for _, tick, op, payload in _events(data):
        if op in KEEP:
            trace.append(struct.pack("<i?", tick, op == 6 and previous == 6) + payload)
        previous = op
    return trace


def dry_run(data: bytes, *, source="<scene>", declared_format=None):
    """Return diagnostics and digests only. An unresolved instruction blocks projection."""
    return _projection(data, source=source, declared_format=declared_format)[1]


def _projection(data: bytes, *, source, declared_format):
    original = inspect_dsc(data, declared_format, source=source)
    report = {
        "source_sha256": sha256(data).hexdigest(),
        "info": original,
        "status": "hold",
        "issues": [],
        "first_offsets": {},
        "protected_events": {},
    }
    issues = report["issues"]
    protected = Counter()
    hypothetical = bytearray(data[:4])
    initialized = False
    blocked = set()
    for pos, tick, op, payload in _events(data):
        report["first_offsets"].setdefault(op, pos)
        if op in KEEP:
            protected[op] += 1
            hypothetical.extend(payload)
            if op == 1 and not initialized:
                # Match the existing movie-only template, without inserting a TIME.
                initialized = True
                hypothetical.extend(struct.pack("<5i", 14, 1, 4, 0, 0))
            if op == 25:
                hypothetical.extend(struct.pack("<4i", 67, 1, 68, 1))
            if op == 65 and op not in blocked and struct.unpack_from("<i", payload, 4)[0] != 0:
                issues.append(f"+{pos:#x}: active success/failure branch")
                blocked.add(op)
            if op == 73 and op not in blocked:
                issues.append(f"+{pos:#x}: SE_EFFECT requires the original sound bank")
                blocked.add(op)
            if not initialized and op in (6, 25) and op not in blocked:
                issues.append(f"+{pos:#x}: gameplay before first TIME")
                blocked.add(op)
        elif op not in SCENE and op not in blocked:
            issues.append(f"+{pos:#x}: {REVIEW.get(op, f'unclassified opcode {op}')}")
            blocked.add(op)
    report["protected_events"] = dict(protected)
    if issues:
        return None, report

    candidate = bytes(hypothetical)
    after = inspect_dsc(candidate, declared_format, source=source, movie_only=True)
    before = _trace(data)
    trace = _trace(candidate)
    if before != trace:
        issues.append("changed protected command, timestamp, order or consecutive TARGET run")
        return None, report
    report.update(
        protected_sha256=sha256(b"".join(before)).hexdigest(),
        simulated_sha256=sha256(candidate).hexdigest(),
        simulated_bytes=len(candidate),
        movie_review=after["review"],
        time_and_commands_equal=True,
    )
    if any(op in protected for op in (26, 28, 65, 83)):
        issues.append("preserved non-movie mode/tempo/branch/end controls need separate validation")
    mismatch = "script_format 0x15122517 differs from header 0x14050921"
    issues.extend(reason for reason in after["review"] if not reason.endswith(mismatch))
    if not issues:
        report["status"] = "chart-dry-run"
    return (candidate if not issues else None), report


def _asset(root, name):
    require(
        re.fullmatch(r"rom/(?:script|sound/song|2d)/[A-Za-z0-9_.-]+", name)
        and name.split("/")[-1] not in (".", ".."),
        f"unexpected asset reference {name}",
    )
    node = root
    for part in name.split("/"):
        node = node / part
        if not node.exists():
            return None
        check_plain(node)
    return node if node.is_file() else None


def inspect_song(root, data, pv, external):
    table, _, active = _metadata(data, pv)
    pairs = re.findall(rf"(?m)^pv_{pv:03d}\.([^=\r\n]+)=([^\r\n]*)", data.decode("utf-8-sig"))
    fields = dict(pairs)
    reasons = []
    if len(fields) != len(pairs):
        reasons.append("duplicate database keys require review")
    if pv in external:
        reasons.append("same-PV lyrics.txt precedence unknown")
    charts = {}
    if not active:
        reasons.append("no active difficulty")
    for name in active:
        stems = [
            key[: -len("script_file_name")]
            for key, value in pairs
            if key.endswith(".script_file_name") and value == name
        ]
        if len(stems) != 1:
            reasons.append(f"ambiguous script reference {name}")
            continue
        path = _asset(root, name)
        if not path:
            reasons.append(f"missing active chart {name}")
            continue
        raw = path.read_bytes()
        try:
            declared = int(fields[stems[0] + "script_format"], 16)
            report = dry_run(raw, source=name, declared_format=declared)
        except (KeyError, ValueError) as exc:
            report = {
                "status": "invalid",
                "issues": [str(exc)],
                "source_sha256": sha256(raw).hexdigest(),
            }
        charts[name] = report
        for idx in report.get("info", {}).get("lyric_ids", []):
            if (
                idx not in table
                or "lyric" not in table[idx]
                or idx > 149
                or len(table[idx]["lyric"]) > 75
            ):
                reasons.append(f"original JP lyric requires review {idx}")
    audio = [value for key, value in pairs if key == "song_file_name" or key.endswith(".song_file_name")]
    if "song_file_name" not in fields:
        reasons.append("missing audio declaration")
    assets = {}
    for name in [*audio, f"rom/2d/spr_sel_pv{pv:03d}.farc"]:
        file = _asset(root, name)
        assets[name] = file.stat().st_size if file else None
        if not assets[name]:
            reasons.append(f"missing local asset {name}")
    if len(audio) > 1:
        reasons.append("alternate audio requires separate validation")
    if any(k.startswith(("effect_se_", "pvbranch_", "mdata.")) for k in fields):
        reasons.append("original sound effects, branch metadata or mdata")
    if any(item["status"] != "chart-dry-run" for item in charts.values()):
        reasons.append("unverified active chart")
    return {
        "pack": root.name,
        "pv": pv,
        "active": active,
        "charts": charts,
        "status": "hold" if reasons else "candidate-for-metadata-review",
        "issues": sorted(set(reasons)),
        "assets": assets,
        "field_groups": Counter(k.split(".")[0] for k, _ in pairs),
        "edit": fields.get("edit"),
        "performers": fields.get("performer.num"),
    }


def run():
    handlers = _handlers()
    rows, sources = [], {}
    for pack in PACKS:
        root = STEAM / pack
        db = root / "rom/mod_pv_db.txt"
        for node in (root, db.parent, db):
            check_plain(node)
        data = db.read_bytes()
        sources[pack] = sha256(data).hexdigest()
        external = set()
        lyrics = db.with_name("lyrics.txt")
        if lyrics.exists():
            check_plain(lyrics)
            external = {int(v) for v in re.findall(rb"(?m)^pv_(\d+)\.", lyrics.read_bytes())}
        for pv in sorted(
            {int(v) for v in re.findall(rb"(?m)^pv_(\d+)\.", data.removeprefix(b"\xef\xbb\xbf"))}
        ):
            rows.append(inspect_song(root, data, pv, external))
    charts = [item for row in rows for item in row["charts"].values()]
    summary = {
        "songs": len(rows),
        "declared_active": sum(len(r["active"]) for r in rows),
        "charts": Counter(item["status"] for item in charts),
        "projection_equal": sum(bool(c.get("time_and_commands_equal")) for c in charts),
        "candidates": [r["pv"] for r in rows if r["status"] != "hold"],
        "opcodes_seen": sorted(
            {op for item in charts for op in item.get("info", {}).get("opcodes", {})}
        ),
    }
    save(
        PRIVATE / "scenes/report.json",
        {
            "main_sha256": MAIN_SHA,
            "build_id": BUILD,
            "source_sha256": sources,
            "handlers": handlers,
            "summary": summary,
            "songs": rows,
            "status": "dry-run-only",
        },
    )
    print(summary)


if __name__ == "__main__":
    run()

"""Fixed-source Edit PV to silent cover test. No media generation or selection writes."""

import re
import struct
from collections import Counter
from hashlib import sha256

from .common import PRIVATE, STEAM, canonical, check_plain, digest, require, save
from .lyrics import _metadata
from .scene_probe import MAIN_SHA, SCENE, _asset, _events, _handlers, _projection
from .songs import extract_song
from .songs.catalog import _parse

EDIT = "EdenEditPVPack"
HARD = "EdenMasochistEditPack"
# SHA-256 of canonical sorted {logical path: file hash}, including the whole source database.
PINS = {
    (EDIT, 1216): "8e772218aad790ac6286a7063cff0b64d60519547b7ee0e480c3f8cf63549a6a",
    (EDIT, 1228): "8d6fac5f349f3b8a2d1a9cdbaaf9c99c36932739561d7ccba5c420cc98739f78",
    (EDIT, 1245): "1d50c6d2ef762db2ea95cfb59a27d5a90426769750a2c8a08e121094869df7b0",
    (EDIT, 1556): "b403f4d19e9348d6e5760402ef993b4a4db57006f4ba3b4195e2024c1063b5f6",
    (HARD, 1201): "6ce3db8578d6dff4bf5f68e77468a5661967491fa5e18cc9b15e7fd4d2fd2bf2",
    (HARD, 1204): "af275f4469cd88bff68881aabb511795df43dbd9be265ba29ac2e1ea293279d2",
}
EFFECT_091 = "b71d10bcaf8d6e58c14204dcb3ba0192c0fb221c8457f9c3c70359d79b8b381d"
COVER = {"motion.01": "CMN_POSE_DEFAULT_T", "movie_pv_type": "ONLY", "movie_surface": "FRONT"}


class UnverifiedEffect(ValueError):
    """A known candidate with incomplete source evidence. Never emit its fragment."""


def project_song(pack: str, pv: int) -> tuple[bytes, dict[str, bytes], dict]:
    """Return source-numbered PV bytes, complete active DSC mapping and private evidence."""
    require((pack, pv) in PINS, f"unreviewed Edit song {pack}/{pv}")
    _handlers()  # verify the JP main and the native dispatch before applying this policy
    records, lines, active, raw, hashes = _source(pack, pv)
    song = records[pv]
    effects = _effects(pv, song, raw)
    database, ledger = _movie_fields(pv, song, lines)
    checked, refs = extract_song(database, pv, pv, source=pack)
    require(checked == database, f"{pack}/{pv}: extractor changed the projected record")
    movie = f"rom/movie/pv_{pv}.mp4"
    require(
        set(refs) == {*active, song["song_file_name"], movie},
        f"{pack}/{pv}: unresolved reference in cover experiment",
    )
    charts, proofs = {}, {}
    for path in active:
        output, audit = _chart(raw[path], path, song, effects)
        charts[path] = output
        proofs[path] = audit
    return (
        database,
        charts,
        {
            "status": "static-cover-experiment-only",
            "pack": pack,
            "pv": pv,
            "main_sha256": MAIN_SHA,
            "source_sha256": hashes,
            "source_pin": PINS[pack, pv],
            "projected_db_sha256": sha256(database).hexdigest(),
            "fields": ledger,
            "effects": effects,
            "charts": proofs,
            "references": refs,
            "missing_generated_media": movie,
        },
    )


def _source(pack, pv):
    root = STEAM / pack
    check_plain(root)
    db = root / "rom/mod_pv_db.txt"
    check_plain(db.parent)
    check_plain(db)
    data = db.read_bytes()
    records, lines = _parse(data, pack, only=pv)
    _, _, active = _metadata(data, pv)
    names = [
        *active,
        records[pv]["song_file_name"],
        f"rom/2d/spr_sel_pv{pv}.farc",
        "rom/2d/spr_sel_pvtmb.farc",
    ]
    if pv == 1216:
        names.extend(["rom/2d/aet_gam_pv1216.bin", "rom/2d/spr_gam_pv1216.farc"])
    hashes = {"rom/mod_pv_db.txt": sha256(data).hexdigest()}
    raw = {}
    for name in names:
        path = _asset(root, name)
        require(path, f"{pack}: missing {name}")
        if name.endswith((".dsc", ".bin")):
            raw[name] = path.read_bytes()
            hashes[name] = sha256(raw[name]).hexdigest()
        else:
            hashes[name] = digest(path)
    require(
        sha256(canonical(hashes)).hexdigest() == PINS[pack, pv],
        f"{pack}/{pv}: source set or digest differs",
    )
    other = root / "rom/lyrics.txt"
    if other.exists():
        check_plain(other)
        require(
            not re.search(
                rb"(?m)^pv_" + str(pv).encode() + rb"\.",
                other.read_bytes().removeprefix(b"\xef\xbb\xbf"),
            ),
            f"{pack}/{pv}: lyrics.txt also supplies this PV",
        )
    return records, lines, active, raw, hashes


def _silent_scene(data):
    """Only the reviewed single-scene classic little-endian AET layout."""
    require(len(data) >= 72, "short AET scene list")
    start, terminator = struct.unpack_from("<II", data)
    require(
        start in (16, 3104) and terminator == 0 and start + 56 <= len(data),
        "unrecognized AET scene list",
    )
    name = struct.unpack_from("<I", data, start)[0]
    require(data[name : name + 5] == b"MAIN\0", "unexpected AET scene")
    width, height = struct.unpack_from("<II", data, start + 20)
    count = struct.unpack_from("<I", data, start + 48)[0]
    require(count == 0, f"AET contains {count} audio records")
    return {
        "scene": "MAIN",
        "dimensions": [width, height],
        "audio_count": count,
        "sha256": sha256(data).hexdigest(),
    }


def _effects(pv, song, raw):
    effects = {int(k.split(".")[1]): v for k, v in song.items() if k.startswith("edit_effect.")}
    if pv == 1216:
        require(not effects, "PV1216 has unexpected Edit effects")
        return {"aet_gam_pv1216.bin": _silent_scene(raw["rom/2d/aet_gam_pv1216.bin"])}
    if pv != 1201:
        missing = sorted(
            {
                v
                for v in effects.values()
                if not (STEAM / "EdenProject_Core/rom/2d" / f"aet_gam_eff{v}.bin").is_file()
            }
        )
        raise UnverifiedEffect(
            f"PV{pv}: unverified opcode 43 audio dependencies, "
            f"missing Core AET candidates {missing}; no projection"
        )
    require(effects == {0: "091"}, "PV1201 unexpected Edit effect map")
    path = STEAM / "EdenProject_Core/rom/2d/aet_gam_eff091.bin"
    check_plain(path)
    data = path.read_bytes()
    require(sha256(data).hexdigest() == EFFECT_091, "unverified Core effect 091")
    return {"aet_gam_eff091.bin": _silent_scene(data)}


def _movie_fields(pv, song, lines):
    require(song.get("edit") == "2" and song.get("edit_chara_scale") == "1", "unknown Edit profile")
    cast = [song[f"performer.{n}.type"] for n in range(int(song["performer.num"]))]
    expected = ["VOCAL", "VOCAL", "PSEUDO_SAME"] if pv == 1216 else ["VOCAL"]
    require(cast == expected, "unreviewed performer roles")
    result, ledger = {}, []
    for _, key, value, _, line in lines:
        out, note = value, "keep exact original value"
        if key in ("edit", "edit_chara_scale"):
            out, note = None, "Edit scene selector or model scale replaced by movie-only"
        elif re.fullmatch(r"field\.(length|[0-9]+\.(aet_front(_low)?|spr_set_back|stage))", key):
            out, note = None, "source stage or AET backdrop is absent from the cover test"
        elif key == "disp2d.set_name":
            out, note = None, "PV-specific AET display set replaced by the still"
        elif re.fullmatch(r"motion([23]P)?\.[0-9]+", key):
            out, note = None, "replace Edit motion tracks with the movie template pose"
        elif re.fullmatch(r"hand_item\.[0-9]+", key):
            out, note = None, "source actor prop has no display in movie-only"
        elif key.startswith("edit_effect."):
            out, note = None, "reviewed silent Edit effect, see effects evidence"
        elif key == "performer.num":
            out, note = str(cast.count("VOCAL")), "keep all original VOCAL roles"
        elif match := re.fullmatch(r"performer\.([0-9]+)\.(.+)", key):
            role, field = cast[int(match[1])], match[2]
            if role == "PSEUDO_SAME":
                out, note = None, "visual duplicate of performer 1, no separate vocal track"
            elif field == "pv_costume":
                out, note = "1", "movie template costume, no external module reference"
            elif field in ("fixed", "costume", "size"):
                out, note = None, "remove fixed visual costume and size"
            else:
                require(field in ("type", "chara"), f"unreviewed actor field {key}")
        if out is not None:
            result[key] = out
        action = "keep" if out == value else "omit-visual" if out is None else "replace-visual"
        ledger.append(
            {
                "source_line": line,
                "key": key,
                "action": action,
                "reason": note,
                "value_sha256": sha256(value.encode()).hexdigest(),
                "replacement": out if action == "replace-visual" else None,
            }
        )
    for key, value in {**COVER, "movie_file_name": f"rom/movie/pv_{pv}.mp4"}.items():
        require(key not in result, f"movie field conflict {key}")
        result[key] = value
        ledger.append(
            {
                "source_line": None,
                "key": key,
                "action": "add-visual",
                "reason": "still cover movie template",
                "replacement": value,
            }
        )
    return b"".join(f"pv_{pv}.{k}={v}\n".encode() for k, v in sorted(result.items())), ledger


def _chart(data, name, song, effects):
    stem = next(
        k.removesuffix("script_file_name")
        for k, value in song.items()
        if k.endswith(".script_file_name") and value == name
    )
    declared = int(song[stem + "script_format"], 16)
    output, proof = _projection(data, source=name, declared_format=declared)
    require(output is not None, f"{name}: {proof['issues']}")
    changes = Counter()
    for offset, _, op, words in _events(data):
        if op == 43:
            require(
                "aet_gam_eff091.bin" in effects and struct.unpack_from("<i", words, 4)[0] == 0,
                f"{name} +{offset:#x}: unresolved Edit effect",
            )
        if op in SCENE:
            changes[SCENE[op]] += 1
    proof["omitted_scene_commands"] = dict(changes)
    proof["added_scene_commands"] = {
        "first_time": [[14, 1], [4, 0, 0]],
        "music_play": [[67, 1], [68, 1]],
    }
    return output, proof


def run():
    results = []
    for pack, pv in PINS:
        try:
            _, _, proof = project_song(pack, pv)
        except UnverifiedEffect as exc:
            proof = {"pack": pack, "pv": pv, "status": "blocked", "reason": str(exc)}
        results.append(proof)
        print(pack, pv, proof["status"], proof.get("reason", ""))
    save(PRIVATE / "scenes/export/report.json", results)


if __name__ == "__main__":
    run()

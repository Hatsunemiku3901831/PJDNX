"""Verify the copied project in place using only Python and the included files.

Run from the extracted PJDIOS directory with Python 3.12 -E -B -S -m pjdios.copied_check.
This is a read-only semantic check. verify.py handles the checksums of the complete copy.
"""

import hashlib
import runpy

from .binding import bind_roster, binding_text, catalog_header, observers, score_policy
from .check_catalog import check_chart_rows, check_menu
from .common import DLC, INDEX, INDEX_HASH, NX, PIN, PRIVATE, TITLE, digest, read, require
from .core_audio import ready, with_voice_rows
from .fixed import BUILD, MOD, fingerprint, validate_output
from .module_assets import verify_product
from .module_ids import MOVIE_ACTORS, bind_movie_actor
from .songs import extract_song, inspect_dsc
from .songs.catalog import DATABASE, LIST, _extend, _parse
from .songs.pvlist import append_list, unpack_list
from .verify_outputs import verify_objects, verify_shaders

PRODUCT = BUILD / "ensemble/MOD"
IMAGES = PRIVATE / "nx/images"
IMAGE = "extract/v524288/RomFS.img"
READER_SHA = "a258d7fc0608fd77a5d171011f955b88e416b616ebcf009cd6bb3ee50b7e0e09"


def main():
    game = read_original_tables()
    verify_objects(check_originals=False, revision=PIN)
    shader = verify_shaders(revision=PIN)
    final = read(MOD / "reports/ensemble-readback.json")
    manifest = validate_output(PRODUCT, final["manifest"])
    rows = read(PRODUCT / "catalog/songs.json")
    selected = {s["slot"] for s in rows}
    menu = (PRODUCT / "romfs" / LIST).read_bytes()
    gm, old = check_menu(game[LIST], menu, selected)
    fragments = [
        song_fragment(pack, song, gm[song["slot"]])
        for pack, song in zip(manifest["packs"], rows, strict=True)
    ]
    fields = _parse(b"".join(fragments), "reconstructed songs")[0]
    # The archive bytes are checked by verify.py. Compare the member here because gzip
    # encoders may use different headers for an identical reconstructed GM record set.
    require(unpack_list(append_list(game[LIST], fields)) == unpack_list(menu), "GM regeneration differs")
    verify_product(PRODUCT / "romfs", fields, manifest)
    voices = read(ready(True) / "voices.json")
    require(fingerprint(voices) == manifest["coreAudio"]["voices"], "unbound Core pack")
    joined, added = with_voice_rows(_extend(game[DATABASE], fragments), voices, True)
    require(
        joined == (PRODUCT / "romfs" / DATABASE).read_bytes() and len(added) == final["newFields"],
        "PV table regeneration differs",
    )
    check_binding(rows, game[LIST], manifest, final)
    charts = sum(len(r["charts"]) for r in rows)
    print(
        f"PASS copied project: GM {old} + {len(rows)} = {len(rows) + old}, {charts} DSC, "
        f"{len(added)} Core fields, {len(DLC)} DLC, {shader['spirv_validated']} shaders, "
        "three ARM64 objects and the joint score/lyric binding"
    )


def check_binding(rows, original_menu, manifest, final):
    folder = PRIVATE / "binding/data"
    session = read(folder / "session.json")
    report = read(MOD / "reports/modules-readback.json")
    require(report["manifest"] == final["parent"], "changed song report")
    base, extra = bind_roster(rows, report, original_menu)
    gates, page, idx, obj = observers()
    policy = score_policy(read(PRODUCT / "rules/active.json"))
    restored = binding_text(base, gates, page, idx)
    header = catalog_header(final["manifest"], obj, policy, extra)
    require(
        session["manifest"] == final["manifest"]
        and session["base"] == len(base)
        and session["extra"] == len(extra)
        and session["scoreRules"] == policy
        and session["productRules"] == manifest["rules"]
        and session["object"] == obj
        and session["observers"] == len(gates)
        and session["generated"] == digest(folder / "bound.inc")
        and session["catalogHeader"] == digest(folder / "pjd_eden_catalog.h")
        and header == (folder / "pjd_eden_catalog.h").read_text("ascii")
        and restored == (folder / "bound.inc").read_text("ascii"),
        "observer data does not match product",
    )
    upgrade = read(PRIVATE / "upgrade/latest.json")
    inputs = upgrade["inputs"]
    require(
        inputs["new_manifest"] == final["manifest"]
        and inputs["new_session"] == digest(folder / "session.json")
        and inputs["new_catalog"] == digest(PRODUCT / "catalog/songs.json")
        and inputs["rules"] == policy
        and inputs["old_count"] == upgrade["old_rows_byte_identical"]
        and inputs["new_count"] == upgrade["final_rows"] == len(extra),
        "upgrade proof belongs to a different session",
    )


def read_original_tables():
    reader = NX / "dm/tools/romfs_image.py"
    require(
        digest(reader) == READER_SHA and digest(INDEX) == INDEX_HASH, "wrong NXNative reader or JP index"
    )
    read_index = runpy.run_path(str(reader))["read_index"]
    known = {r["path"]: r for r in read(INDEX)["files"]}
    paths = {IMAGE: "game/romfs/"}
    for name in DLC:
        slot = int(name, 16) - int(TITLE, 16) - 4096
        paths[f"aoc/{slot}.img"] = f"dlc/{name}/romfs/"
    tables = {}
    for path, prefix in paths.items():
        image = IMAGES / path
        directory = read_index(image)
        actual = {name: length for name, (folder, _, length) in directory.items() if not folder}
        expected = {k[len(prefix) :]: v["bytes"] for k, v in known.items() if k.startswith(prefix)}
        require(actual == expected, f"{path}: wrong index contents")
        if path == IMAGE:
            with image.open("rb") as f:
                for name in (LIST, DATABASE):
                    _, start, length = directory[name]
                    f.seek(start)
                    data = f.read(length)
                    require(
                        hashlib.sha256(data).hexdigest() == known[prefix + name]["sha256"],
                        f"wrong {name}",
                    )
                    tables[name] = data
    return tables


def song_fragment(pack, song, gm):
    path = MOD / "ready/songs" / pack["id"]
    docs = {k: read(path / k) for k in ("pack.json", "songs.json", "files.json")}
    require(fingerprint(docs) == pack["lock"], f"changed selection {pack['id']}")
    (item,) = docs["songs.json"]
    original = item["original"]
    db = item["resources"]["db"]
    require(
        digest(path / db) == docs["files.json"][db]["sha256"], f"PV{original}: source record changed"
    )
    slot = song["slot"]
    fragment, refs = extract_song((path / db).read_bytes(), original, slot, source=pack["id"])
    require(
        {"rom_switch/" + v for v in refs.values()} == set(song["resources"].values()),
        f"PV{original}: resource mapping changed",
    )
    if slot in MOVIE_ACTORS:
        fragment = bind_movie_actor(fragment, song)
    fields = _parse(fragment, pack["id"])[0][slot]
    check_chart_rows(fields, gm, song)
    for name, chart in song["charts"].items():
        b = (PRODUCT / "romfs" / song["resources"][name]).read_bytes()
        decoded = inspect_dsc(b, reviewed_time=original in (1125, 1219))
        require(
            hashlib.sha256(b).hexdigest() == chart["revision"]
            and all(
                decoded[k] == chart[k]
                for k in ("header", "music_ticks", "movie_ticks", "end_ticks", "targets")
            ),
            f"PV{original}: changed chart timing or notes",
        )
    return fragment


if __name__ == "__main__":
    main()

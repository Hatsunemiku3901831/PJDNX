"""A1 fixed combinations. This module imports no converter or Steam directory scanner."""

import argparse
import hashlib
import re
import shutil
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from . import features, xpack
from .adaptations import BY_PACK
from .common import (
    DLC,
    INDEX,
    INDEX_HASH,
    ROMFS as ROM, AOC, source,
    PRIVATE,
    PROFILE,
    TITLE,
    VERSION,
    canonical,
    check_plain,
    digest,
    inventory,
    read,
    require,
    save,
    stage,
)
from .geometry import GEOMETRY, NOTICE, REVISIONS
from .module_ids import (
    MODULE,
    MOVIE_ACTORS,
    MOVIE_COSTUME,
    NEW_FILES,
    PILOT_KEYS,
    PREVIEWS,
    SPR,
    TRIO_LOCK,
    bind_movie_actor,
)
from .reviewed import CONTROLS, HEADER, MODE, POLICY, REWIND
from .songs import extract_song, inspect_dsc, merge_catalog, reserved_ids
from .songs.catalog import _parse, alternate_files, disabled_script

MOD = PRIVATE / "MOD"
BUILD = PRIVATE / "products"
TARGET = {"title": TITLE, "version": VERSION}
ID = re.compile(r"[a-z][a-z0-9_-]{0,62}")
SHA = re.compile("[0-9a-f]{64}")
ALLOWED = {
    "charts": (".dsc", 2**21),
    "audio": (".ogg", 2**26),
    "movie": (".mp4", 2**28),
    "art": (".farc", 2**24),
    "database": (".txt", 2**21),
}
CAPABILITIES = ["normal-dsc", "single-vorbis", "h264-cover-test"]
LONG_LYRIC = features.HOOKS["lyricHook"]
LAB = "static-cover-extended-test"
RULES = {
    **features.PLAY,
    "testBackground": "static-cover",
    "scoreHook": False,
}
MISMATCH = "script_format 0x15122517 differs from header 0x14050921"


def fingerprint(data):
    return hashlib.sha256(canonical(data)).hexdigest()


def record(file):
    return {"bytes": file.stat().st_size, "sha256": digest(file)}


def payload_files(folder):
    return {name: record(folder / name) for name in sorted(inventory(folder)) if name != "manifest.json"}


def validate_output(root, expected=None):
    """Check the entire staged set. Only a previously pinned manifest may authorize signing."""
    check_plain(root / "manifest.json")
    if expected:
        require(digest(root / "manifest.json") == expected, "manifest changed since build")
    doc = read(root / "manifest.json")
    require(
        doc["format"] == "a1-fixed/1"
        and doc["target"] == TARGET
        and doc["dlc"] == list(DLC)
        and doc["base"] == INDEX_HASH,
        "target mismatch",
    )
    require(doc["profile"] == digest(PROFILE / "game.tsv"), "stale game profile")
    require(doc["files"] == payload_files(root), "payload changed, missing or extra file")
    require(doc["rules"] == fingerprint(read(root / "rules/active.json")), "rules changed")
    catalog = read(root / "catalog/songs.json")
    require(
        len(catalog) == len(doc["packs"]) and len({c["slot"] for c in catalog}) == len(catalog),
        "catalog size or slot conflict",
    )
    accepted = {"rules/active.json", "catalog/songs.json"}
    jp_overlay = doc.get("extension", {}).get("base") == "jp"
    if catalog or jp_overlay:
        accepted.update(
            {
                "romfs/rom_switch/rom/pv_db.txt",
                "romfs/rom_ps4/rom/gm_pv_list_tbl.farc",
                "romfs/rom_switch/rom/2d/spr_db.bin",
                "romfs/rom_switch/rom/2d/spr_sel_pvtmb.farc",
            }
        )
    for pack, c in zip(doc["packs"], catalog, strict=True):
        slot = c["slot"]
        require(
            pack["slot"] == slot and c["key"].startswith(pack["id"] + "/pv-") and 0 < slot < 1000,
            "pack identity mismatch",
        )
        accepted.add(f"romfs/rom_switch/rom/2d/spr_sel_pv{slot:03d}.farc")
        for path in c["resources"].values():
            require(
                re.fullmatch(
                    r"rom_switch/rom/(?:sound/song|movie|script)/pv_"
                    + f"{slot:03d}"
                    + r"(?:_[a-z0-9_]+)?\.(?:ogg|mp4|dsc)",
                    path,
                ),
                f"invalid resource path: {path}",
            )
            accepted.add(f"romfs/{path}")
    if doc["purpose"] == "static-cover-core-audio-test":
        require(doc["coreAudio"]["target"] == TARGET, "alternate track target mismatch")
        from .voice_selection import files

        accepted.update("romfs/rom_switch/rom/sound/song/" + n for _, n, _ in files("assets" in doc))
    if "moduleAssets" in doc:
        require(doc["moduleAssets"] == TRIO_LOCK and doc["extension"]["base"] == "jp"
                and doc["extension"]["modulePreviews"] == len(PREVIEWS)
                and any(c.get("moduleBindings") for c in catalog),
                "unbound JP module assets")
        accepted.update("romfs/" + path for path in NEW_FILES)
    if "assets" in doc:
        pairs = {(c["key"], c["slot"]) for c in catalog if MODULE in c.get("requires", [])}
        require(pairs == PILOT_KEYS and SHA.fullmatch(doc["assets"]), "unbound module assets")
        movies = {c["slot"]: c["key"] for c in catalog if MOVIE_COSTUME in c.get("requires", [])}
        require(
            movies == {slot: actor[0] for slot, actor in MOVIE_ACTORS.items()}, "unbound movie costume"
        )
        accepted.update("romfs/" + path for path in NEW_FILES)
    if "apple" in doc:
        from .cn_art import CN_FILES
        from .cn_font import FONTMAP
        from .common import LANGUAGE

        require((catalog or jp_overlay) and doc["apple"]["language"] == LANGUAGE and SHA.fullmatch(doc["apple"]["parent"]),
                "unrecognized localized overlay")
        if doc.get("extension", {}).get("base") != "jp" or str(FONTMAP) in doc["files"]:
            accepted.add(str(FONTMAP))
        accepted.update(CN_FILES)
        for name in CN_FILES:
            require(doc["files"][name] == doc["files"][name.replace("/rom_switch_cn/", "/rom_switch/")],
                    f"localized sprite differs: {name}")
    require(accepted == doc["files"].keys(), "unbound, executable or unlisted resource")
    return doc


def analyze_charts(song, blobs, name, *, long_lyrics=False, geometry=False, controls=False):
    lyrics = set()
    pack_id = name.split("/", 1)[0]
    x_cover = BY_PACK.get(pack_id) == xpack.X_COVER
    reviewed_time = POLICY.get(pack_id) == REWIND
    limit = 255 if long_lyrics else 75
    for key, text in song.items():
        if key.startswith("lyric."):
            require(re.fullmatch(r"lyric\.[0-9]{3}", key), f"{name}: non-canonical lyric {key}")
            index = int(key.split(".")[1])
            require(
                index < 150 and len(text.encode()) <= limit,
                f"{name}: JP lyric {index} exceeds the original index or byte limit",
            )
            lyrics.add(index)
    charts = {}
    for key, ref in song.items():
        if not key.endswith(".script_file_name") or disabled_script(song, key):
            continue
        stem = key.removesuffix("script_file_name")
        declared = int(song[stem + "script_format"], 16)
        data = blobs[ref].read_bytes()
        if pack_id.startswith("mods-"):
            from .import_charts import inspect_import
            info = inspect_import(data, declared, source=f"{name}/{ref}")
        else:
            info = inspect_dsc(
                data, declared, source=f"{name}/{ref}", movie_only=True, reviewed_time=reviewed_time
            )
        revision = hashlib.sha256(data).hexdigest()
        if x_cover:
            require(revision in xpack.REVISIONS, f"{name}: X chart not in the reviewed output set")
        if controls:
            require(revision in CONTROLS, f"{name}: unreviewed control revision")
        if geometry:
            require(revision in REVISIONS, f"{name}: unknown geometry revision")
        # Explicit offline-only sample exception, never substitute a different DSC header.
        require(
            all(
                s.endswith(": " + MISMATCH)
                or s in info.get("approved_reviews", ())
                or (geometry and s.endswith(": " + NOTICE))
                or (controls and s.endswith(": " + CONTROLS[revision]))
                or (x_cover and s.rsplit(": ", 1)[-1] in xpack.REVIEW)
                for s in info["review"]
            ),
            f"{name} {ref}: {info['review']}",
        )
        require(not (set(info["lyric_ids"]) - lyrics), f"unresolved lyrics: {ref}")
        charts[ref] = {
            k: info[k]
            for k in ("header", "declared_format", "targets", "music_ticks", "movie_ticks", "end_ticks")
        }
        charts[ref].update(
            difficulty=key.split(".")[1],
            edition=int(song[stem + "edition"]),
            revision=revision,
            review=bool(info["review"]),
        )
    # Every difficulty retains its own timeline. A single still cover can outlast the
    # longest chart, and does not impose an invented common cue on shorter charts.
    require(charts, f"{name}: no active chart")
    return charts


def audio_info(song, files):
    from .media import _audio

    return {
        name: {"sha256": digest(files[name]), "duration": str(_audio(files[name]))}
        for name in alternate_files(song)
    }


def safe_file(path):
    require(
        isinstance(path, str) and re.fullmatch(r"[a-z]+/[a-z0-9_][a-z0-9_-]*\.[a-z0-9]+", path),
        f"unsafe path {path!r}",
    )
    role, name = path.split("/")
    require(
        role in ALLOWED and name.endswith(ALLOWED[role][0]) and not Path(name).is_reserved(),
        f"unsupported content: {path}",
    )
    return role


def load_pack(root, choice, *, bindings=None):
    pid = choice["id"]
    require(ID.fullmatch(pid) and set(choice) == {"id", "slot", "lock"}, f"invalid selection {pid}")
    for folder in (root, root / "ready", root / "ready/songs"):
        check_plain(folder)
    path = root / "ready/songs" / pid
    found = set(inventory(path))
    meta = {n + ".json" for n in ("pack", "songs", "files")}
    require(
        meta <= found and all((path / n).stat().st_size <= 2**20 for n in meta),
        f"{pid}: missing or oversized declaration",
    )
    docs = {n: read(path / n) for n in meta}
    require(fingerprint(docs) == choice["lock"], f"{pid}: content declaration differs from selection")
    pack, rows, files = (docs[n + ".json"] for n in ("pack", "songs", "files"))
    require(
        pack["format"] == "a1-song-pack/1"
        and pack["target"] == TARGET
        and pack["id"] == pid
        and pack["version"]
        and SHA.fullmatch(pack["sourceSha256"])
        and pack["dependencies"] == []
        and pack["purpose"] == "static-cover-test",
        f"{pid}: incompatible package or dependencies",
    )
    require(len(rows) == 1, f"{pid}: expected one song in this version of the packer")
    item = rows[0]
    require(
        found == meta | set(files)
        and set(files) == set(item["resources"].values())
        and len(files) == len(item["resources"]),
        f"{pid}: file set differs",
    )
    for name, declaration in files.items():
        kind = safe_file(name)
        file = path / name
        require(
            0 < file.stat().st_size <= ALLOWED[kind][1]
            and declaration == {"role": kind, **record(file)},
            f"{pid}: bad file {name}",
        )
    blobs = {ref: path / name for ref, name in item["resources"].items()}
    pv, slot = item["original"], choice["slot"]
    require(type(slot) is int and 1 <= slot <= 999, f"{pid}: experimental JP slot {slot}")
    data = blobs["db"].read_bytes()
    parts, refs = extract_song(data, pv, slot, source=pid, bindings=bindings)
    parsed = _parse(data, pid)[0]
    require(set(parsed) == {pv}, f"{pid}: unrelated database content")
    song = parsed[pv]
    fixed_costumes = {k for k in song if k.endswith(".costume")}
    if BY_PACK.get(pid) == MODULE:
        require(fixed_costumes, f"{pid}: missing module binding")
    else:
        require(fixed_costumes.issubset(bindings or {}), f"{pid}: missing module binding")
    alts = alternate_files(song)
    wide = any(k.startswith("lyric.") and len(v.encode()) > 75 for k, v in song.items())
    geometry = GEOMETRY in pack["requires"]
    special = ([LONG_LYRIC] if wide else []) + ([GEOMETRY] if geometry else [])
    if pid in POLICY:
        special.append(POLICY[pid])
    if pid in BY_PACK:
        extra = pack["adaptation"]
        require(
            extra["method"] == BY_PACK[pid]
            and extra["source"] == pack["sourceSha256"]
            and extra["pv"] == pv
            and digest(blobs["db"]) == extra["part"]
            and all(digest(blobs[k]) == sha for k, sha in extra["replacement"].items()),
            "bad adaptation proof",
        )
        special.append(extra["method"])
    else:
        require("adaptation" not in pack, "unknown source transformation")
    require(
        pack["requires"] == CAPABILITIES + (["another-song"] if alts else []) + special,
        f"{pid}: unimplemented capability",
    )
    require(set(blobs) == set(refs) | {"db", "cover", "thumbs"}, f"{pid}: missing or extra reference")
    roles = {
        "db": "database",
        "cover": "art",
        "thumbs": "art",
        song["song_file_name"]: "audio",
        song["movie_file_name"]: "movie",
    }
    roles.update({ref: "audio" for ref in alts})
    require(
        all(safe_file(item["resources"][r]) == roles.get(r, "charts") for r in blobs),
        f"{pid}: file role conflict",
    )
    require(item.get("alternates", {}) == audio_info(song, blobs), f"{pid}: alternate fingerprint")
    charts = analyze_charts(
        song, blobs, pid, long_lyrics=wide, geometry=geometry, controls=POLICY.get(pid) in (HEADER, MODE)
    )
    require(charts == item["charts"] and item["title"] == song["song_name"], f"{pid}: chart metadata")
    from .media import verify

    report = verify(
        blobs[song["movie_file_name"]],
        blobs[song["song_file_name"]],
        max(c["end_ticks"] for c in charts.values()),
    )
    require(item["media"] == report, f"{pid}: media fingerprint changed")
    logical = {ref: "rom_switch/" + dest for ref, dest in refs.items()}
    catalog = {
        "key": f"{pid}/pv-{pv}",
        "title": song["song_name"],
        "slot": slot,
        "charts": charts,
        "resources": logical,
        "background": "static-cover-test",
    }
    if alts:
        catalog["alternates"] = item["alternates"]
    if special:
        catalog["requires"] = special
    return (
        parts,
        catalog,
        {dst: (blobs[ref], files[item["resources"][ref]]["sha256"]) for ref, dst in logical.items()},
        (pv, slot, blobs["cover"].read_bytes(), blobs["thumbs"].read_bytes()),
    )


def validate_base():
    require(digest(INDEX) == INDEX_HASH, "unrecognized baseline")
    expected = read(INDEX)
    require(set(expected["dlc"]) == set(AOC) == set(DLC), "DLC identity")
    from .module_probe import farc
    motion = farc((ROM / "rom_switch/rom/rob/mot_db.farc").read_bytes(), {"mot_db.bin"})["mot_db.bin"]
    require(
        hashlib.sha256(motion).hexdigest() == "ae7aa7bef0d544334d5b0fc8b6f6afda8c302db7018253d9331997f55cd39c06"
        and b"CMN_MRA00_13_01\0" in motion,
        "unverified JP motion",
    )
    require(
        {f"{k}/romfs/{name}" for k, folder in AOC.items() for name in inventory(folder)}
        == {r["path"][4:] for r in expected["files"] if r["path"].startswith("dlc/")},
        "DLC content mismatch",
    )
    require(
        set(inventory(ROM))
        == {r["path"][11:] for r in expected["files"] if r["path"].startswith("game/romfs/")},
        "RomFS path mismatch",
    )
    # All inputs to reserved_ids and merge_catalog, including the static list, must still be pinned.
    for row in expected["files"]:
        name = row["path"]
        if name.endswith(
            (
                "pv_db.txt",
                "pv_field.txt",
                "pv_db_switch.txt",
                "/spr_db.bin",
                "/mot_db.farc",
                "chritm_prop.farc",
                "/gm_pv_list_tbl.farc",
            )
        ):
            require(digest(source(name)) == row["sha256"], f"changed baseline table {name}")


def build(selection, output, *, root=MOD, workers=1, before_publish=None):
    asset_lock = selection.get("assets")
    require(
        selection["format"] == "a1-selection/1"
        and selection["target"] == TARGET
        and set(selection)
        == ({"format", "target", "purpose", "packs"} | ({"assets"} if asset_lock else set())),
        "invalid selection",
    )
    choices = selection["packs"]
    count = len(choices)
    require(
        (
            selection["purpose"] in ("static-cover-test", LAB)
            if count
            else selection["purpose"] == "baseline"
        ),
        "refuse empty, downgraded or unverified combination",
    )
    require(
        len({c["id"] for c in choices}) == count == len({c["slot"] for c in choices}),
        "duplicate package or slot",
    )
    parts, catalog, media, art = [], [], {}, []
    if choices:
        validate_base()
        reserved = reserved_ids(ROM, AOC)

        def validate(choice):
            pid = choice["id"]
            require(choice["slot"] not in reserved, f"{pid}: occupied JP slot {choice['slot']}")
            print("checking", pid, flush=True)
            return load_pack(root, choice)

        with ThreadPoolExecutor(max_workers=workers) as pool:
            for part, song, paths, sprites in pool.map(
                validate, sorted(choices, key=lambda c: c["slot"])
            ):
                require(
                    not media.keys() & paths.keys() and not any((ROM / r).exists() for r in paths),
                    f"{song['key']}: resource conflict",
                )
                if asset_lock and song["slot"] in MOVIE_ACTORS:
                    part = bind_movie_actor(part, song)
                    song.setdefault("requires", []).append(MOVIE_COSTUME)
                parts.append(part)
                catalog.append(song)
                media.update(paths)
                art.append(sprites)
    capabilities = sorted({cap for song in catalog for cap in song.get("requires", [])})
    require(bool(capabilities) == (selection["purpose"] == LAB), "wrong experimental capabilities")
    require(bool(asset_lock) == (MODULE in capabilities), "Module must have one fixed asset pack")
    diff = merge_catalog(ROM, AOC, parts, include_list=True)
    if art:
        from .cover import merge_art

        graphics = merge_art(ROM, art)
        require(
            graphics
            and all(
                p.startswith("rom_switch/rom/2d/")
                and re.fullmatch(r"spr_(?:db\.bin|sel_pv(?:[0-9]+(?:tmb)?|tmb)\.farc)", p.split("/")[-1])
                and p.count("/") == 3
                for p in graphics
            ),
            "invalid art output",
        )
        diff.update(graphics)
    if asset_lock:
        from .module_assets import assets

        paired = assets(diff[SPR], asset_lock)
        require(diff.keys() & paired.keys() == {SPR}, "unplanned Module override")
        diff.update(paired)
    rules = dict(RULES, testBackground="static-cover" if count else "none")
    if capabilities:
        rules.update(requires=capabilities, offlineTestOnly=True)
    with stage(output) as out:
        for rel, data in diff.items():
            dest = out / "romfs" / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(data)
        for rel, (src, expected) in media.items():
            dest = out / "romfs" / rel
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, dest)
            require(digest(dest) == expected, f"copy mismatch {rel}")
        save(out / "catalog/songs.json", catalog)
        save(out / "rules/active.json", rules)
        save(
            out / "manifest.json",
            {
                "format": "a1-fixed/1",
                "target": TARGET,
                "dlc": DLC,
                "profile": digest(PROFILE / "game.tsv"),
                "base": INDEX_HASH,
                "purpose": selection["purpose"],
                **({"assets": asset_lock} if asset_lock else {}),
                "packs": sorted(choices, key=lambda c: c["slot"]),
                "rules": fingerprint(rules),
                "files": payload_files(out),
            },
        )
        doc = validate_output(out)
        if before_publish is not None:
            before_publish(out)
    print(output, len(doc["files"]), "payload files", digest(output / "manifest.json"))
    return doc


def baseline():
    return dict(format="a1-selection/1", target=TARGET, purpose="baseline", packs=[])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("baseline", "single", "selected", "verify"))
    opt = parser.parse_args()
    if opt.action == "verify":
        for variant in ("baseline", "single", "selected"):
            print(variant, validate_output(BUILD / variant / "MOD")["purpose"])
        return
    selection = baseline() if opt.action == "baseline" else read(MOD / "selection.json")
    if opt.action == "single":
        selection = dict(selection, packs=selection["packs"][:1])
    build(selection, BUILD / opt.action / "MOD")


if __name__ == "__main__":
    main()

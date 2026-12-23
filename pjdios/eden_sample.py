"""Convert the explicit EDAN cover-test selection, with no executable components."""

import argparse
import shutil
import tomllib

from .adaptations import RECIPES, derive

# Test slots are explicit in the selection, never assigned by directory order.
from .batch import SAMPLES
from .common import PRIVATE, STEAM, check_plain, digest, read, require, save, stage
from .eden import checked_file
from .fixed import (
    CAPABILITIES,
    LONG_LYRIC,
    MOD,
    PACK_TARGET,
    TARGET,
    analyze_charts,
    audio_info,
    fingerprint,
    record,
    safe_file,
)
from .geometry import GEOMETRY
from .reviewed import HEADER, MODE, POLICY
from .songs import extract_song
from .songs.catalog import _parse
from .static_movie import prepare, verify


def convert(folder, original, slot, *, render=False, long_lyrics=False, geometry=False):
    source = STEAM / folder
    check_plain(source)
    pid = f"{folder.lower()}-{original}"
    config = tomllib.loads(checked_file(source, "config.toml").read_text("utf-8-sig"))
    require(
        config["enabled"] is True
        and not any(config.get("dll", ()))
        and config.get("include") == ["."]
        and not any(source.rglob("*.dll")),
        f"{folder}: unresolved active code, include or disabled package",
    )
    db = checked_file(source, "rom/mod_pv_db.txt")
    entry = folder, original, slot
    if entry in RECIPES:
        data, adjusted, adaptation = derive(entry)
    else:
        data, adjusted, adaptation = db.read_bytes(), {}, None
    part, refs = extract_song(data, original, original, source=folder)
    song = _parse(part, pid)[0][original]
    audio, movie = song["song_file_name"], song["movie_file_name"]
    files = {k: checked_file(source, k) for k in refs if k != movie}
    files.update(adjusted)
    files.update(
        cover=checked_file(source, f"rom/2d/spr_sel_pv{original}.farc"),
        thumbs=checked_file(source, "rom/2d/spr_sel_pvtmb.farc"),
    )
    for file in files.values():
        check_plain(file)
    charts = analyze_charts(
        song,
        files,
        pid,
        long_lyrics=long_lyrics,
        geometry=geometry,
        controls=POLICY.get(pid) in (HEADER, MODE),
    )
    alternates = audio_info(song, files)
    end = max(c["end_ticks"] for c in charts.values())
    media = PRIVATE / "media" / str(original)
    if render or not (media / "report.json").exists():
        prepare(files["cover"], files[audio], end, media)
    files[movie] = media / "movie.mp4"
    actual = verify(files[movie], files[audio], end)
    provenance = read(media / "report.json")
    require(
        all(provenance.get(k) == v for k, v in actual.items())
        and provenance["cover_sha256"] == digest(files["cover"]),
        f"{pid}: stale render, use --render",
    )
    resources = {
        "db": "database/song.txt",
        "cover": "art/cover.farc",
        "thumbs": "art/thumbs.farc",
        movie: "movie/cover.mp4",
        audio: "audio/song.ogg",
    }
    for script in charts:
        resources[script] = "charts/" + files[script].name
    for index, path in enumerate(alternates, 1):
        resources[path] = f"audio/alternate_{index}.ogg"
    pack = dict(
        format="a1-song-pack/1",
        id=pid,
        version=config["version"],
        target=PACK_TARGET,
        purpose="static-cover-test",
        requires=CAPABILITIES,
        dependencies=[],
        maker="pjdios.eden_sample/1",
        sourceSha256=digest(db),
    )
    item = dict(
        title=song["song_name"], original=original, charts=charts, media=actual, resources=resources
    )
    if alternates:
        item["alternates"] = alternates
        pack["requires"] = [*CAPABILITIES, "another-song"]
    if long_lyrics:
        pack["requires"] = [*pack["requires"], LONG_LYRIC]
    if geometry:
        pack["requires"] = [*pack["requires"], GEOMETRY]
    if pid in POLICY:
        pack["requires"] = [*pack["requires"], POLICY[pid]]
    if adaptation:
        pack["requires"] = [*pack["requires"], adaptation["method"]]
        pack["adaptation"] = adaptation
    with stage(MOD / "ready/songs" / pid) as out:
        declarations = {}
        for key, rel in resources.items():
            role = safe_file(rel)
            file = out / rel
            file.parent.mkdir(exist_ok=True)
            if key == "db":
                file.write_bytes(part)
            else:
                shutil.copyfile(files[key], file)
            declarations[rel] = {"role": role, **record(file)}
        docs = {"files.json": declarations, "pack.json": pack, "songs.json": [item]}
        for name, obj in docs.items():
            save(out / name, obj)
    print(f"{folder} PV{original} -> {slot}, {len(charts)} charts, {actual['frames']} frames")
    return {"id": pid, "slot": slot, "lock": fingerprint(docs)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render", action="store_true", help="regenerate static MP4 files")
    args = parser.parse_args()
    choices = [convert(*sample, render=args.render) for sample in SAMPLES]
    doc = dict(format="a1-selection/1", target=TARGET, purpose="static-cover-test", packs=choices)
    selection = MOD / "selection.json"
    if selection.exists() and read(selection) != doc:
        save(MOD / "reports/eden-sample.json", doc)
        raise ValueError("custom selection preserved, review private/MOD/reports/eden-sample.json")
    save(selection, doc)


if __name__ == "__main__":
    main()

"""Pin complete Core alternate groups and layer their exact additions on the Windows test."""

import argparse
import shutil
from bisect import bisect_left

from .common import PRIVATE, STEAM, digest, inventory, read, require, save, stage
from .core_merge import merge_record
from .eden import checked_file
from .fixed import BUILD, LAB, MOD, TARGET, fingerprint, payload_files, validate_output
from .songs.catalog import DATABASE, _extend, _parse
from .voice_selection import approved, files

SOURCE = "0345e8418a6cd50b4d37bd1522a306898710394c273f5fb6c768ff49a338dfa1"


def ready(wide):
    name = "eden-core-voices-full" if wide else "eden-core-voices"
    return MOD / "ready/assets" / name


AUDIO = "romfs/rom_switch/rom/sound/song/"
DB = "romfs/" + DATABASE
PURPOSE = "static-cover-core-audio-test"


def allowed_fields(length):
    base = {"another_song.length"}
    for index in range(length):
        stem = f"another_song.{index}."
        base.update(
            stem + k
            for k in (
                "name",
                "name_en",
                "name_ro",
                "name_en2",
                "vocal_chara_num",
                "vocal_disp_name",
                "vocal_disp_name_en",
            )
        )
        if index:
            base.add(stem + "song_file_name")
    return base


def one(blob, pv):
    prefix = f"pv_{pv:03d}.".encode()
    part = b"".join(line for line in blob.splitlines(keepends=True) if line.startswith(prefix))
    return _parse(part, f"PV{pv:03d}")[0][pv]


def add_voices(blob, groups):
    """Only extend another_song on matching, previously unmodified JP tracks."""
    parts, added = [], {}
    for pv, names, fields in groups:
        if isinstance(names, str):
            names = [names]
        original = one(blob, pv)
        english = (original["song_name_en"], fields["another_song.0.name_en"])
        require(not any(k.startswith("another_song.") for k in original), f"PV{pv} has JP alternates")
        require(
            original["song_file_name"] == f"rom/sound/song/pv_{pv:03d}.ogg"
            and fields["another_song.0.name"].split(" / ")[0] == original["song_name"]
            and (english[0] == english[1] or (pv == 265 and english == ("Hibikase", "Resonate")))
            and int(fields["another_song.length"]) == len(names) + 1
            and all(
                fields.get(f"another_song.{i}.song_file_name") == "rom/sound/song/" + name
                and fields.get(f"another_song.{i}.name")
                for i, name in enumerate(names, 1)
            ),
            f"PV{pv} alternate identity mismatch",
        )
        expected = merge_record(original, fields, allowed_additions=allowed_fields(len(names) + 1))
        require(len(expected) == len(original) + len(fields), "only new alternate fields are permitted")
        for k, v in fields.items():
            key = f"pv_{pv:03d}.{k}".encode()
            require(key not in added, "duplicate voice group")
            added[key] = v.encode()
            parts.append(key + b"=" + v.encode() + b"\n")
    result = _extend(blob, parts)
    check_rows(result, blob, added)
    return result, added


def check_rows(result, before, added):
    original = bytearray()
    keys = []
    seen = {}
    for line in result.splitlines(keepends=True):
        key, _, value = line.partition(b"=")
        if key.startswith(b"pv_"):
            keys.append(key)
        if key in added:
            require(key not in seen, "duplicate alternate row")
            seen[key] = value.rstrip(b"\r\n")
        else:
            original.extend(line)
    require(original == before and seen == added, "changed JP rows or incomplete alternate group")
    for key in added:
        n = bisect_left(keys, key)
        require(n < len(keys) and keys[n] == key, f"alternate lookup failed for {key!r}")


def prepare(wide):
    core = STEAM / "EdenProject_Core"
    db = checked_file(core, "rom/mod_pv_db.txt")
    analysis = read(PRIVATE / "voices/analysis.json")
    require(analysis["source"] == digest(db) == SOURCE, "changed Core input")
    rows = {r["pv"]: r for r in analysis["results"]}
    if wide:
        tails = read(PRIVATE / "voices/tails.json")
        require(
            tails["analysis"] == digest(PRIVATE / "voices/analysis.json") and tails["db"] == SOURCE,
            "stale Core audio tail comparison",
        )
        groups = {r["pv"]: r for r in tails["groups"] if r["passed"]}
    tracks = []
    with stage(ready(wide)) as out:
        for pv, entries in approved(wide).items():
            group = rows[pv]
            if wide:
                require(
                    pv in groups and [(t["file"], t["sha256"]) for t in groups[pv]["tracks"]] == entries,
                    f"missing tail evidence for {pv}",
                )
            else:
                require(group["candidate"], "strict candidate no longer passes")
            song = one(db.read_bytes(), pv)
            fields = {k: v for k, v in song.items() if k.startswith("another_song.")}
            for (name, sha), track in zip(entries, group["tracks"], strict=True):
                require(
                    track["file"] == name and track["signal"]["sha256"] == sha and track["aligned"] == 5,
                    f"stale recordings for PV{pv}",
                )
                shutil.copyfile(checked_file(core, "rom/sound/song/" + name), out / name)
                require(digest(out / name) == sha, "Core alternate changed")
                tracks.append(dict(pv=pv, name=name, sha256=sha, fields=fields))
        save(out / "voices.json", {"format": "core-voices/1", "source": SOURCE, "tracks": tracks})


def voice_selection(parent, voices):
    return dict(
        format="core-voices-selection/1",
        purpose=PURPOSE,
        target=TARGET,
        parent=parent,
        voices=voices,
    )


def selection(name):
    return voice_selection(
        read(MOD / "reports" / f"{name}-readback.json")["manifest"],
        fingerprint(read(ready(name == "modules") / "voices.json")),
    )


def source_set(base, selected, name, parent_lock):
    wide = name == "modules"
    folder = ready(wide)
    data = read(folder / "voices.json")
    require(
        data["format"] == "core-voices/1"
        and data["source"] == SOURCE
        and selected == voice_selection(parent_lock, fingerprint(data)),
        "stale voice selection",
    )
    require(set(inventory(folder)) == {"voices.json", *(n for _, n, _ in files(wide))}, "extra assets")
    require(
        [(r["pv"], r["name"], r["sha256"]) for r in data["tracks"]] == files(wide),
        "unexpected alternate selection",
    )
    parent = validate_output(base, selected["parent"])
    expected = LAB if name in ("extended", "modules") else "static-cover-test"
    require(parent["purpose"] == expected, "not the selected cover experiment")
    for _, name, sha in files(wide):
        require(
            digest(folder / name) == sha and AUDIO + name not in parent["files"], "bad alternate file"
        )
    db, added = with_voice_rows((base / DB).read_bytes(), data, wide)
    return parent, db, added


def with_voice_rows(original, data, wide):
    payloads = {}
    for t in data["tracks"]:
        require(payloads.setdefault(t["pv"], t["fields"]) == t["fields"], "conflicting group metadata")
    groups = [(pv, [n for n, _ in values], payloads[pv]) for pv, values in approved(wide).items()]
    return add_voices(original, groups)


def verify(out, parent, selected, db, added):
    doc = validate_output(out)
    expected = dict(parent, purpose=PURPOSE, coreAudio=selected, files=doc["files"])
    require(doc == expected, "manifest or rules differ from selection")
    for name, rec in parent["files"].items():
        if name != DB:
            require(doc["files"][name] == rec, f"modified original asset {name}")
    require((out / DB).read_bytes() == db, "alternate database mismatch")
    for _, name, sha in files("assets" in parent):
        require(doc["files"][AUDIO + name]["sha256"] == sha, f"changed alternate {name}")
    return dict(
        format="core-voices-readback/1",
        parent=selected["parent"],
        manifest=digest(out / "manifest.json"),
        newFields=len(added),
        files=len(doc["files"]),
        bytes=sum(f["bytes"] for f in doc["files"].values()),
        unchangedFiles=len(parent["files"]) - 1,
        voices=[dict(pv=pv, file=n, sha256=s) for pv, n, s in files("assets" in parent)],
    )


def apply_voices(out, parent, selected, db, added):
    (out / DB).write_bytes(db)
    wide = "assets" in parent
    for _, name, _ in files(wide):
        shutil.copyfile(ready(wide) / name, out / AUDIO / name)
    save(
        out / "manifest.json",
        dict(parent, purpose=PURPOSE, coreAudio=selected, files=payload_files(out)),
    )
    return verify(out, parent, selected, db, added)


def run(build, base, dest, selected):
    name = base.parent.name
    parent_lock = read(MOD / "reports" / f"{name}-readback.json")["manifest"]
    parent, db, added = source_set(base, selected, name, parent_lock)
    if build:
        with stage(dest) as out:
            for path in parent["files"]:
                if path != DB:
                    target = out / path
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(base / path, target)
            report = apply_voices(out, parent, selected, db, added)
    else:
        report = verify(dest, parent, selected, db, added)
    save(MOD / "reports" / f"{dest.parent.name}-readback.json", report)
    print(
        f"Windows Core trial: {report['newFields']} new fields, {len(report['voices'])} alternate OGG,"
        f" {report['unchangedFiles']} unchanged assets, {report['files']} files, "
        f"{report['bytes']} B, {report['manifest']}"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["prepare", "build", "verify", "all"])
    layer = parser.add_mutually_exclusive_group()
    layer.add_argument(
        "--integrated", action="store_true", help="layer already prepared Core voices on extended"
    )
    layer.add_argument(
        "--modules", action="store_true", help="add Core voices on the paired Module trial"
    )
    args = parser.parse_args()
    base, dest, lock = (
        ("extended", "integrated", "integrated.json")
        if args.integrated
        else ("expanded", "eden", "core-audio.json")
    )
    if args.modules:
        base, dest, lock = "modules", "ensemble", "ensemble.json"
    choice = MOD / "experiments" / lock
    if args.action in ("all", "prepare"):
        if not args.integrated:
            prepare(args.modules)
        save(choice, selection(base))
    if args.action != "prepare":
        run(args.action != "verify", BUILD / base / "MOD", BUILD / dest / "MOD", read(choice))


if __name__ == "__main__":
    main()

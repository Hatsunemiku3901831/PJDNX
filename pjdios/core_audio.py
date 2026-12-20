"""Pin complete Core alternate groups and layer their exact additions on the Windows test."""

import argparse
import shutil
from pathlib import Path

from . import modkit
from .common import PRIVATE, STEAM, digest, read, require, save, stage
from .eden import checked_file
from .fixed import BUILD, MOD, fingerprint, merge_inputs
from .songs.catalog import DATABASE
from .voice_selection import approved

SOURCE = "0345e8418a6cd50b4d37bd1522a306898710394c273f5fb6c768ff49a338dfa1"


def ready(wide):
    return Path(modkit.call("core-audio-ready", dict(root=str(MOD), wide=wide))["folder"])


DB = "romfs/" + DATABASE
PURPOSE = "static-cover-core-audio-test"


def one(blob, pv):
    with modkit.scratch() as tmp:
        (tmp / "blob").write_bytes(blob)
        return dict(modkit.call("core-audio-one", dict(blobPath=str(tmp / "blob"), pv=pv))["song"])


def add_voices(blob, groups):
    with modkit.scratch() as tmp:
        (tmp / "blob").write_bytes(blob)
        result = modkit.call("core-audio-add-voices", dict(
            blobPath=str(tmp / "blob"), groups=[(pv, names, list(fields.items())) for pv, names, fields in groups],
            dbPath=str(tmp / "db"), addedPath=str(tmp)))
        return _voice_rows(tmp, result)


def _voice_rows(tmp, result):
    return (tmp / "db").read_bytes(), {
        (tmp / f"k{i}").read_bytes(): (tmp / f"v{i}").read_bytes() for i in range(result["count"])
    }


def check_rows(result, before, added):
    with modkit.scratch() as tmp:
        (tmp / "result").write_bytes(result)
        (tmp / "before").write_bytes(before)
        for i, (key, value) in enumerate(added.items()):
            (tmp / f"k{i}").write_bytes(key)
            (tmp / f"v{i}").write_bytes(value)
        modkit.call("core-audio-check-rows", dict(
            resultPath=str(tmp / "result"), beforePath=str(tmp / "before"), addedPath=str(tmp), count=len(added)))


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
    return modkit.call("core-audio-voice-selection", dict(parent=parent, voices=voices))


def selection(name):
    return voice_selection(
        read(MOD / "reports" / f"{name}-readback.json")["manifest"],
        fingerprint(read(ready(name == "modules") / "voices.json")),
    )


def source_set(base, selected, name, parent_lock):
    with modkit.scratch() as tmp:
        result = modkit.call("core-audio-source-set", dict(
            inputs=merge_inputs(), root=str(MOD), base=str(base), selected=selected, name=name,
            parent_lock=parent_lock, dbPath=str(tmp / "db"), addedPath=str(tmp)))
        return result["parent"], *_voice_rows(tmp, result)


def with_voice_rows(original, data, wide):
    with modkit.scratch() as tmp:
        (tmp / "original").write_bytes(original)
        result = modkit.call("core-audio-with-voice-rows", dict(
            originalPath=str(tmp / "original"), data=data, wide=wide, dbPath=str(tmp / "db"), addedPath=str(tmp)))
        return _voice_rows(tmp, result)


def verify(out, parent, selected, db, added):
    with modkit.scratch() as tmp:
        (tmp / "db").write_bytes(db)
        return modkit.call("core-audio-verify", dict(inputs=merge_inputs(), out=str(out), parent=parent,
                            selected=selected, dbPath=str(tmp / "db"), added=len(added)))


def apply_voices(out, parent, selected, db, added):
    with modkit.scratch() as tmp:
        (tmp / "db").write_bytes(db)
        return modkit.call("core-audio-apply-voices", dict(
            inputs=merge_inputs(), root=str(MOD), out=str(out), parent=parent,
            selected=selected, dbPath=str(tmp / "db"), added=len(added)))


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

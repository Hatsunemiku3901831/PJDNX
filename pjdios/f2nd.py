"""Account for F 2nd branch audio and a cross-package Core recording, without executing plugins."""

import hashlib
import struct
from collections import Counter

from .common import INDEX, INDEX_HASH, NS, PRIVATE, STEAM, digest, read, require, save
from .control_probe import _decode
from .eden import checked_file
from .lyrics import _metadata
from .module_probe import farc, properties
from .scene_probe import _handlers
from .songs import inspect_dsc
from .songs.catalog import DATABASE, _parse, alternate_files
from .voice_probe import analyze

PACK = "EdenF2ndPack"
ROOT = STEAM / PACK
DLL = "3c50d881edb161a5b2cc6e8a249a75ec456cd14fed9ad78c679cb7c44fab9343"
JP_DB = "game/romfs/" + DATABASE
OUT = PRIVATE / "scenes/f2nd.json"


def audit():
    require(digest(INDEX) == INDEX_HASH, "JP index changed")
    base = {entry["path"]: entry["sha256"] for entry in read(INDEX)["files"]}
    require(digest(NS / JP_DB) == base[JP_DB], "JP database changed")
    official = (NS / JP_DB).read_bytes()
    require(digest(checked_file(ROOT, "pv701.dll")) == DLL, "F 2nd plugin version changed")
    sources = read(PRIVATE / "eden/inventory.json")["local_eden_packages"]
    expected = next(item["pv_database"]["sha256"] for item in sources if item["package"] == PACK)
    data = checked_file(ROOT, "rom/mod_pv_db.txt").read_bytes()
    require(hashlib.sha256(data).hexdigest() == expected, "F 2nd database changed")
    records = _parse(data, PACK)[0]
    require(records.keys() == {701, 719, 721}, "F 2nd roster changed")
    songs = {pv: song_info(data, pv, fields) for pv, fields in records.items()}
    handlers = _handlers()
    summary = {
        "charts": sum(len(song["charts"]) for song in songs.values()),
        "banks": len(songs),
        "effects": sum(len(song["bank"]["clips"]) for song in songs.values()),
        "effectEvents": sum(len(c["audio"]) for song in songs.values() for c in song["charts"].values()),
        "controls": sum(
            sum(c["branches"].values()) for s in songs.values() for c in s["charts"].values()
        ),
    }
    save(
        OUT,
        dict(
            status="hold",
            reason="unknown PC plugin behavior and guest sound/branch execution",
            plugin=DLL,
            source=expected,
            songs=songs,
            summary=summary,
            controlHandlers={n: handlers[n] for n in (65, 73, 106)},
            jpEffectDeclarations=official.count(b".effect_se_file_name="),
            jpSuccessSound=official.count(b".pvbranch_success_se_name=pvchange04"),
            jp701Charts=sorted(
                name for name in base if "/script/pv_701_" in name and name.endswith(".dsc")
            ),
        ),
    )
    print("F 2nd dependencies, held from product:", summary)


def song_info(db, pv, fields):
    src = checked_file(ROOT, fields["effect_se_file_name"]).read_bytes()
    bank = sound_bank(src, fields)
    charts = {}
    for path in _metadata(db, pv)[2]:
        raw = checked_file(ROOT, path).read_bytes()
        charts[path] = branch_events(raw, bank["clips"])
    tracks = []
    for index, ref in enumerate(alternate_files(fields), 1):
        package = "EdenProject_Core" if (pv, ref) == (719, "rom/sound/song/pv_090_old.ogg") else PACK
        tracks.append((index, checked_file(STEAM / package, ref)))
    main = checked_file(ROOT, fields["song_file_name"])
    measured = analyze((pv, main, tracks))
    measured["sources"] = [
        dict(index=i, path=file.relative_to(STEAM).as_posix(), sha256=digest(file))
        for i, file in [(0, main), *tracks]
    ]
    return dict(
        charts=charts, bank=bank, voice=measured, successSound=fields["pvbranch_success_se_name"]
    )


def sound_bank(blob, fields):
    files = farc(blob)
    prop = properties(files["property.txt"])
    count = int(fields["effect_se_name_list.length"])
    require(int(prop["max"]) == count, "sound bank length differs")
    clips = []
    for i in range(count):
        stem = f"{i + 1}."
        name = fields[f"effect_se_name_list.{i}"]
        require(prop[stem + "name"] == name, "effect order or identity differs")
        filename = prop[stem + "file_name"]
        body = files[filename]
        require(len(body) >= 64 and body[:4] == b"DIVA", "unexpected DIVA sound file")
        size, rate, samples, start, end = struct.unpack_from("<5I", body, 8)
        require(
            (size, rate, samples, start, end, body[28]) == (len(body) - 64, 44100, size, 0, 0, 2),
            "unreviewed DIVA sound header",
        )
        clips.append(
            dict(
                name=name,
                filename=filename,
                volume=prop[stem + "volume"],
                sha256=hashlib.sha256(body).hexdigest(),
                rate=rate,
                samples=samples,
                channels=2,
            )
        )
    require(files.keys() == {"property.txt", *(c["filename"] for c in clips)}, "extra sound data")
    return dict(sha256=hashlib.sha256(blob).hexdigest(), clips=clips)


def branch_events(raw, clips):
    stats = inspect_dsc(raw)
    tick = branch = 0
    branches = Counter()
    sounds, pse, other = [], [], Counter()
    for pos, op, args in _decode(raw):
        if op == 1:
            tick = args[0]
        elif op == 65:
            branch = args[0]
            require(branch in (0, 1, 2), "unknown branch")
            branches[branch] += 1
        elif op == 73:
            require(0 <= args[0] < len(clips), "unresolved branch sound index")
            sounds.append(
                dict(offset=pos, tick=tick, branch=branch, index=args[0], clip=clips[args[0]]["name"])
            )
        elif op == 106:
            pse.append(dict(offset=pos, tick=tick, branch=branch, args=args))
        elif branch and op in (6, 24, 25, 26, 28, 32, 58, 83):
            other[op] += 1
    return dict(
        sha256=hashlib.sha256(raw).hexdigest(),
        branches=branches,
        audio=sounds,
        pse=pse,
        otherConditional=other,
        targets=stats["targets"],
        end=stats["end_ticks"],
    )


if __name__ == "__main__":
    audit()

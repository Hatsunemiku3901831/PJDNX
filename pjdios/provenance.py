"""Check the final catalog against the original Eden files without relying on ready data."""

import hashlib
import struct
from collections import Counter
from functools import lru_cache

from . import xpack
from .common import PRIVATE, STEAM, digest, read, require, save
from .cover import _unpack
from .eden import checked_file
from .fixed import BUILD, MOD, validate_output
from .lyrics import _events as lyric_events
from .lyrics import _metadata
from .scene_probe import _trace as controls
from .songs.catalog import DATABASE, _parse
from .songs.dsc import inspect_dsc

PRODUCT = BUILD / "ensemble/MOD"
ROOT = PRODUCT / "romfs"


def check_reindex(before, after, old_table, new_table):
    _, old = lyric_events(before, "source")
    _, new = lyric_events(after, "product")
    require(len(old) == len(new), "missing reindexed event")
    reverted = bytearray(after)
    for (p, t, i, color), (q, u, j, tint) in zip(old, new, strict=True):
        require(
            (p, t, color) == (q, u, tint)
            and old_table.get(i) == new_table.get(j)
            and (i == 0) == (j == 0),
            "changed lyric event",
        )
        struct.pack_into("<i", reverted, q, i)
    require(reverted == before, "changed data outside lyric indices")

    def tuples(table):
        return {tuple(sorted(group.items())) for group in table.values()}

    require(tuples(old_table) == tuples(new_table), "changed unreferenced multilingual text")


def compare_chart(pv, src, dst, old_table=None, new_table=None):
    source = inspect_dsc(src, reviewed_time=pv in (1219, 1125))
    target = inspect_dsc(dst, reviewed_time=pv in (1219, 1125))
    require(
        (source["targets"], source["music_ticks"], source["end_ticks"], source["header"])
        == (target["targets"], target["music_ticks"], target["end_ticks"], target["header"]),
        "target count, cues or header changed",
    )
    if src == dst:
        return "unchanged"
    if pv == 1286:
        check_reindex(src, dst, old_table, new_table)
        return "lyric-indices"
    require(controls(src) == controls(dst), "changed gameplay command, timestamp or adjacency")
    if pv in xpack.PINS:
        pair = (hashlib.sha256(src).hexdigest(), hashlib.sha256(dst).hexdigest())
        require(
            pair in {(r["sha256"], r["projected"]) for r in xpack.PINS[pv].values()}, "X chart identity"
        )
        return "x-visual"
    if pv in (1216, 1201):
        return "edit-visual"
    require(pv in (1231, 1232, 1236, 1237, 1247), "undeclared chart difference")
    code = struct.pack("<5i", 25, 67, 1, 68, 1)
    pos = dst.find(code)
    require(
        pos >= 0 and dst[: pos + 4] + dst[pos + len(code) :] == src,
        "non-movie modifications to sprite chart",
    )
    return "movie-start-only"


def check_garments(stats):
    from .garment_physics import PATHS, PINS, parse_plain_farc2
    from .module_probe import farc

    source = STEAM / "EdenProject_Module"
    for uid, (skin_name, bank_name) in PATHS.items():
        skin = checked_file(source, skin_name.removeprefix("rom_switch/"))
        bank = checked_file(source, bank_name.removeprefix("rom_switch/"))
        require(
            (digest(skin), digest(bank)) == PINS[uid] and digest(ROOT / skin_name) == PINS[uid][0],
            f"changed skin data or OPD source {uid}",
        )
        rows = parse_plain_farc2(bank.read_bytes(), uid)
        expected = {e["name"]: e["sha256"] for e in rows}
        actual = {
            name: hashlib.sha256(data).hexdigest()
            for name, data in farc((ROOT / bank_name).read_bytes()).items()
        }
        require(expected == actual, f"changed OPD members {uid}")
        stats["physicsPairs"] += 1
        stats["motionMembers"] += len(rows)


def audit():
    baseline = read(MOD / "reports/ensemble-readback.json")
    manifest = validate_output(PRODUCT, baseline["manifest"])
    inventory = read(PRIVATE / "eden/inventory.json")
    owners = {p["package"].lower(): p for p in inventory["local_eden_packages"]}
    ranges = read(MOD / "reports/modules-readback.json")
    require(ranges["manifest"] == baseline["parent"], "parent not verified")
    source_refs = read(PRIVATE / "lyric-sources/report.json")
    require(
        source_refs["inventory_sha256"] == digest(PRIVATE / "eden/inventory.json"), "stale source audit"
    )
    inputs = {(s["pack"], s["pv"]): s for s in source_refs["songs"]}
    stats = Counter()
    details = []
    primary_db = (ROOT / DATABASE).read_bytes()
    all_entries = read(PRODUCT / "catalog/songs.json")
    rows = {e["slot"]: bytearray() for e in all_entries}
    for line in primary_db.splitlines(keepends=True):
        if line.startswith(b"pv_") and line[3:6].isdigit() and line[6:7] == b".":
            slot = int(line[3:6])
            if slot in rows:
                rows[slot].extend(line)

    @lru_cache(maxsize=None)
    def original(folder):
        path = checked_file(STEAM / folder, "rom/mod_pv_db.txt")
        require(digest(path) == owners[folder.lower()]["pv_database"]["sha256"], "changed Eden database")
        return path.read_bytes()

    for entry in all_entries:
        pack_id, number = entry["key"].split("/pv-")
        pv = int(number)
        slot = entry["slot"]
        folder = owners[pack_id.removesuffix("-" + number)]["package"]
        donor = STEAM / folder
        source = original(folder)
        info = inputs[folder, pv]
        require(hashlib.sha256(source).hexdigest() == info["db_sha256"], "wrong source identity")
        final = bytes(rows[slot])
        co = _parse(final, folder)[0][slot]
        require(co["song_name"] == entry["title"], "wrong local title")
        cover = checked_file(donor, f"rom/2d/spr_sel_pv{pv}.farc")
        out = ROOT / f"rom_switch/rom/2d/spr_sel_pv{slot:03d}.farc"
        require(
            _unpack(cover.read_bytes())[1] == _unpack(out.read_bytes())[1], "original artwork mismatch"
        )
        stats["originalCoverPayloads"] += 1
        if pv != 1286:

            def text_fields(raw, num):
                start = f"pv_{num:03d}.lyric".encode()
                return sorted(s.split(b".", 1)[1] for s in raw.splitlines() if s.startswith(start))

            require(text_fields(source, pv) == text_fields(final, slot), f"PV{pv}: lyrics changed")
        charts = {}
        for ref, target in entry["resources"].items():
            delivered = ROOT / target
            if ref.endswith(".ogg"):
                require(digest(checked_file(donor, ref)) == digest(delivered), "changed source audio")
                stats["originalSongAudio"] += 1
            elif ref.endswith(".dsc"):
                before = checked_file(donor, ref).read_bytes()
                after = delivered.read_bytes()
                old = new = None
                if pv == 1286:
                    old = _metadata(source, pv)[0]
                    new = _metadata(final, slot)[0]
                verdict = compare_chart(pv, before, after, old, new)
                stats[verdict] += 1
                charts[ref] = {
                    "source": hashlib.sha256(before).hexdigest(),
                    "delivered": hashlib.sha256(after).hexdigest(),
                    "comparison": verdict,
                }
            else:
                require(
                    ref.endswith((".mp4", ".usm")) and target.endswith(".mp4"), "unrecognized source"
                )
                stats["staticMovies"] += 1
        require(charts.keys() == entry["charts"].keys(), "missing source charts")
        note = dict(pack=folder, pv=pv, slot=slot, charts=charts)
        if info["external"]:
            path = checked_file(donor, "rom/lyrics.txt")
            require(digest(path) == info["external_sha256"], f"PV{pv}: changed external lyrics")
            note["lyrics"] = dict(
                path="JP inline only",
                externalSha256=info["external_sha256"],
                externalRows=len(info["external"]),
                referencedDifferences=info["referenced_external_jp_different_or_only"],
            )
            stats["separateLyricSources"] += 1
        for key, value in co.items():
            if key.endswith(".pv_costume") and int(value) > 499:
                role = co[key.removesuffix("pv_costume") + "chara"]
                require(
                    (pv, role, value)
                    in ((1277, "RIN", "10451"), (1598, "RIN", "10451"), (1308, "LUK", "10454")),
                    f"PV{pv}: unreviewed high costume number",
                )
                note["unresolvedCostume"] = dict(key=key, role=role, number=value)
                stats["unresolvedMovieCostumes"] += 1
        details.append(note)
    for voice in baseline["voices"]:
        path = "rom/sound/song/" + voice["file"]
        require(
            digest(checked_file(STEAM / "EdenProject_Core", path))
            == voice["sha256"]
            == digest(ROOT / "rom_switch" / path),
            "changed Core audio",
        )
        stats["originalCoreAudio"] += 1
    expected = set(owners) - {"edenproject_core", "edenproject_module"}
    check_garments(stats)
    require(all(d["pack"].lower() in expected for d in details), "non-Eden song")
    require(
        sum(len(d["charts"]) for d in details) == ranges["stats"]["charts"]
        and len(details)
        == stats["originalCoverPayloads"]
        == stats["staticMovies"]
        == ranges["stats"]["songs"]
        and stats["originalSongAudio"] == len(details) + ranges["stats"]["alternateTracks"],
        "incomplete census",
    )
    policy = read(PRODUCT / "rules/active.json")
    require(
        policy["mode"] == "standard" and policy["judgment"] == "unchanged" and not policy["autoplay"],
        "unexpected behavior in current scope",
    )
    require(
        not any(k.lower().endswith((".exe", ".dll", ".dylib", ".so")) for k in manifest["files"]),
        "unexpected executable",
    )
    return dict(
        manifest=baseline["manifest"],
        songs=details,
        counts=stats,
        sourceFolders=sorted({d["pack"] for d in details}),
    )


if __name__ == "__main__":
    report = audit()
    save(PRIVATE / "probe/source-parity.json", report)
    print("Selected source comparison:", dict(report["counts"]))

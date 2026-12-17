"""Read-only lyric-gap timeline and original-chart comparison."""

import json
import re
from collections import Counter, defaultdict
from hashlib import sha256
from pathlib import PurePosixPath

from .common import INDEX, INDEX_HASH, NS, PRIVATE, STEAM, save
from .lyric_sources import chart_report, parse_bytes
from .lyrics import _events

TARGETS = {
    1208: "EdenCutePack",
    1212: "EdenVibesPack",
    1222: "EdenVibesPack",
    1220: "EdenHighOctanePack",
    1298: "EdenClubMixPack",
    1215: "EdenMasochistPack",
}


def timeline(events, row):
    """Report each event in original order without outputting lyric text."""
    result = []
    for i, (offset, tick, index, color) in enumerate(events):
        values = row.get(f"lyric.{index:03}", [])
        status = (
            "clear"
            if index == 0
            else "missing"
            if not values
            else "duplicate"
            if len(values) > 1
            else "empty"
            if not values[0][1]
            else "present"
        )
        result.append(
            {
                "offset": offset,
                "tick": tick,
                "id": index,
                "color": color,
                "status": status,
                "previous_delta_ticks": tick - events[i - 1][1] if i else None,
                "next_delta_ticks": events[i + 1][1] - tick if i + 1 < len(events) else None,
                "last_nonzero": index != 0 and not any(e[2] for e in events[i + 1 :]),
            }
        )
    return result


def _missing_context(events):
    return [
        {
            "event": v,
            "previous": events[i - 1] if i else None,
            "next": events[i + 1] if i + 1 < len(events) else None,
        }
        for i, v in enumerate(events)
        if v["status"] in ("missing", "empty", "duplicate")
    ]


def diagnose_song(pv, pack, prior):
    root = STEAM / pack
    db = (root / "rom/mod_pv_db.txt").read_bytes()
    if sha256(db).hexdigest() != prior["db_sha256"]:
        raise ValueError(f"{pack}: database changed")
    rows, issues = parse_bytes(db)
    row = rows[pv]
    charts, _, chart_issues = chart_report(root, pv, row)
    expected = {c["path"]: c["sha256"] for c in prior["charts"]}
    if chart_issues or {c["path"]: c["sha256"] for c in charts} != expected:
        raise ValueError(f"{pv}: active chart list/hash changed or incomplete: {chart_issues}")
    result = []
    for c in charts:
        data = (root / c["path"]).read_bytes()
        info, ev = _events(data, c["path"])
        events = timeline(ev, row)
        result.append(
            {
                "path": c["path"],
                "sha256": sha256(data).hexdigest(),
                "end_ticks": info.get("end_ticks"),
                "events": events,
                "gaps": _missing_context(events),
            }
        )
    ext = root / "rom/lyrics.txt"
    external = ext.read_bytes() if ext.is_file() else None
    if (sha256(external).hexdigest() if external is not None else None) != prior["external_sha256"]:
        raise ValueError(f"{pv}: external lyrics changed")
    extrows, _ = parse_bytes(external) if external is not None else ({}, {})
    return {
        "pv": pv,
        "pack": pack,
        "db_sha256": sha256(db).hexdigest(),
        "external_sha256": sha256(external).hexdigest() if external is not None else None,
        "external_same_pv_keys": sorted(k for k in extrows.get(pv, {}) if k.startswith("lyric.")),
        "malformed_rows": issues.get(pv, []),
        "charts": result,
    }


def original_controls():
    """Compare explicit script paths; label cross-layer matches without assuming load priority."""
    dbs = [
        NS / "game/romfs/rom_switch/rom/pv_db.txt",
        *sorted((NS / "dlc").glob("*/romfs/rom_switch_dlc/*/rom/*_pv_db.txt")),
    ]
    checked = []
    gaps = []
    skipped = []
    song_count = 0
    for db in dbs:
        raw = db.read_bytes()
        rows, issues = parse_bytes(raw)
        entry = {
            "path": db.relative_to(NS).as_posix(),
            "sha256": sha256(raw).hexdigest(),
            "pvs": len(rows),
        }
        checked.append(entry)
        for pv, row in rows.items():
            song_count += 1
            if pv in issues:
                skipped.append({"db": entry["path"], "pv": pv, "reason": "malformed PV rows"})
                continue
            for diff in ("easy", "normal", "hard", "extreme", "encore"):
                length = row.get(f"difficulty.{diff}.length", [])
                if not length:
                    continue
                if len(length) != 1 or not length[0][1].isdigit():
                    skipped.append({"db": entry["path"], "pv": pv, "reason": f"invalid {diff} length"})
                    continue
                for n in range(int(length[0][1])):
                    ref = row.get(f"difficulty.{diff}.{n}.script_file_name", [])
                    if len(ref) != 1 or not re.fullmatch(rb"rom/script/[A-Za-z0-9_-]+\.dsc", ref[0][1]):
                        skipped.append(
                            {"db": entry["path"], "pv": pv, "reason": f"unsupported {diff} slot {n}"}
                        )
                        continue
                    rel = ref[0][1].decode("ascii")
                    path = db.parent / rel.removeprefix("rom/")
                    resolution = "same_directory"
                    if not path.is_file():
                        candidates = [
                            NS / "game/romfs" / layer / rel for layer in ("rom_ps4", "rom_ps4_patch")
                        ]
                        candidates = [p for p in candidates if p.is_file()] if db == dbs[0] else []
                        hashes = {sha256(p.read_bytes()).hexdigest() for p in candidates}
                        if len(hashes) != 1:
                            skipped.append(
                                {
                                    "db": entry["path"],
                                    "pv": pv,
                                    "path": rel,
                                    "reason": "missing or conflicting cross-layer script",
                                }
                            )
                            continue
                        path = candidates[0]
                        resolution = "cross_layer_candidate"
                    rawchart = path.read_bytes()
                    try:
                        _, ev = _events(rawchart, rel)
                    except ValueError as error:
                        skipped.append(
                            {"db": entry["path"], "pv": pv, "path": rel, "reason": str(error)}
                        )
                        continue
                    events = timeline(ev, row)
                    context = _missing_context(events)
                    if context:
                        gaps.append(
                            {
                                "db": entry["path"],
                                "pv": pv,
                                "path": path.relative_to(NS).as_posix(),
                                "resolution": resolution,
                                "sha256": sha256(rawchart).hexdigest(),
                                "gaps": context,
                            }
                        )
                    entry["charts_checked"] = entry.get("charts_checked", 0) + 1
                    entry[resolution] = entry.get(resolution, 0) + 1
    return {
        "dbs": checked,
        "pv_records": song_count,
        "chart_slots_checked": sum(d.get("charts_checked", 0) for d in checked),
        "gaps": gaps,
        "skipped": skipped,
        "scope": "explicit original DB references; cross-layer candidates are labeled, runtime priority unproven",
    }


def candidate_consensus(candidates):
    """Return consensus only if every indexed candidate was read and parsed."""
    if not candidates:
        return "no_indexed_candidate"
    if any(c.get("error") for c in candidates):
        return "incomplete"
    values = {c["has_missing_key"] for c in candidates}
    return (
        ("all_have_missing_keys" if True in values else "all_have_no_missing_keys")
        if len(values) == 1
        else "disagree"
    )


def recheck_skipped(skipped):
    raw = INDEX.read_bytes()
    if sha256(raw).hexdigest() != INDEX_HASH:
        raise ValueError("JP index hash mismatch")
    index = json.loads(raw)
    by_name = defaultdict(list)
    by_path = {}
    for f in index["files"]:
        p = f["path"]
        by_path[p] = f
        if (p.startswith("game/romfs/") or p.startswith("dlc/")) and p.endswith(".dsc"):
            by_name[PurePosixPath(p).name].append(f)
    db_cache = {}
    results = []
    for skipped_slot in skipped:
        dbpath = skipped_slot["db"]
        pv = skipped_slot["pv"]
        reference = skipped_slot.get("path")
        if dbpath not in db_cache:
            data = (NS / dbpath).read_bytes()
            indexed = by_path.get(dbpath)
            if not indexed or sha256(data).hexdigest() != indexed["sha256"]:
                raise ValueError(f"original DB index mismatch: {dbpath}")
            db_cache[dbpath] = parse_bytes(data)[0]
        row = db_cache[dbpath][pv]
        if not reference:
            results.append(
                {
                    "db": dbpath,
                    "pv": pv,
                    "reason": "unsupported declaration",
                    "candidates": [],
                    "consensus": "not_applicable",
                }
            )
            continue
        slots = [
            key
            for key, values in row.items()
            if re.fullmatch(r"difficulty\.(easy|normal|hard|extreme|encore)\.\d+\.script_file_name", key)
            and any(value == reference.encode("ascii") for _, value in values)
        ]
        candidates = []
        for entry in by_name[PurePosixPath(reference).name]:
            path = entry["path"]
            candidate = {
                "path": path,
                "sha256": entry["sha256"],
                "same_declared_relative_suffix": path.endswith("/" + reference),
            }
            try:
                data = (NS / path).read_bytes()
                if sha256(data).hexdigest() != entry["sha256"]:
                    raise ValueError("indexed hash mismatch")
                _, ev = _events(data, path)
                events = timeline(ev, row)
                candidate.update(
                    has_missing_key=any(e["status"] == "missing" for e in events),
                    missing_ids=sorted({e["id"] for e in events if e["status"] == "missing"}),
                    empty_ids=sorted({e["id"] for e in events if e["status"] == "empty"}),
                )
            except (OSError, ValueError) as error:
                candidate["error"] = str(error)
            candidates.append(candidate)
        consensus = candidate_consensus(candidates)
        reason = (
            "no indexed file"
            if not candidates
            else "multiple indexed candidates"
            if len(candidates) > 1
            else "candidate parse or hash failure"
            if consensus == "incomplete"
            else "single indexed candidate; load semantics unproven"
        )
        results.append(
            {
                "db": dbpath,
                "pv": pv,
                "path": reference,
                "declared_slots": slots,
                "reason": reason,
                "candidates": candidates,
                "consensus": consensus,
            }
        )
    return {
        "index_sha256": INDEX_HASH,
        "checked_slots": len(results),
        "reasons": dict(Counter(r["reason"] for r in results)),
        "consensus": dict(Counter(r["consensus"] for r in results)),
        "slots": results,
        "promoted": 0,
        "scope": "exact indexed basename only; no runtime layer priority or selected-file semantics assumed",
    }


def run():
    prior_raw = (PRIVATE / "lyric-sources/report.json").read_bytes()
    prior = json.loads(prior_raw)
    songs = []
    for pv, pack in TARGETS.items():
        matches = [s for s in prior["songs"] if s["pv"] == pv and s["pack"] == pack]
        if len(matches) != 1:
            raise ValueError(f"{pack} {pv}: ambiguous previous record")
        songs.append(diagnose_song(pv, pack, matches[0]))
    controls = original_controls()
    report = {
        "scope": "static only; never infer missing words or intent",
        "ticks_per_second": 100000,
        "prior_report_sha256": sha256(prior_raw).hexdigest(),
        "songs": songs,
        "original_controls": controls,
        "rechecked_skips": recheck_skipped(controls["skipped"]),
    }
    save(PRIVATE / "lyric-gaps/report.json", report)
    return report


if __name__ == "__main__":
    report = run()
    print(
        "songs:",
        len(report["songs"]),
        "original chart slots:",
        report["original_controls"]["chart_slots_checked"],
        "original charts with missing/empty references:",
        len(report["original_controls"]["gaps"]),
        "skipped:",
        len(report["original_controls"]["skipped"]),
    )

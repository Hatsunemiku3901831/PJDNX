"""Byte-preserving inventory of inline and external lyric sources."""

import hashlib
import json
import re
from collections import defaultdict
from pathlib import Path

from .common import PRIVATE, STEAM, save
from .eden import EDEN_PACKS, checked_file
from .lyrics import LAST, LIMIT, _events

LINE = re.compile(rb"^pv_([0-9]+)\.([A-Za-z0-9_.]+)=(.*)$")
LYRIC = re.compile(r"^(lyric(?:_en|_ro|_cn)?)\.([0-9]{3})$")
BROKEN = re.compile(rb"^pv_([0-9]+)\.(lyric(?:_en|_ro|_cn)?)\.([0-9]{3})(?!=)")
DIFFS = ("easy", "normal", "hard", "extreme", "encore")
PRIORITY = {1277, 1361, 1234, 1239, 1362, 1278, 1340, 1263, 1208, 1212, 1222, 1220, 1298, 1215}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def parse_bytes(data, *, strict_other=False):
    """Retain bytes and all line occurrences; never interpret backslash escapes."""
    records = defaultdict(lambda: defaultdict(list))
    issues = defaultdict(list)
    for n, line in enumerate(data.splitlines(), 1):
        if n == 1:
            line = line.removeprefix(b"\xef\xbb\xbf")
        if not line.strip() or line.lstrip().startswith(b"#"):
            continue
        match = LINE.fullmatch(line)
        if match:
            pv = int(match[1])
            key = match[2].decode("ascii")
            value = match[3]
            if b"\0" in value:
                issues[pv].append(
                    {"line": n, "issue": "embedded NUL", "key": key, "line_sha256": sha(line)}
                )
            records[pv][key].append((n, value))
        elif line.lstrip().startswith(b"pv_"):
            m = BROKEN.match(line)
            owner = re.match(rb"^\s*pv_([0-9]+)\.", line)
            pv = int(owner[1]) if owner else -1
            issue = {"line": n, "issue": "unparsed PV row", "line_sha256": sha(line)}
            if m:
                issue.update(suspected_language=m[2].decode(), suspected_index=int(m[3]))
            issues[pv].append(issue)
        elif strict_other:
            issues[-1].append({"line": n, "issue": "unparsed external row", "line_sha256": sha(line)})
    return {k: dict(v) for k, v in records.items()}, dict(issues)


def describe_fields(row):
    out = []
    for key, items in sorted(row.items()):
        match = LYRIC.fullmatch(key)
        if not match:
            continue
        for line, value in items:
            try:
                value.decode("utf-8")
                valid = True
            except UnicodeDecodeError:
                valid = False
            escapes = [
                {"offset": m.start(), "sequence_hex": m.group().hex()}
                for m in re.finditer(rb"\\(?:.|$)", value)
            ]
            out.append(
                {
                    "key": key,
                    "language": match[1],
                    "index": int(match[2]),
                    "line": line,
                    "bytes": len(value),
                    "sha256": sha(value),
                    "utf8_valid": valid,
                    "escapes": escapes,
                }
            )
    return out


def chart_report(root, pv, row, prior_charts=None):
    results = []
    issues = []
    used = set()
    for difficulty in DIFFS:
        k = f"difficulty.{difficulty}.length"
        records = row.get(k, [])
        if not records:
            continue
        if len(records) != 1 or not records[0][1].isdigit():
            issues.append(f"{k}: invalid or duplicate length")
            continue
        length = int(records[0][1])
        if length > 32:
            issues.append(f"{k}: unsupported count")
            continue
        for slot in range(length):
            key = f"difficulty.{difficulty}.{slot}.script_file_name"
            entry = row.get(key, [])
            if len(entry) != 1:
                issues.append(f"{key}: missing or duplicate")
                continue
            try:
                path = entry[0][1].decode("ascii")
            except UnicodeDecodeError:
                issues.append(f"{key}: non-ASCII")
                continue
            if not re.fullmatch(r"rom/script/[A-Za-z0-9_-]+\.dsc", path):
                issues.append(f"{key}: unsafe reference")
                continue
            file = checked_file(root, path)
            if not file.is_file():
                issues.append(f"{key}: missing file")
                continue
            raw = file.read_bytes()
            prior_entry = (prior_charts or {}).get(path)
            if prior_entry and sha(raw) != prior_entry["sha256"]:
                raise ValueError(f"{path}: chart changed since probe")
            try:
                _, events = _events(raw, path)
                used.update(index for _, _, index, _ in events if index)
                results.append(
                    {
                        "path": path,
                        "sha256": sha(raw),
                        "matches_probe": bool(prior_entry),
                        "events": len(events),
                        "lyric_ids": sorted({index for _, _, index, _ in events if index}),
                    }
                )
            except ValueError as e:
                issues.append(f"{path}: {e}")
    if not results:
        issues.append("no independently parsed active charts")
    return results, sorted(used), issues


def _group(fields):
    result = defaultdict(list)
    for item in fields:
        result[(item["language"], item["index"])].append(item)
    return result


def _compare(inline, external, used, raw_inline, raw_external):
    a, b = _group(inline), _group(external)
    same = []
    different = []
    only_external = []
    ambiguous = []
    for key in sorted(a.keys() | b.keys()):
        av = a.get(key, [])
        bv = b.get(key, [])
        if len(av) > 1 or len(bv) > 1:
            ambiguous.append({"language": key[0], "index": key[1]})
            continue
        if not bv:
            continue
        record = {
            "language": key[0],
            "index": key[1],
            "used": key[1] in used,
            "inline_sha256": av[0]["sha256"] if av else None,
            "external_sha256": bv[0]["sha256"],
        }
        if not av:
            only_external.append(record)
        elif raw_inline[f"{key[0]}.{key[1]:03d}"][0][1] == raw_external[f"{key[0]}.{key[1]:03d}"][0][1]:
            same.append(record)
        else:
            different.append(record)
    return {"same": same, "different": different, "external_only": only_external, "ambiguous": ambiguous}


def audit(mods=STEAM, probe=PRIVATE / "lyrics/probe.json"):
    source = Path(probe).read_bytes()
    proof = json.loads(source)
    prior = {(x["pack"], x["pv"]): x for x in proof["catalogs"]}
    inv_bytes = (PRIVATE / "eden/inventory.json").read_bytes()
    inventory = json.loads(inv_bytes)
    inv_packages = {x["package"]: x for x in inventory["local_eden_packages"]}
    output = []
    packages = []
    all_issues = []
    for pack in EDEN_PACKS:
        if not pack.endswith("Pack"):
            continue
        root = Path(mods) / pack
        dbpath = checked_file(root, "rom/mod_pv_db.txt")
        db = dbpath.read_bytes()
        inline, dbissues = parse_bytes(db)
        if sha(db) != inv_packages[pack]["pv_database"]["sha256"]:
            raise ValueError(f"{pack}: inventory database changed")
        extpath = checked_file(root, "rom/lyrics.txt")
        if extpath.exists() and not extpath.is_file():
            raise ValueError(f"{pack}: lyrics.txt is not a regular file")
        ext_present = extpath.is_file()
        ext = extpath.read_bytes() if ext_present else b""
        external, extissues = parse_bytes(ext, strict_other=True)
        patch_dir = checked_file(root, "lyrics")
        patch_present = patch_dir.is_dir()
        prior_ext = proof["external"].get(pack)
        if (bool(prior_ext) != ext_present) or (prior_ext and prior_ext["sha256"] != sha(ext)):
            raise ValueError(f"{pack}: external source changed")
        packages.append(
            {
                "pack": pack,
                "db_sha256": sha(db),
                "external_present": ext_present,
                "external_sha256": sha(ext) if ext_present else None,
                "lyrics_patch_directory_present": patch_present,
                "inline_pvs": len(inline),
                "external_pvs": len(external),
                "external_pvs_without_inline": sorted(external.keys() - inline.keys()),
                "unattributed_inline_issues": dbissues.get(-1, []),
                "unattributed_external_issues": extissues.get(-1, []),
            }
        )
        all_issues.extend((pack, x) for x in dbissues.get(-1, []) + extissues.get(-1, []))
        for pv, row in sorted(inline.items()):
            old = prior.get((pack, pv))
            if old is None:
                raise ValueError(f"{pack}/{pv}: missing probe record")
            if old.get("source_sha256") and old["source_sha256"] != sha(db):
                raise ValueError(f"{pack}/{pv}: stale probe")
            local = describe_fields(row)
            extfields = describe_fields(external.get(pv, {}))
            charts, used, chart_issues = chart_report(root, pv, row, old.get("charts", {}))
            compare = _compare(local, extfields, set(used), row, external.get(pv, {}))
            keys = _group(local)
            missing_by_language = {
                language: [n for n in used if (language, n) not in keys]
                for language in ("lyric", "lyric_en", "lyric_ro", "lyric_cn")
            }
            missing = missing_by_language["lyric"]
            out_of_range = [n for n in used if not 1 <= n <= LAST]
            malformed = dbissues.get(pv, [])
            external_malformed = extissues.get(pv, [])
            used_changes = [
                x
                for x in compare["different"] + compare["external_only"]
                if x["language"] == "lyric" and x["used"]
            ]
            conflicts = [x for x in compare["ambiguous"] if x["language"] == "lyric"]
            jp_esc = [x for x in local if x["language"] == "lyric" and x["escapes"]]
            nonjp_esc = [x for x in local if x["language"] != "lyric" and x["escapes"]]
            jp_invalid = [x for x in local if x["language"] == "lyric" and not x["utf8_valid"]]
            ext_jp_esc = [x for x in extfields if x["language"] == "lyric" and x["escapes"]]
            ext_nonjp_esc = [x for x in extfields if x["language"] != "lyric" and x["escapes"]]
            ext_jp_invalid = [x for x in extfields if x["language"] == "lyric" and not x["utf8_valid"]]
            jp_long = [x for x in local if x["language"] == "lyric" and x["bytes"] > LIMIT]
            referenced_unsupported = [x for x in jp_long if x["index"] in used and x["bytes"] > 255]
            unknown = [
                {"key": k, "lines": [x[0] for x in values]}
                for k, values in row.items()
                if k.startswith("lyric") and not LYRIC.fullmatch(k)
            ]
            unknown_external = [
                {"key": k, "lines": [x[0] for x in values]}
                for k, values in external.get(pv, {}).items()
                if k.startswith("lyric") and not LYRIC.fullmatch(k)
            ]
            errors = (
                chart_issues
                or missing
                or out_of_range
                or referenced_unsupported
                or malformed
                or external_malformed
                or conflicts
                or used_changes
                or jp_esc
                or jp_invalid
                or ext_jp_esc
                or ext_jp_invalid
                or unknown
                or unknown_external
                or dbissues.get(-1)
                or extissues.get(-1)
                or patch_present
            )
            if errors:
                decision = "requires review; no silent replacement"
            elif not used:
                decision = "no nonzero lyric events in parsed charts"
            else:
                decision = "inline Japanese fields present for parsed events; static candidate only"
            output.append(
                {
                    "pack": pack,
                    "pv": pv,
                    "priority_requested": pv in PRIORITY,
                    "db_sha256": sha(db),
                    "external_sha256": sha(ext) if ext_present else None,
                    "unknown_inline_lyric_fields": unknown,
                    "unknown_external_lyric_fields": unknown_external,
                    "lyrics_patch_directory_present": patch_present,
                    "inline": local,
                    "external": extfields,
                    "inline_issues": malformed,
                    "external_issues": external_malformed,
                    "charts": charts,
                    "chart_issues": chart_issues,
                    "used_nonzero_ids": used,
                    "missing_inline_jp_ids": missing,
                    "missing_inline_ids_by_language": missing_by_language,
                    "used_jp_ids_out_of_range": out_of_range,
                    "referenced_jp_over_255": len(referenced_unsupported),
                    "jp_over_75_rows": len(jp_long),
                    "jp_referenced_over_75": [
                        {"index": x["index"], "bytes": x["bytes"], "sha256": x["sha256"]}
                        for x in jp_long
                        if x["index"] in used
                    ],
                    "same_id_comparison": compare,
                    "referenced_external_jp_different_or_only": used_changes,
                    "inline_jp_escapes": len(jp_esc),
                    "inline_nonjp_escapes": len(nonjp_esc),
                    "external_jp_escapes": len(ext_jp_esc),
                    "external_nonjp_escapes": len(ext_nonjp_esc),
                    "nonjp_only_escapes": bool(
                        (nonjp_esc or ext_nonjp_esc) and not jp_esc and not ext_jp_esc
                    ),
                    "assessment": decision,
                    "scope": "static literal fields only; runtime precedence unverified",
                }
            )
    expected = {(x["pack"], x["pv"]) for x in proof["catalogs"] if x["pack"].endswith("Pack")}
    if {(x["pack"], x["pv"]) for x in output} != expected:
        raise ValueError("song set differs from probe")
    return {
        "schema": "lyric-sources/1",
        "probe_sha256": sha(source),
        "inventory_sha256": sha(inv_bytes),
        "packages": packages,
        "summary": {
            "packages": len(packages),
            "songs": len(output),
            "external_files": sum(x["external_present"] for x in packages),
            "static_jp_candidates": sum(x["assessment"].startswith("inline Japanese") for x in output),
            "require_review": sum(x["assessment"].startswith("requires") for x in output),
            "no_nonzero_lyric_events": sum(x["assessment"].startswith("no nonzero") for x in output),
            "requested_found": len({x["pv"] for x in output} & PRIORITY),
            "unattributed_issues": len(all_issues),
        },
        "songs": output,
    }


def main():
    doc = audit()
    save(PRIVATE / "lyric-sources/report.json", doc)
    print(json.dumps(doc["summary"], ensure_ascii=True, sort_keys=True))


if __name__ == "__main__":
    main()

"""Read-only EDAN per-song offline readiness analysis, not an admission decision."""

import argparse
import hashlib
import json
import re
from collections import Counter
from pathlib import Path

from .common import PRIVATE, STEAM, save
from .eden import EDEN_PACKS, checked_file, parse_catalog
from .fixed import analyze_charts
from .songs import extract_song

DIFFS = ("easy", "normal", "hard", "extreme")
FIELD = re.compile(r"^difficulty\.([^.]+)\.(\d+)\.(.+)$")


def _zero(song, root, pv):
    results = []
    for d in DIFFS:
        prefix = f"difficulty.{d}."
        if song.get(prefix + "length") != "0":
            continue
        fields = {k: v for k, v in song.items() if k.startswith(prefix) and FIELD.fullmatch(k)}
        scriptdir = root / "rom/script"
        files = (
            sorted(p.name for p in scriptdir.glob(f"pv_{pv:03d}_{d}*.dsc") if p.is_file())
            if scriptdir.is_dir()
            else []
        )
        declared = [v for k, v in fields.items() if k.endswith(".script_file_name") and v]
        present = []
        for v in declared:
            try:
                p = checked_file(root, v)
                if p.is_file():
                    present.append(v)
            except (ValueError, OSError):
                present.append("unsafe_or_unreadable:" + v)
        meaningful = {k: v for k, v in fields.items() if v not in ("", "0")}
        # A script path, difficulty level, version, etc. is meaningful even if no file is found.
        safe = bool(fields) and not files and not present and not meaningful
        results.append(
            {
                "difficulty": d,
                "fields": fields,
                "matching_files": files,
                "declared_present": present,
                "safe_remove": safe,
            }
        )
    return results


def _active(song):
    result = {k: v for k, v in song.items() if not FIELD.fullmatch(k)}
    for key, value in song.items():
        m = FIELD.fullmatch(key)
        if (
            m
            and m[1] in DIFFS
            and song.get(f"difficulty.{m[1]}.length", "0").isdigit()
            and int(m[2]) < int(song.get(f"difficulty.{m[1]}.length", "0"))
        ):
            result[key] = value
    return result


def _extract(data, pv, pack):
    try:
        extract_song(data, pv, 900, source=pack)
        return None
    except (ValueError, UnicodeError, KeyError) as e:
        return str(e)


def _charts(song, root, name):
    active = _active(song)
    blobs = {}
    for k, ref in active.items():
        if k.endswith(".script_file_name"):
            try:
                path = checked_file(root, ref)
            except (ValueError, OSError) as e:
                return {"ok": False, "error": str(e)}
            if not path.is_file():
                return {"ok": False, "error": f"missing {ref}"}
            blobs[ref] = path
    try:
        return {"ok": True, "charts": analyze_charts(active, blobs, name)}
    except (ValueError, KeyError, OSError) as e:
        return {"ok": False, "error": str(e)}


def _simulated(data, pv, remove_keys, pack):
    # Only in-memory, preserving all other records and bytes.
    lines = data.splitlines(keepends=True)
    pre = f"pv_{pv:03d}.".encode()
    kept = []
    for line in lines:
        if line.startswith(pre):
            key = line[len(pre) :].split(b"=", 1)[0].decode("ascii", "strict")
            if key in remove_keys:
                continue
        kept.append(line)
    return _extract(b"".join(kept), pv, pack)


def _category(error):
    if not error:
        return None
    m = re.search(r"unsupported field or dependency ([^=]+)=", error)
    if m:
        key = m.group(1)
        return "unsupported field: " + re.sub(r"\.\d+(?=\.|$)", ".#", key)
    for phrase in (
        "length differs from chart indices",
        "conflicting pv_",
        "malformed PV record",
        "missing normal-mode charts",
        "unresolved lyrics",
        "missing ",
        "inconsistent chart times",
        "unknown opcode",
        "invalid or missing ",
    ):
        if phrase in error:
            return phrase.rstrip()
    return "other rejection"


def report(mods=STEAM, inventory=PRIVATE / "eden/inventory.json"):
    inventory = Path(inventory)
    doc = json.loads(inventory.read_text("utf-8"))
    prior = {(r["package"], r["pv"]): r for r in doc["records"]}
    packs = {r["package"]: r for r in doc["local_eden_packages"]}
    if set(packs) != set(EDEN_PACKS):
        raise ValueError("inventory package set differs")
    records = []
    for pack in EDEN_PACKS:
        root = Path(mods) / pack
        path = checked_file(root, "rom/mod_pv_db.txt")
        meta = packs[pack]
        if not path.exists():
            if meta.get("pv_database"):
                raise ValueError(f"{pack}: inventory database missing")
            continue
        data = path.read_bytes()
        expected = meta.get("pv_database", {}).get("sha256")
        if hashlib.sha256(data).hexdigest() != expected:
            raise ValueError(f"{pack}: inventory database changed")
        rows, encoding, findings = parse_catalog(data, path)
        package_findings = findings
        for pv, raw in sorted(rows.items()):
            prev = prior.get((pack, pv))
            if prev is None:
                raise ValueError(f"{pack}/{pv}: missing inventory row")
            song = {k: v[0] for k, v in raw.items()}
            pv_findings = [f for f in package_findings if f.get("pv") == pv or "pv" not in f]
            zero = _zero(song, root, pv)
            if pv_findings:
                for z in zero:
                    z["safe_remove"] = False
            active = _active(song)
            extract_error = _extract(data, pv, pack)
            chart_result = _charts(song, root, f"{pack}/pv_{pv}")
            refs = prev.get("path_references", {})
            alt_keys = {k for k in song if k.startswith("another_song.")}
            safe_keys = {k for z in zero if z["safe_remove"] for k in z["fields"]}
            # Counterfactuals are not executable fixes and do not erase unresolved dependencies.
            alt_error = _simulated(data, pv, alt_keys, pack) if alt_keys else extract_error
            clean_error = _simulated(data, pv, safe_keys, pack) if safe_keys else extract_error
            both_error = (
                _simulated(data, pv, alt_keys | safe_keys, pack)
                if alt_keys or safe_keys
                else extract_error
            )
            reasons = []
            if pv_findings:
                reasons.append("duplicate or unparsed catalog records")
            if extract_error:
                reasons.append("catalog extraction rejected")
            if not chart_result["ok"]:
                reasons.append("active charts rejected")
            if any(
                x.get("status") == "missing"
                for k, x in refs.items()
                if not k.startswith("another_song.") and (not FIELD.fullmatch(k) or k in active)
            ):
                reasons.append("active resource missing")
            if any(x.get("status") == "same-stem USM, alias unverified" for x in refs.values()):
                reasons.append("USM needs independently validated video or static cover")
            if not prev.get("art_candidates"):
                reasons.append("individual cover missing")
            if alt_keys and (
                extract_error
                or any(
                    x.get("status") != "literal"
                    for k, x in refs.items()
                    if k.startswith("another_song.")
                )
            ):
                reasons.append("alternate audio or declaration needs review")
            if (
                prev.get("target_id_hits")
                or prev.get("target_exact_title_hits")
                or prev.get("other_eden_owners")
            ):
                reasons.append("identity or title conflict review")
            if meta.get("dll_files") or meta.get("dll_declaration"):
                reasons.append("package code dependency review")
            records.append(
                {
                    "package": pack,
                    "pv": pv,
                    "names": prev.get("names", {}),
                    "reasons": reasons,
                    "catalog_error": extract_error,
                    "catalog_findings": pv_findings,
                    "charts": chart_result,
                    "zero_length": zero,
                    "active_difficulties": {d: song.get(f"difficulty.{d}.length", "0") for d in DIFFS},
                    "counterfactual_extract_after_safe_zero_removal": clean_error,
                    "counterfactual_extract_after_alternate_support_only": alt_error,
                    "counterfactual_extract_after_both": both_error,
                    "alternate_fields": sorted(alt_keys),
                    "target_overlap": bool(
                        prev.get("target_id_hits") or prev.get("target_exact_title_hits")
                    ),
                    "other_eden_owners": prev.get("other_eden_owners", []),
                    "reference_issues": {k: v for k, v in refs.items() if v.get("status") != "literal"},
                }
            )
    if set((r["package"], r["pv"]) for r in records) != set(prior):
        raise ValueError("inventory and current database song sets differ")
    groups = {
        reason: sum(reason in r["reasons"] for r in records)
        for reason in sorted({x for r in records for x in r["reasons"]})
    }
    catalog_groups = Counter(_category(r["catalog_error"]) for r in records if r["catalog_error"])
    chart_groups = Counter(_category(r["charts"].get("error")) for r in records if not r["charts"]["ok"])
    safe = sum(z["safe_remove"] for r in records for z in r["zero_length"])
    alt = [
        r
        for r in records
        if r["alternate_fields"]
        and r["catalog_error"]
        and r["counterfactual_extract_after_alternate_support_only"] is None
        and r["charts"]["ok"]
    ]
    # Priority considers unblocked catalog/chart first, then number of independent blockers; overlap requires review.
    priority = sorted(
        (r for r in records if not r["target_overlap"]),
        key=lambda r: (
            not (r["catalog_error"] is None and r["charts"]["ok"]),
            len(r["reasons"]),
            r["package"],
            r["pv"],
        ),
    )
    return {
        "schema": "pjdios-eligibility/1",
        "scope": "static analysis, not final admission",
        "inventory_sha256": hashlib.sha256(inventory.read_bytes()).hexdigest(),
        "package_count": len(EDEN_PACKS),
        "declarations": len(records),
        "catalog_and_active_chart_pass": sum(
            r["catalog_error"] is None and r["charts"]["ok"] for r in records
        ),
        "reasons": groups,
        "first_catalog_error_groups": dict(catalog_groups),
        "active_chart_error_groups": dict(chart_groups),
        "zero_length_fields": sum(len(r["zero_length"]) for r in records),
        "zero_with_metadata": sum(bool(z["fields"]) for r in records for z in r["zero_length"]),
        "safe_zero_removals": safe,
        "alternate_counterfactual_catalog_and_charts": len(alt),
        "alternate_counterfactual_candidates": [
            {"package": r["package"], "pv": r["pv"], "reasons": r["reasons"]} for r in alt
        ],
        "priority": [
            {"package": r["package"], "pv": r["pv"], "names": r["names"], "reasons": r["reasons"]}
            for r in priority
        ],
        "records": records,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=PRIVATE / "eligibility/report.json")
    args = parser.parse_args()
    if not args.output.resolve().is_relative_to((PRIVATE / "eligibility").resolve()):
        raise ValueError("output outside private/eligibility")
    result = report()
    save(args.output, result)
    print(
        json.dumps(
            {
                k: v
                for k, v in result.items()
                if k not in ("records", "priority", "alternate_counterfactual_candidates")
            },
            ensure_ascii=False,
            indent=2,
        )
    )


if __name__ == "__main__":
    main()

"""Read-only Core/Module and pinned JP PV field audit."""

import argparse
import hashlib
import json
import re
from collections import Counter, defaultdict
from pathlib import Path

from .common import INDEX, INDEX_HASH, NS, PRIVATE, STEAM, save
from .eden import PV_LINE, TITLE_KEYS, checked_file, normalized_title


def parse_fields(blob: bytes, label: str):
    """Retain every occurrence, including duplicates and their source lines."""
    text = blob.decode("utf-8-sig")
    rows = defaultdict(lambda: defaultdict(list))
    findings = []
    for line_no, line in enumerate(text.splitlines(), 1):
        m = PV_LINE.fullmatch(line)
        if m:
            pv = int(m[1])
            rows[pv][m[2]].append({"value": m[3], "line": line_no})
        elif line.lstrip().startswith("pv_"):
            findings.append({"line": line_no, "text": line, "source": label})
    return {pv: dict(fields) for pv, fields in rows.items()}, findings


def compare_fields(left: dict, right: dict) -> dict:
    """Compare field values without collapsing within-source conflicting duplicates."""
    result = {"identical": {}, "left_only": {}, "right_only": {}, "conflict": {}, "ambiguous": {}}
    for key in sorted(left.keys() | right.keys()):
        a = left.get(key)
        b = right.get(key)
        av = {v["value"] for v in a} if a else set()
        bv = {v["value"] for v in b} if b else set()
        if len(av) > 1 or len(bv) > 1:
            result["ambiguous"][key] = {"left": a, "right": b}
        elif a is None:
            result["right_only"][key] = b
        elif b is None:
            result["left_only"][key] = a
        else:
            group = "identical" if av == bv else "conflict"
            result[group][key] = {"left": a, "right": b}
    return result


def merge_record(
    base: dict[str, str], incoming: dict[str, str], *, allowed_additions=frozenset(), overrides=None
) -> dict[str, str]:
    """Return an approved in-memory merge; exact old/new pair required for each override."""
    overrides = {} if overrides is None else overrides
    out = dict(base)
    for key, value in incoming.items():
        if key not in base:
            if key not in allowed_additions:
                raise ValueError(f"unapproved new field {key}")
            out[key] = value
        elif base[key] != value:
            if overrides.get(key) != (base[key], value):
                raise ValueError(f"unapproved conflict {key}")
            out[key] = value
    return out


def _titles(row):
    return {k: [x["value"] for x in v] for k, v in row.items() if k in TITLE_KEYS}


def _nameforms(titles):
    exact = set()
    segmented = set()
    for values in titles.values():
        for value in values:
            norm = normalized_title(value)
            if norm:
                exact.add(norm)
            for piece in re.split(r"\s+/\s+", norm):
                piece = re.sub(r"\s+feat\..*$", "", piece).strip()
                if piece:
                    segmented.add(piece)
    return exact, segmented


def _classify(source, targets):
    source_exact, source_parts = _nameforms(source)
    target_exact = set()
    target_parts = set()
    for t in targets:
        exact, parts = _nameforms(t)
        target_exact.update(exact)
        target_parts.update(parts)
    if not source_exact or not target_exact:
        return "insufficient title evidence"
    if source_exact & target_exact:
        return "same title exact, identity candidate"
    if source_parts & target_parts:
        return "same title component, identity candidate"
    return "title differs or translated; unresolved"


def audit(mods=STEAM, ns=NS, index=INDEX, inventory=PRIVATE / "eden/inventory.json"):
    invbytes = Path(inventory).read_bytes()
    inv = json.loads(invbytes)
    packages = {p["package"]: p for p in inv["local_eden_packages"]}
    maps = {}
    findings = {}
    sources = {}
    for name in ("EdenProject_Core", "EdenProject_Module"):
        path = checked_file(Path(mods) / name, "rom/mod_pv_db.txt")
        data = path.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        if digest != packages[name]["pv_database"]["sha256"]:
            raise ValueError(f"{name}: inventory hash differs")
        maps[name], findings[name] = parse_fields(data, name)
        sources[name] = digest
    a, b = maps["EdenProject_Core"], maps["EdenProject_Module"]
    indexbytes = Path(index).read_bytes()
    if hashlib.sha256(indexbytes).hexdigest() != INDEX_HASH:
        raise ValueError("JP index hash differs")
    idx = json.loads(indexbytes)
    if (
        idx["titleId"] != "0100F3100DA46000"
        or idx["gameVersion"] != "1.0.8"
        or len(set(idx["dlc"])) != 20
    ):
        raise ValueError("unexpected JP baseline")
    # Index paths only identify candidates; these large files are not rehashed here.
    from collections import defaultdict as _dd

    asset_index = _dd(list)
    for item in idx["files"]:
        p = item["path"].replace("\\", "/")
        marker = "/rom/"
        if marker in p:
            suffix = "rom/" + p.split(marker, 1)[1]
            asset_index[suffix.casefold()].append(
                {"path": p, "sha256": item["sha256"], "bytes": item["bytes"]}
            )
    jp = defaultdict(list)
    baseline = []
    for entry in idx["files"]:
        path = entry["path"]
        if not path.lower().endswith(".txt") or "pv_db" not in Path(path).name.lower():
            continue
        raw = checked_file(Path(ns), path).read_bytes()
        digest = hashlib.sha256(raw).hexdigest()
        if digest != entry["sha256"] or len(raw) != entry["bytes"]:
            raise ValueError(f"JP mismatch {path}")
        rows, issues = parse_fields(raw, path)
        if issues:
            raise ValueError(f"unparsed JP rows in {path}")
        baseline.append({"path": path, "sha256": digest, "records": len(rows)})
        for pv, fields in rows.items():
            jp[pv].append({"path": path, "fields": fields})
    prior = {(r["package"], r["pv"]): r for r in inv["records"]}
    pairs = []
    for pv in sorted(a.keys() & b.keys()):
        d = compare_fields(a[pv], b[pv])
        pairs.append(
            {
                "pv": pv,
                "core_titles": _titles(a[pv]),
                "module_titles": _titles(b[pv]),
                "counts": {k: len(v) for k, v in d.items()},
                "fields": d,
            }
        )
    collisions = []
    for pv in sorted(a.keys() & jp.keys()):
        prev = prior.get(("EdenProject_Core", pv))
        if prev is None:
            raise ValueError(f"missing inventory core PV {pv}")
        baseline_rows = jp[pv]
        statuses = []
        for base in baseline_rows:
            comp = compare_fields(a[pv], base["fields"])
            statuses.append(
                {
                    "path": base["path"],
                    "titles": _titles(base["fields"]),
                    "counts": {k: len(v) for k, v in comp.items()},
                    "fields": comp,
                }
            )
        refs = prev.get("path_references", {})
        missing = {}
        for k, v in refs.items():
            if v.get("status") != "literal":
                entry = dict(v)
                declared = v.get("declared", "").replace("\\", "/")
                entry["jp_index_candidates"] = asset_index.get(declared.casefold(), [])
                entry["resolution"] = (
                    "index candidates unverified"
                    if entry["jp_index_candidates"]
                    else "unresolved in pinned index; other packages not excluded"
                )
                missing[k] = entry
        collisions.append(
            {
                "pv": pv,
                "core_titles": _titles(a[pv]),
                "baseline": statuses,
                "identity": _classify(_titles(a[pv]), [x["titles"] for x in statuses]),
                "references_requiring_review": missing,
                "symbolic_dependencies": prev.get("declared_symbolic_dependencies", {}),
                "source_findings": [f for f in findings["EdenProject_Core"] if f.get("pv") == pv],
            }
        )
    # Explicitly audit only the single romanized title field; do not transfer neighboring fields.
    pv = 1
    field = "song_name_ro"
    source = a[pv][field]
    prior_values = [
        {"path": x["path"], "occurrences": x["fields"][field]} for x in jp[pv] if field in x["fields"]
    ]
    candidate = {
        "pv": pv,
        "field": field,
        "core_occurrences": source,
        "jp_occurrences": prior_values,
        "jp_titles": [_titles(x["fields"]) for x in jp[pv]],
        "scope": "standalone metadata candidate, not a runtime or automatic merge",
        "constraints": [
            "confirm host presentation and locale semantics",
            "resolve package use conditions",
        ],
    }
    if prior_values or len({x["value"] for x in source}) != 1:
        raise ValueError("PV001 candidate changed")
    if set((p["pv"] for p in pairs)) != {
        x["pv"]
        for x in inv["eden_pv_duplicates"]
        if set(x["owners"]) == {"EdenProject_Core", "EdenProject_Module"}
    }:
        raise ValueError("duplicate inventory mismatch")
    if len(collisions) != 179:
        raise ValueError("JP same-PV count differs from inventory scope")
    return {
        "schema": "pjdios-core-field-audit/1",
        "inventory_sha256": hashlib.sha256(invbytes).hexdigest(),
        "jp_index_sha256": INDEX_HASH,
        "source_sha256": sources,
        "source_unparsed": findings,
        "baseline_files": baseline,
        "core_module_count": len(pairs),
        "same_pv_jp_count": len(collisions),
        "identity_groups": dict(Counter(x["identity"] for x in collisions)),
        "duplicate_source_fields": {
            name: [
                {"pv": pv, "field": k, "occurrences": v}
                for pv, row in rows.items()
                for k, v in row.items()
                if len(v) > 1
            ]
            for name, rows in maps.items()
        },
        "core_module": pairs,
        "jp_collisions": collisions,
        "standalone_candidate": candidate,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=PRIVATE / "core/audit.json")
    args = parser.parse_args()
    if not args.output.resolve().is_relative_to((PRIVATE / "core").resolve()):
        raise ValueError("output outside private/core")
    result = audit()
    save(args.output, result)
    print(
        json.dumps(
            {
                k: result[k]
                for k in (
                    "core_module_count",
                    "same_pv_jp_count",
                    "identity_groups",
                    "standalone_candidate",
                )
            },
            ensure_ascii=True,
            indent=2,
        )
    )


if __name__ == "__main__":
    main()

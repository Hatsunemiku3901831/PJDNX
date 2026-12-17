"""Offline JP lyric audit. No change to original files, selections or products."""

import re
import struct
from collections import Counter, defaultdict
from hashlib import sha256

from .common import NS, PRIVATE, STEAM, canonical, check_plain, require, save
from .songs.dsc import _ARGC, inspect_dsc

LIMIT = 75
LAST = 149
LANGUAGE = re.compile(rb"(lyric(?:_en|_ro|_cn)?)\.([0-9]{3})")
SLOT = re.compile(rb"difficulty\.(easy|normal|hard|extreme|encore)\.([0-9]+)\.script_file_name")
LENGTH = re.compile(rb"difficulty\.(easy|normal|hard|extreme|encore)\.length")
SCRIPT = re.compile(r"rom/script/[A-Za-z0-9_-]+\.dsc")


def _hash(data):
    return sha256(data).hexdigest()


def _metadata(db, pv):
    """Preserve byte values, including whitespace. No normalization or fallback language."""
    prefix = f"pv_{pv:03d}.".encode()
    table = defaultdict(dict)
    lengths, paths, lines = {}, {}, {}
    for n, raw in enumerate(db.splitlines(), 1):
        row = raw.removeprefix(b"\xef\xbb\xbf") if n == 1 else raw
        if not row.startswith(prefix):
            continue
        key, sep, value = row[len(prefix) :].partition(b"=")
        require(sep and b"\0" not in value, f"PV{pv} line {n}: malformed row")
        if match := LANGUAGE.fullmatch(key):
            lang, index = match[1].decode(), int(match[2])
            value.decode("utf-8")
            require(lang not in table[index], f"PV{pv} line {n}: duplicate {key!r}")
            table[index][lang] = value
            lines[index, lang] = n
        elif key.startswith(b"lyric"):
            raise ValueError(f"PV{pv} line {n}: unknown lyric field {key!r}")
        elif match := LENGTH.fullmatch(key):
            require(match[1] not in lengths and value.isdigit(), f"PV{pv} line {n}: bad length")
            lengths[match[1]] = int(value)
        elif match := SLOT.fullmatch(key):
            slot = match[1], int(match[2])
            require(slot not in paths, f"PV{pv} line {n}: duplicate chart")
            paths[slot] = value.decode("utf-8")
        elif key.endswith(b".script_file_name"):
            raise ValueError(f"PV{pv} line {n}: unknown chart field {key!r}")
    active = []
    for kind, size in lengths.items():
        require(size <= len(paths), f"PV{pv} {kind!r}: slot length exceeds declarations")
        for slot in range(size):
            path = paths.get((kind, slot))
            require(path and SCRIPT.fullmatch(path), f"PV{pv} {kind!r}[{slot}]: missing or unsafe path")
            active.append(path)
    require(all(kind in lengths for kind, _ in paths), f"PV{pv}: chart list missing length")
    return dict(table), lines, sorted(set(active))


def _events(data, source, *, reviewed_time=False):
    """Inspect the whole DSC before iterating FT words. Offsets point at lyric operands."""
    info = inspect_dsc(data, source=source, reviewed_time=reviewed_time)
    words = struct.unpack(f"<{len(data) // 4}i", data)
    events = []
    i, tick = 1, 0
    while i < len(words):
        op = words[i]
        if op == 1:
            tick = words[i + 1]
        elif op == 24:
            events.append(((i + 1) * 4, tick, words[i + 1], words[i + 2]))
        elif op == 34:
            raise ValueError(
                f"{source} +0x{i * 4:x}: EDIT_LYRIC uses different ID and duration semantics"
            )
        i += 1 + _ARGC[op]
    return info, events


def _aliases(table):
    ids = sorted(i for i in table if i)
    if not ids or ids[-1] <= LAST:
        return {i: i for i in ids}
    groups = defaultdict(list)
    for i in ids:
        groups[tuple(sorted(table[i].items()))].append(i)
    if len(groups) > LAST:
        return None
    free = iter(sorted(set(range(1, LAST + 1)) - {g[0] for g in groups.values()}))
    remap = {}
    for group in groups.values():
        target = group[0] if group[0] <= LAST else next(free)
        remap.update(dict.fromkeys(group, target))
    return remap


def _line_info(index, language, raw, line):
    # Measure where the old strlcpy boundary would fall, never produce a shortened value.
    split = len(raw) > LIMIT and raw[LIMIT] & 0xC0 == 0x80
    return {
        "index": index,
        "language": language,
        "line": line,
        "bytes": len(raw),
        "sha256": _hash(raw),
        "would_split_utf8": split,
    }


def _trace(events, table):
    """Fingerprint each event, including clears, color, order and every language."""
    proof = []
    for offset, tick, index, color in events:
        texts = {k: _hash(v) for k, v in table.get(index, {}).items()}
        proof.append([offset, tick, color, index == 0, texts])
    return _hash(canonical(proof))


def _analyze(db, pv, charts, table, lines, active):
    issues = []
    used = set()
    report = {
        "pv": pv,
        "source_sha256": _hash(db),
        "active": active,
        "languages": dict(Counter(lang for values in table.values() for lang in values)),
        "charts": {},
        "issues": issues,
    }
    if not active:
        issues.append("no active chart in this fragment")
    expected = set(active)
    for path in sorted(set(charts) ^ expected):
        issues.append(("missing active chart " if path in expected else "extra chart ") + path)
    for path in active:
        if path not in charts:
            continue
        try:
            info, events = _events(charts[path], path)
        except ValueError as exc:
            issues.append(str(exc))
            continue
        for offset, _, index, _ in events:
            used.add(index)
            if index and "lyric" not in table.get(index, {}):
                issues.append(f"{path} +0x{offset:x}: unresolved lyric {index}")
        report["charts"][path] = {
            "sha256": _hash(charts[path]),
            "header": info["header"],
            "dsc_review": info["review"],
            "events": events,
            "trace_sha256": _trace(events, table),
        }
    outside = sorted(i for i in table if i > LAST)
    long_lines = []
    for index, values in table.items():
        for lang, raw in values.items():
            if b"\\" in raw:
                issues.append(f"{lang}.{index:03d}: escape decoding requires review")
            if len(raw) > LIMIT:
                long_lines.append(_line_info(index, lang, raw, lines[index, lang]))
    aliases = _aliases(table)
    if aliases is None:
        issues.append("more than 149 distinct multilingual entries, including unused entries")
    report.update(
        {
            "ids": len(table),
            "used": sorted(used),
            "unused": sorted(set(table) - used),
            "untranslated_ids": {
                language: sorted(i for i in used if i and language not in table.get(i, {}))
                for language in ("lyric", "lyric_en", "lyric_ro", "lyric_cn")
            },
            "out_of_range": outside,
            "used_out_of_range": sorted(used.intersection(outside)),
            "overlong": long_lines,
            "mapping": aliases,
            "distinct_tuples": len({tuple(sorted(v.items())) for k, v in table.items() if k}),
            "used_overlong": [line for line in long_lines if line["index"] in used],
            "status": (
                "blocked"
                if issues
                else "long-buffer-required"
                if long_lines
                else "lossless-reindex"
                if outside
                else "within-bounds"
            ),
        }
    )
    return report


def analyze_lyrics(db: bytes, pv: int, charts: dict[str, bytes]) -> dict:
    """Audit all active normal-mode DSC files, keyed by logical rom/script/ paths."""
    return _analyze(db, pv, charts, *_metadata(db, pv))


def _rewrite(db, pv, charts, report, table, lines):
    # Duplicate indices may share one destination only for equal full byte tuples.
    # Keep every distinct tuple, including unreferenced entries. Never change index 0.
    remap = report["mapping"]
    reverse = {target: old for old, target in reversed(sorted(remap.items()))}
    by_line = {line: (idx, lang) for (idx, lang), line in lines.items()}
    original = db.splitlines(keepends=True)
    records, insert_at = [], []
    for n, (old, lang) in by_line.items():
        insert_at.append(n)
        target = remap.get(old, old)
        if old and reverse[target] != old:
            continue
        raw = original[n - 1].removeprefix(b"\xef\xbb\xbf")
        key = f"pv_{pv:03d}.{lang}.{target:03d}".encode()
        records.append((key, key + b"=" + raw.partition(b"=")[2]))
    raw = db
    if report["out_of_range"]:
        where = sorted(insert_at)
        require(where == list(range(where[0], where[-1] + 1)), "noncontiguous lyric block")
        prefix = b"\xef\xbb\xbf" if where[0] == 1 and db.startswith(b"\xef\xbb\xbf") else b""
        block = [line for _, line in sorted(records)]
        require(all(x.endswith(b"\n") for x in block[:-1]), "incomplete lyric line after reorder")
        raw = (
            b"".join(original[: where[0] - 1])
            + prefix
            + b"".join(block)
            + b"".join(original[where[-1] :])
        )
    updated, _, paths = _metadata(raw, pv)
    require(
        paths == report["active"] and set(updated) == {remap.get(i, i) for i in table},
        "chart or metadata mismatch",
    )
    for index, values in table.items():
        require(updated[remap.get(index, index)] == values, f"lyric bytes changed: {index}")
    result = {}
    for path, data in charts.items():
        proof = report["charts"][path]
        modified = bytearray(data)
        for offset, _, index, _ in proof["events"]:
            if index:
                struct.pack_into("<i", modified, offset, remap[index])
        output = bytes(modified)
        _, after = _events(output, path)
        require(_trace(after, updated) == proof["trace_sha256"], f"{path}: lyric trace changed")
        require(len(after) == len(proof["events"]), f"{path}: event count changed")
        for old, new in zip(proof["events"], after):
            require(new[2] == remap.get(old[2], old[2]), f"{path}: ID mismatch")
            struct.pack_into("<i", modified, new[0], old[2])
        require(modified == data, f"{path}: non-lyric DSC changes")
        proof["output_sha256"] = _hash(output)
        result[path] = output
    report["output_sha256"] = _hash(raw)
    report["event_equivalence"] = True
    return raw, result, report


def convert_lyrics(db: bytes, pv: int, charts: dict[str, bytes]):
    """Strict native-limit conversion. Returns (database, charts, audit); fails closed."""
    table, lines, paths = _metadata(db, pv)
    report = _analyze(db, pv, charts, table, lines, paths)
    require(not report["issues"], f"PV{pv}: {report['issues'][:3]}")
    require(
        not report["overlong"], f"PV{pv}: 75-byte limit exceeded, needs a separate renderer experiment"
    )
    if report["out_of_range"]:
        for raw in db.removeprefix(b"\xef\xbb\xbf").splitlines():
            match = re.fullmatch(rb"pv_(\d+)\..*\.script_file_name=(.*)", raw)
            if match and int(match[1]) != pv:
                require(match[2].decode() not in charts, f"PV{pv}: another PV shares a chart")
    return _rewrite(db, pv, charts, report, table, lines)


def _buffer_model(report, table):
    """Model a bounded redirected destination. Nothing is installed or patched."""
    largest = max((len(v) for group in table.values() for v in group.values()), default=0)
    capacity = max(LIMIT + 1, largest + 1)
    require(capacity <= 257, "outside studied <=256-byte UTF-8 rendering branch")
    counts = Counter()
    for chart in report["charts"].values():
        for _, _, index, _ in chart["events"]:
            for language, value in table.get(index, {}).items():
                # A redirect would supply x19 and w2 together at +0x1730b4.
                # Model +0x174748 consuming that same buffer, never a sliced scalar.
                output = bytearray(capacity)
                output[: len(value)] = value
                wire = bytes(output).partition(b"\0")[0]
                require(
                    wire == value and wire.decode("utf-8").encode("utf-8") == value,
                    "invalid lyric buffer model",
                )
                if len(value) > LIMIT:
                    counts[language] += 1
    return {
        "capacity_including_nul": capacity,
        "redirected_language_events": dict(counts),
        "status": "model-only-no-guest-execution",
    }


def simulate_lyrics(db: bytes, pv: int, charts: dict[str, bytes]) -> dict:
    """Model index remapping plus a larger buffer. Return evidence, never a pack."""
    table, lines, paths = _metadata(db, pv)
    report = _analyze(db, pv, charts, table, lines, paths)
    require(not report["issues"], f"PV{pv}: {report['issues'][:3]}")
    _rewrite(db, pv, charts, report, table, lines)
    report["buffer_experiment"] = _buffer_model(report, table)
    return report


def _version():
    data = (NS / "code/updated/exefs/main").read_bytes()
    require(
        _hash(data) == "fd61b057421968e121cbf22801f1898e6599daea1f50db10601be8e8bf5682ce"
        and data[64:96].hex() == "e2c90615267660a5a9d164454fdc99ca1c348268000000000000000000000000"
        and data[:4] == b"NSO0"
        and not (data[12] & 1),
        "unexpected JP main",
    )
    entry, rva, size = struct.unpack_from("<III", data, 16)
    evidence = {
        0x1878D0: "08ef97524800a072606a68f8b1adff97",
        0x4B7140: "082440a91f0109ebe00000540a0140b9",
        0x172FA0: "ff4301d1f65702a9f44f03a9fd7b04a9",
        0x1730B0: "82098052e00313aa0696fb97e8234039",
        0x174748: "e10315aafd7b42a9f44f41a9f50743f87e250114",
        0x2178C0: "f50f1df8f44f01a9fd7b02a9fd830091",
        0x2177D0: "fc57bda9f44f01a9fd7b02a9fd830091",
    }
    for off, pattern in evidence.items():
        start = entry + off - rva
        require(
            rva <= off < rva + size and data.startswith(bytes.fromhex(pattern), start),
            f"JP main +{off:#x}: unexpected original bytes",
        )
    return {
        "sha256": _hash(data),
        "build": data[64:96].hex(),
        "observed": {hex(off): pattern for off, pattern in evidence.items()},
    }


def _scan(folder, pv, data, external_ids):
    entry = {"pack": folder.name, "pv": pv, "status": "blocked", "external_rows": pv in external_ids}
    try:
        table, lines, active = _metadata(data, pv)
        charts = {}
        for path in active:
            candidate = folder / path
            if candidate.is_file():
                check_plain(candidate.parent)
                check_plain(candidate)
                charts[path] = candidate.read_bytes()
        entry.update(_analyze(data, pv, charts, table, lines, active))
        if entry["issues"]:
            return entry
        if entry["out_of_range"] or entry["overlong"]:
            # No experimental data files are published. Prove the two steps separately.
            _rewrite(data, pv, charts, entry, table, lines)
            entry["buffer_experiment"] = _buffer_model(entry, table)
        if entry["external_rows"]:
            entry["issues"].append("other rom/lyrics.txt rows for same PV: precedence unknown")
            entry["status"] = "blocked"
    except (ValueError, OSError) as exc:
        entry["status"] = "blocked"
        entry.setdefault("issues", []).append(str(exc))
    return entry


def run():
    main = _version()
    rows, external = [], {}
    raw_rows = []
    for db in sorted(STEAM.glob("Eden*/rom/mod_pv_db.txt")):
        folder = db.parent.parent
        for path in (folder, db.parent, db):
            check_plain(path)
        data = db.read_bytes()
        # Count native-limit exposure independently of malformed chart declarations.
        for n, row in enumerate(data.removeprefix(b"\xef\xbb\xbf").splitlines(), 1):
            match = re.fullmatch(rb"pv_([0-9]+)\.(lyric(?:_en|_ro|_cn)?)\.([0-9]+)=(.*)", row)
            if not match:
                continue
            pv, lang, idx, value = int(match[1]), match[2].decode(), int(match[3]), match[4]
            value.decode("utf8")
            raw_rows.append({"pack": folder.name, "pv": pv, **_line_info(idx, lang, value, n)})
        other = db.with_name("lyrics.txt")
        ids = set()
        if other.is_file():
            check_plain(other)
            raw = other.read_bytes()
            ids = {int(x) for x in re.findall(rb"(?m)^pv_(\d+)\.", raw.removeprefix(b"\xef\xbb\xbf"))}
            external[folder.name] = {"sha256": _hash(raw), "ids": sorted(ids)}
        songs = sorted(
            {int(x) for x in re.findall(rb"(?m)^pv_(\d+)\.", data.removeprefix(b"\xef\xbb\xbf"))}
        )
        for pv in songs:
            rows.append(_scan(folder, pv, data, ids))
    require(rows, "no Eden catalogs found")
    packs = [r for r in rows if r["pack"].endswith("Pack")]
    summary = {}
    for name, group in (("eden", rows), ("song_packs", packs)):
        raw = [r for r in raw_rows if name == "eden" or r["pack"].endswith("Pack")]
        over = [r for r in raw if r["bytes"] > LIMIT]
        summary[name] = {
            "packages": len({row["pack"] for row in group}),
            "records": len(group),
            "status": Counter(r["status"] for r in group),
            "raw_rows": Counter(r["language"] for r in raw),
            "raw_overlong": Counter(r["language"] for r in over),
            "raw_overlong_songs": len({(r["pack"], r["pv"]) for r in over}),
            "raw_split_risk": sum(r["would_split_utf8"] for r in over),
            "raw_jp_overlong_songs": len(
                {(r["pack"], r["pv"]) for r in over if r["language"] == "lyric"}
            ),
            "charts_scanned": sum(len(r.get("charts", {})) for r in group),
            "events_scanned": sum(len(c["events"]) for r in group for c in r.get("charts", {}).values()),
            "above_149": [[r["pack"], r["pv"]] for r in group if r.get("out_of_range")],
            "overlong_rows": Counter(v["language"] for r in group for v in r.get("overlong", [])),
            "split_utf8_risk": sum(v["would_split_utf8"] for r in group for v in r.get("overlong", [])),
            "used_long_jp": sum(
                any(v["language"] == "lyric" for v in r.get("used_overlong", [])) for r in group
            ),
        }
    save(
        PRIVATE / "lyrics/probe.json",
        {
            "main": main,
            "summary": summary,
            "external": external,
            "catalogs": rows,
            "raw_findings": [r for r in raw_rows if r["bytes"] > LIMIT or r["index"] > LAST],
        },
    )
    print(summary)


if __name__ == "__main__":
    run()

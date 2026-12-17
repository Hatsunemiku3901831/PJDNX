"""Read-only verifier for the private Windows export. Python standard library only."""

import argparse
import hashlib
import json
import sys
import zipfile
from pathlib import Path, PurePosixPath

BLOCK = 2**20


def check(ok, message):
    if not ok:
        raise ValueError(message)


def sha(stream):
    h = hashlib.sha256()
    while chunk := stream.read(BLOCK):
        h.update(chunk)
    return h.hexdigest()


def verify_zip(path, files):
    with zipfile.ZipFile(path) as pack:
        entries = [e for e in pack.infolist() if not e.is_dir()]
        check(
            len(entries) == len(files) and {e.filename for e in entries} == files.keys(),
            f"{path.name}: missing, duplicate or extra files",
        )
        for item in entries:
            size, expected = files[item.filename]
            check(item.file_size == size, f"{item.filename}: length mismatch")
            with pack.open(item) as data:
                check(sha(data) == expected, f"{item.filename}: SHA-256 mismatch")


def verify_group(folder, expanded=None):
    report = json.loads((folder / "FILES.json").read_bytes())
    check(report["format"] == "pjd-windows-transfer/1", "unexpected transfer format")
    count = total = 0
    used = set()
    for name, files in report["archives"].items():
        check(Path(name).name == name and name.endswith(".zip"), "invalid archive name")
        for rel in files:
            path = PurePosixPath(rel)
            check(
                path.parts[0] in ("PJDIOS", "PJDAndroid")
                and ".." not in path.parts
                and "\\" not in rel
                and ":" not in rel,
                f"unexpected path {rel}",
            )
            check(rel.casefold() not in used, f"ambiguous file name {rel}")
            used.add(rel.casefold())
        if expanded is None:
            verify_zip(folder / name, files)
        else:
            for rel, (size, expected) in files.items():
                target = expanded / rel
                check(target.stat().st_size == size, f"{rel}: length mismatch")
                with target.open("rb") as data:
                    check(sha(data) == expected, f"{rel}: SHA-256 mismatch")
        count += len(files)
        length = sum(f[0] for f in files.values())
        total += length
        print(f"PASS {name}  {len(files):,} files  {length:,} B", flush=True)
    check(count == report["files"] and total == report["bytes"], "wrong totals")
    return report


def verify(folder, expanded=None):
    summary = json.loads((folder / "TRANSFER.json").read_bytes())
    expected_checks = {"Base/FILES.json", "Current/FILES.json", "verify.py", "README.md"}
    check(summary["checks"].keys() == expected_checks, "incomplete or unexpected transfer checks")
    for name, expected in summary["checks"].items():
        with (folder / name).open("rb") as f:
            check(sha(f) == expected, f"changed {name}")
    base = verify_group(folder / "Base", expanded)
    current = verify_group(folder / "Current", expanded)
    check(
        base["binding"] == current["binding"] == summary["binding"], "base and product identity mismatch"
    )
    result = current["product"]
    check(
        result == summary["product"] and result["manifest"] == summary["manifest"],
        "wrong product summary",
    )
    if expanded:
        mod = expanded / "PJDIOS/private/products/ensemble/MOD"
        expected = json.loads((mod / "manifest.json").read_bytes())["files"]
        actual = {p.relative_to(mod).as_posix() for p in mod.rglob("*") if p.is_file()}
        extra = actual - {"manifest.json"} - expected.keys()
        check(not extra, f"unexpected MOD files: {sorted(extra)[:3]}")
    print(
        f"PASS {result['songs']} new songs, {result['charts']} charts, {result['gm']} GM entries, "
        f"{base['files'] + current['files']:,} files. Offline cover experiment only."
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument(
        "--expanded", type=Path, help="Directory containing the two extracted top-level folders"
    )
    args = parser.parse_args()
    try:
        verify(args.folder, args.expanded)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as exc:
        sys.exit(f"FAIL: {exc}")

"""Offline inspect, backup and restore-to-new for JP 1.0.8 extension scores."""

import argparse
import hashlib
import json
import os
import re
import sqlite3
from pathlib import Path

from .common import PRIVATE

ROOT = PRIVATE / "score-backup"
SCHEMA = (
    "CREATE TABLE extension_jp108(song TEXT NOT NULL, revision TEXT NOT NULL, "
    "rules TEXT NOT NULL, mode INTEGER NOT NULL,data BLOB NOT NULL "
    "CHECK(typeof(data)='blob' AND length(data)=4592),"
    "PRIMARY KEY(song,revision,rules,mode)) WITHOUT ROWID"
)


def _normalize(sql):
    tokens = re.findall(r"'(?:''|[^'])*'|[A-Za-z_][A-Za-z_0-9]*|[0-9]+|[^\s]", sql)
    return tuple(t if t.startswith("'") else t.casefold() for t in tokens)


def _check_source(path):
    path = Path(path).resolve()
    if not path.is_file():
        raise ValueError("source is not a regular database file")
    for suffix in ("-wal", "-shm", "-journal"):
        if Path(str(path) + suffix).exists():
            raise ValueError("source has SQLite sidecars; close it and checkpoint before use")
    stat = path.stat()
    return path, (stat.st_size, stat.st_mtime_ns)


def _open_readonly(path):
    # Immutable is deliberately restricted to offline files. It avoids modifying the source,
    # but cannot safely observe an active writer or uncheckpointed WAL.
    return sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True)


def _confirm_source(path, stamp):
    _, after = _check_source(path)
    if after != stamp:
        raise ValueError("source changed during operation")


def _inspect(db):
    if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
        raise ValueError("database integrity check failed")
    if (
        db.execute("PRAGMA application_id").fetchone()[0] != 0
        or db.execute("PRAGMA user_version").fetchone()[0] != 0
    ):
        raise ValueError("unsupported database metadata")
    objects = db.execute(
        "SELECT type,name,sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%'"
    ).fetchall()
    if (
        len(objects) != 1
        or objects[0][0:2] != ("table", "extension_jp108")
        or not objects[0][2]
        or _normalize(objects[0][2]) != _normalize(SCHEMA)
    ):
        raise ValueError("unsupported extension schema")
    expected = [
        ("song", "TEXT", 1, 1),
        ("revision", "TEXT", 1, 2),
        ("rules", "TEXT", 1, 3),
        ("mode", "INTEGER", 1, 4),
        ("data", "BLOB", 1, 0),
    ]
    cols = db.execute("PRAGMA table_info(extension_jp108)").fetchall()
    if [(r[1], r[2].upper(), r[3], r[5]) for r in cols] != expected:
        raise ValueError("unsupported extension columns")
    count = 0
    modes = [0, 0, 0]
    fingerprint = hashlib.sha256()
    for song, revision, rules, mode, data in db.execute(
        "SELECT song,revision,rules,mode,data FROM extension_jp108 ORDER BY song,revision,rules,mode"
    ):
        if (
            not all(isinstance(x, str) and x and "\0" not in x for x in (song, revision, rules))
            or type(mode) is not int
            or mode not in (0, 1, 2)
            or not isinstance(data, bytes)
            or len(data) != 4592
        ):
            raise ValueError("invalid extension record")
        for x in (song, revision, rules):
            raw = x.encode("utf-8", errors="strict")
            fingerprint.update(len(raw).to_bytes(8, "big"))
            fingerprint.update(raw)
        fingerprint.update(bytes([mode]))
        fingerprint.update(data)
        count += 1
        modes[mode] += 1
    return {
        "format": "extension-jp108/1",
        "integrity": "ok",
        "records": count,
        "modes": {"standard": modes[0], "practice": modes[1], "autoplay": modes[2]},
    }, fingerprint.digest()


def inspect(path):
    path, stamp = _check_source(path)
    db = _open_readonly(path)
    try:
        db.execute("BEGIN")
        summary, _ = _inspect(db)
        db.rollback()
        _confirm_source(path, stamp)
        return summary
    finally:
        db.close()


def copy_new(source, destination):
    """Offline SQLite backup to an exclusively-created local path; never overwrite."""
    dest = Path(destination)
    ROOT.mkdir(parents=True, exist_ok=True)
    if not dest.parent.resolve().is_relative_to(ROOT.resolve()):
        raise ValueError("destination must be inside private/score-backup")
    if not dest.parent.is_dir():
        raise ValueError("destination parent missing")
    source, stamp = _check_source(source)
    src = _open_readonly(source)
    created = False
    try:
        src.execute("BEGIN")
        summary, source_fingerprint = _inspect(src)
        try:
            fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            raise ValueError("destination already exists") from None
        created = True
        os.close(fd)
        out = sqlite3.connect(dest.resolve().as_uri() + "?mode=rw", uri=True)
        try:
            src.backup(out)
            out_summary, out_fingerprint = _inspect(out)
            if (out_summary, out_fingerprint) != (summary, source_fingerprint):
                raise ValueError("backup verification failed")
        finally:
            out.close()
        src.rollback()
        _confirm_source(source, stamp)
        return summary
    except BaseException:
        if created:
            dest.unlink(missing_ok=True)
        raise
    finally:
        src.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="operation", required=True)
    check = sub.add_parser("inspect")
    check.add_argument("source", type=Path)
    for action in ("backup", "restore"):
        p = sub.add_parser(action)
        p.add_argument("source", type=Path)
        p.add_argument("destination", type=Path)
    args = parser.parse_args()
    try:
        result = (
            inspect(args.source)
            if args.operation == "inspect"
            else copy_new(args.source, args.destination)
        )
    except (ValueError, OSError, sqlite3.Error, UnicodeError) as exc:
        # SQLite errors can contain data or paths: print only known fixed validation messages.
        message = str(exc) if type(exc) is ValueError else "I/O or SQLite error"
        parser.exit(2, f"error: {message}\n")
    print(json.dumps(result, ensure_ascii=True, sort_keys=True))


if __name__ == "__main__":
    main()

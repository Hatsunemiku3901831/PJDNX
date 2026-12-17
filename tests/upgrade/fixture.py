"""Build and verify upgrade fixtures; only reads the pinned synthetic DB and catalogs."""

import hashlib
import json
import re
import shutil
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OLD = ROOT / "private/history/ensemble130"
NEW = ROOT / "private/products/ensemble/MOD"
SESSION = ROOT / "private/binding/data"
SOURCE = ROOT / "private/binding/run.OjWv9SqI/synthetic.db"
SOURCE_HASH = "a7b1b0266999728f8b603d52ce38e33151730c32cfdc3fc4f4bf26c0c8f47079"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def rows(db):
    with sqlite3.connect(db.resolve().as_uri() + "?mode=ro", uri=True) as c:
        assert c.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        return {
            (a, b, c, d): e
            for a, b, c, d, e in c.execute("SELECT song,revision,rules,mode,data FROM extension_jp108")
        }


def catalog(root, binding):
    manifest = (root / "manifest.json").read_bytes()
    session = json.loads((binding / "session.json").read_bytes())
    data = (root / "catalog/songs.json").read_bytes()
    doc = json.loads(manifest)
    assert session["manifest"] == digest(manifest) and doc["files"]["catalog/songs.json"][
        "sha256"
    ] == digest(data)
    assert session["mode"] == "standard"
    out = []
    for song in json.loads(data):
        charts = sorted((v["difficulty"], v["edition"], v["revision"]) for v in song["charts"].values())
        rev = digest(
            json.dumps(charts, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
        )
        assert re.fullmatch("[a-z0-9_-]+/pv-[0-9]+", song["key"])
        out.append((song["slot"], song["key"], rev))
    assert (
        len(out) == session["extra"]
        and len({s[0] for s in out}) == len(out)
        and len({s[1] for s in out}) == len(out)
    )
    base = None
    if (binding / "bound.inc").exists():
        raw = (binding / "bound.inc").read_bytes()
        assert session["generated"] == digest(raw)
        inc = raw.decode("ascii")
        roster = inc  # The 130-song reference still has its embedded table.
        if "catalogHeader" in session:
            header = (binding / "pjd_eden_catalog.h").read_bytes()
            assert session["catalogHeader"] == digest(header)
            roster = header.decode("ascii")
        entries = re.findall(r'\{\s*(\d+),\s*"([a-z0-9_/-]+)",\s*"([0-9a-f]{64})"\s*\}', roster)
        assert [(int(a), b, c) for a, b, c in entries] == out
        native = re.search(r"jp_base\[\]\s*=\s*\{([^}]+)\}", inc)
        base = [int(x.strip()) for x in native[1].split(",")]
        assert len(base) == session["base"] == 221 and len(set(base)) == 221
    return session, out, base, digest(manifest), digest(data)


def main():
    action, work = sys.argv[1], Path(sys.argv[2]).resolve()
    assert work.is_relative_to((ROOT / "private/upgrade").resolve())
    oldroot = OLD / "products/ensemble/MOD"
    oldbinding = OLD / "binding/data"
    os, old, base, om, oc = catalog(oldroot, oldbinding)
    ns, new, nbase, nm, nc = catalog(NEW, SESSION)
    assert (
        os["scoreRules"] == ns["scoreRules"]
        and os["base"] == 221
        and nbase is not None
        and len(old) == 130
        and len(new) >= len(old)
    )
    if base is not None:
        assert base == nbase
    base = nbase
    oldmap = {key: rev for _, key, rev in old}
    newmap = {key: rev for _, key, rev in new}
    assert all(newmap.get(key) == rev for key, rev in oldmap.items()), "old identity or revision changed"
    assert digest(SOURCE.read_bytes()) == SOURCE_HASH
    original = rows(SOURCE)
    assert len(original) == 130 and {(k[0], k[1]) for k in original} == set(oldmap.items())
    assert all(k[2] == os["scoreRules"] and k[3] == 0 and len(v) == 4592 for k, v in original.items())
    signature = {
        "old_manifest": om,
        "old_catalog": oc,
        "new_manifest": nm,
        "new_catalog": nc,
        "old_session": digest((oldbinding / "session.json").read_bytes()),
        "new_session": digest((SESSION / "session.json").read_bytes()),
        "old_count": len(old),
        "new_count": len(new),
        "rules": os["scoreRules"],
        "source": SOURCE_HASH,
    }
    if action == "prepare":
        shutil.copyfile(SOURCE, work / "reference.db")
        shutil.copyfile(SOURCE, work / "test.db")
        for name, items in [("old", old), ("new", new)]:
            lines = ["rules\t" + os["scoreRules"]] + ["base\t" + str(v) for v in base]
            lines += [f"song\t{slot}\t{key}\t{rev}\t{int(key in oldmap)}" for slot, key, rev in items]
            (work / (name + ".tsv")).write_text("\n".join(lines) + "\n", encoding="ascii")
        (work / "inputs.json").write_text(json.dumps(signature, indent=2) + "\n", encoding="utf8")
        print("fixtures", len(old), "->", len(new), "add", len(new) - len(old))
    elif action == "verify":
        assert signature == json.loads((work / "inputs.json").read_bytes()), (
            "catalog changed during run; retry after Joint"
        )
        assert rows(work / "reference.db") == original
        final = rows(work / "test.db")
        assert all(final.get(k) == v for k, v in original.items()), "old payload changed"
        assert len(final) == len(new) and all(
            (key, rev, os["scoreRules"], 0) in final for _, key, rev in new
        )
        (work / "readback.json").write_text(
            json.dumps(
                {
                    "inputs": signature,
                    "old_rows_byte_identical": len(original),
                    "final_rows": len(final),
                },
                indent=2,
            )
            + "\n",
            encoding="utf8",
        )
        from pjdios.common import save

        save(ROOT / "private/upgrade/latest.json", json.loads((work / "readback.json").read_bytes()))
        print("PASS SQL byte equality:", len(original), "old; final rows:", len(final))
    else:
        raise ValueError("expected prepare or verify")


if __name__ == "__main__":
    main()

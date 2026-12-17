"""Generate score identities and observer tables for the current fixed roster."""

import hashlib
import re
import struct

from . import features, lyric_hooks, score_hooks
from .common import (
    INDEX,
    INDEX_HASH,
    ROMFS, source,
    PRIVATE,
    digest,
    read,
    require,
    save,
    stage,
    validate_nx,
)
from .fixed import BUILD, MOD, fingerprint, validate_output
from .songs.catalog import LIST
from .songs.pvlist import list_ids, unpack_list

OUT = PRIVATE / "binding/data"


def score_policy(active, *, deployed=False):
    hooks = features.HOOKS if deployed else {"scoreHook": False}
    require(
        active["mode"] == "standard"
        and active["autoplay"] is False
        and active["judgment"] == "unchanged"
        and active["offlineTestOnly"] is True
        and all(active.get(k) == v for k, v in hooks.items()),
        "unexpected product rules",
    )
    # Graphics and roster changes cannot orphan a score. Song and revision are
    # separate columns in the extension schema.
    return fingerprint(
        dict(
            main=score_hooks.MAIN_SHA,
            **features.PLAY,
            layout=features.CONFIG["scoreLayout"],
        )
    )


def deployment_catalog(mod, manifest):
    """Bind the staged roster independently of historical PC readback reports."""
    from .check_catalog import check_menu

    doc = read(mod / "manifest.json")
    require(digest(mod / "manifest.json") == manifest, "unexpected deployment manifest")
    active = read(mod / "rules/active.json")
    rows = read(mod / "catalog/songs.json")
    require(doc["files"]["catalog/songs.json"]["sha256"] == digest(mod / "catalog/songs.json")
            and doc["rules"] == fingerprint(active), "changed catalog or hooks")
    songs = [song_identity(row) for row in rows]
    slots = {slot for slot, _, _ in songs}
    require((songs or (doc.get("extension", {}).get("base") == "jp" and doc["packs"] == []))
            and len(slots) == len(songs) == len({key for _, key, _ in songs}),
            "empty or duplicate song registration")
    original = ROMFS / LIST
    require(digest(INDEX) == INDEX_HASH and digest(original) == next(
        r["sha256"] for r in read(INDEX)["files"] if r["path"] == "game/romfs/" + LIST),
        "JP selection table changed")
    _, count = check_menu(original.read_bytes(), (mod / "romfs" / LIST).read_bytes(), slots)
    require(count == 221, "wrong JP roster")
    return rows, songs, score_policy(active, deployed=True)


def catalog():
    root = BUILD / "ensemble/MOD"
    latest = read(MOD / "reports/ensemble-readback.json")
    checked = validate_output(root, latest["manifest"])
    report = read(MOD / "reports/modules-readback.json")
    require(report["manifest"] == latest["parent"], "stale song test")
    require(digest(INDEX) == INDEX_HASH, "wrong JP index")
    relative = "game/romfs/" + LIST
    raw = source(relative).read_bytes()
    require(
        hashlib.sha256(raw).hexdigest()
        == next(f["sha256"] for f in read(INDEX)["files"] if f["path"] == relative),
        "JP selection table changed",
    )
    base, entries = bind_roster(read(root / "catalog/songs.json"), report, raw)
    rules = score_policy(read(root / "rules/active.json"))
    return latest["manifest"], checked["rules"], rules, base, entries


def song_identity(row):
    key = row["key"]
    require(re.fullmatch(r"[a-z0-9_-]+/pv-[0-9]+", key), f"invalid song identity: {key}")
    revision = fingerprint(
        sorted((c["difficulty"], c["edition"], c["revision"]) for c in row["charts"].values())
    )
    return row["slot"], key, revision


def bind_roster(rows, report, raw):
    identities = {r["key"]: r for r in report["entries"]}
    entries = []
    for row in rows:
        slot, key, revision = song_identity(row)
        require(
            slot == identities[key]["slot"]
            and identities[key]["revision"] == revision,
            "invalid identity or revision",
        )
        entries.append((slot, key, revision))
    base = sorted(list_ids(unpack_list(raw)))
    require(
        len(base) == report["gmBefore"]
        and len(base) + len(entries) == report["gmAfter"]
        and len(set(base) | {x[0] for x in entries}) == report["gmAfter"],
        "wrong joined song list",
    )
    return base, entries


def observers():
    location = lyric_hooks.OUT / "combined"
    summary = read(location / "report.json")
    root = location / "rewrite"
    blob = (root / "main.patched.bin").read_bytes()
    require(
        hashlib.sha256(blob).hexdigest() == summary["rewrite"]["main_sha256"]
        and digest(root / "modules.o") == read(root / "trial.json")["object"],
        "wrong observer program",
    )
    return observer_program(root, blob, score_hooks.sites() + lyric_hooks.sites(),
                            summary["rewrite"]["replay"])


def observer_program(root, blob, expected, evidence=None):
    """Read the actual dispatch instructions and return sites for isolated execution."""
    layout = dict(
        row[2:].split(maxsplit=1)
        for row in (root / "main.fixups.tsv").read_text().splitlines()
        if row.startswith("# ")
    )
    rows = [line.split("\t") for line in (root / "main.gates.tsv").read_text().splitlines()]
    proof = lyric_hooks.check_replay(blob, layout, rows, expected)
    if evidence is not None:
        require(proof == evidence, "changed observer entries")
    data = []
    for row in proof:
        off, start, ret = [int(row[k], 0) for k in ("site", "entry", "ret")]
        pos = int(layout["FILE_IMAGE_LEN"], 0) + start - int(layout["PATCH_OFF"], 0)
        require(
            ret - start == 32 and 0 < off < 0x200000 and -0x2000000 <= start < -0x1F00000,
            "outside the measured observer region",
        )
        arm = struct.unpack("<12I", blob[off : off + 4] + blob[pos : pos + 44])
        data.append((off, start, ret, row["event"], arm))
    return data, int(layout["KEY_PAGE_OFF"], 0), int(layout["KEY_KGATE_IDX"]), digest(root / "modules.o")


def catalog_header(manifest, obj, policy, songs, *, chart_masks=None):
    """A data-only C catalog independent of the synthetic replay machinery."""
    body = [
        "/* Private JP 1.0.8 fixed roster. Do not distribute. */",
        "#ifndef PJD_EDEN_CATALOG_H",
        "#define PJD_EDEN_CATALOG_H",
        '#include "extension.h"',
        f'#define PJD_EDEN_MAIN_BUILD "{score_hooks.BUILD}"',
        f'#define PJD_EDEN_MANIFEST_SHA256 "{manifest}"',
        f'#define PJD_EDEN_OBJECT_SHA256 "{obj}"',
        f'#define PJD_EDEN_SCORE_RULES "{policy}"',
        "static const pjd_ext_song pjd_eden_extra[] = {",
    ]
    for slot, key, revision in songs:
        body.append(f'  {{ {slot}, "{key}", "{revision}" }},')
    body.append("};")
    if chart_masks is not None:
        extra, native = chart_masks
        body.append("#define PJD_CHART_MASKS 1")
        body.append("static const uint8_t pjd_extra_masks[] = {" +
                    ", ".join(str(extra[key]) for _, key, _ in songs) + "};")
        body.append("static const uint8_t pjd_native_masks[] = {" +
                    ", ".join(f"[{pv}]={mask}" for pv, mask in sorted(native.items())) + "};")
    body.append("#endif")
    return "\n".join(body) + "\n"


def binding_text(base, gates, page, idx):
    body = [
        "/* Local fixture only. Do not distribute. */",
        f"#define KGATE_INDEX {idx}",
        f"#define PAGE_OFFSET 0x{page:x}ULL",
        "static const int32_t jp_base[] = {" + ", ".join(map(str, base)) + "};",
        "static const Gate observers[] = {",
    ]
    for site, entry, ret, param, words in gates:
        body.append(
            "  { %d, %d, %d, %d, { %s } },"
            % (site, entry, ret, param, ", ".join("0x%08xu" % word for word in words))
        )
    body.append("};")
    return "\n".join(body) + "\n"


def generate():
    validate_nx()
    manifest, rules, policy, base, songs = catalog()
    gates, page, idx, obj = observers()
    with stage(OUT) as dest:
        path = dest / "bound.inc"
        path.write_bytes(binding_text(base, gates, page, idx).encode("ascii"))
        header = dest / "pjd_eden_catalog.h"
        header.write_bytes(catalog_header(manifest, obj, policy, songs).encode("ascii"))
        save(
            dest / "session.json",
            dict(
                format="windows-ensemble-binding/1",
                manifest=manifest,
                object=obj,
                productRules=rules,
                scoreRules=policy,
                base=len(base),
                extra=len(songs),
                observers=len(gates),
                generated=digest(path),
                catalogHeader=digest(header),
                mode="standard",
                scope="isolated synthetic session, no game boot",
            ),
        )
    print(
        f"Bound {len(gates)} observers and {len(base)} + {len(songs)} song identities, standard rules only"
    )


if __name__ == "__main__":
    generate()

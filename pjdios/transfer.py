"""Build a private local Windows handoff without source installs, keys, saves or PC plugins."""

import argparse
import hashlib
import shutil
import zipfile
from pathlib import Path

from tools.verify_transfer import verify_group

from .common import (
    DLC,
    INDEX,
    INDEX_HASH,
    NX,
    MAC_PIN,
    PRIVATE,
    ROOT,
    TITLE,
    VERSION,
    check_plain,
    digest,
    inventory,
    read,
    require,
    save,
    stage,
    validate_nx,
)

OUTPUT = PRIVATE / "transfer"
IMAGES = PRIVATE / "nx/images"
BASE = "PJDIOS/private/nx/images/"
NX_PREFIX = "PJDIOS/native/runtime/"
PRODUCT = PRIVATE / "products/ensemble/MOD"


def identity():
    return dict(
        title=TITLE,
        version=VERSION,
        index=INDEX_HASH,
        nxnative=MAC_PIN,
        images=digest(IMAGES / "readback.json"),
    )


def write_zip(path, sources):
    """Record SHA-256 of the exact input stream copied into each ZIP64 member."""
    records = {}
    with zipfile.ZipFile(path, "w", allowZip64=True) as archive:
        for name, (source, expected) in sorted(sources.items()):
            check_plain(source)
            size = source.stat().st_size
            z = zipfile.ZipInfo(name)
            z.file_size = size
            z.create_system = 3
            z.external_attr = (0o100755 if name.endswith(".sh") or source.stat().st_mode & 0o111 else 0o100644) << 16
            z.compress_type = zipfile.ZIP_DEFLATED if size < 1024 * 1024 else zipfile.ZIP_STORED
            h = hashlib.sha256()
            with (
                source.open("rb") as incoming,
                archive.open(z, "w", force_zip64=size >= 2**31 - 1) as target,
            ):
                while chunk := incoming.read(2**20):
                    target.write(chunk)
                    h.update(chunk)
            value = h.hexdigest()
            require(expected is None or value == expected, f"unexpected input hash {name}")
            records[name] = [size, value]
            if size >= 400_000_000:
                print(f"Copied {name} ({size:,} B)", flush=True)
    return records


def upstream_zip(out):
    validate_nx()
    sources = {NX_PREFIX + name: (NX / name, None) for name in inventory(NX)
               if "__pycache__" not in name and not name.endswith(".DS_Store")}
    require(NX_PREFIX + "LICENSE" in sources, "missing runtime license")
    return write_zip(out, sources)


def group_manifest(folder, archives, **extra):
    rows = [row for files in archives.values() for row in files.values()]
    save(
        folder / "FILES.json",
        dict(
            format="pjd-windows-transfer/1",
            binding=identity(),
            archives=archives,
            files=len(rows),
            bytes=sum(row[0] for row in rows),
            **extra,
        ),
    )
    verify_group(folder)


def build_base():
    require(digest(INDEX) == INDEX_HASH, "unexpected source index")
    vfs = read(PRIVATE / "vfs/full/result.json")
    images = read(IMAGES / "readback.json")
    expected_paths = {
        "extract/v524288/RomFS.img",
        *("aoc/" + str(int(k, 16) - int(TITLE, 16) - 4096) + ".img" for k in DLC),
    }
    require(
        vfs["index"] == INDEX_HASH
        and vfs["imageReport"] == identity()["images"]
        and images.keys() == expected_paths == vfs["images"].keys(),
        "unverified base or DLC",
    )
    sources = {BASE + k: (IMAGES / k, v["sha256"]) for k, v in images.items()}
    prefix = "code/updated/exefs/"
    exe = {
        r["path"][len(prefix) :]: r["sha256"]
        for r in read(INDEX)["files"]
        if r["path"].startswith(prefix)
    }
    require(len(exe) == 7, "wrong ExeFS set")
    for name, value in exe.items():
        rel = "extract/v524288/ExeFS/" + name
        sources[BASE + rel] = (IMAGES / rel, value)
    sources["PJDIOS/private/jp108/pjd-content.index.json"] = (INDEX, INDEX_HASH)
    for rel in ("nx/images/readback.json", "nx/verified.json", "vfs/full/result.json"):
        sources["PJDIOS/private/" + rel] = (PRIVATE / rel, None)
    with stage(OUTPUT / "Base") as folder:
        code = upstream_zip(folder / "02-PJDIOS-runtime.zip")
        content = write_zip(folder / "01-JP108.zip", sources)
        group_manifest(folder, {"01-JP108.zip": content, "02-PJDIOS-runtime.zip": code})


def project_item(sources, path, expected=None):
    path = ROOT / path
    name = "PJDIOS/" + path.relative_to(ROOT).as_posix()
    require(name not in sources, f"duplicate export {name}")
    sources[name] = (path, expected)


def project_files():
    result = {}
    for rel in (
        "IOS_A1_INTEGRATION.md",
        "IOS_NXNATIVE_MOD_OPTIONS.md",
        "EDAN_EXTENSION.md",
        "ROUTE3_MOD_ARCHITECTURE.md",
    ):
        destination = "PJDAndroid/docs/" + rel
        result[destination] = (PRIVATE / "legacy-docs" / rel, None)
    for f in [*ROOT.glob("*.md"), ROOT / ".gitignore", ROOT / ".gitattributes"]:
        project_item(result, f)
    # Only current Windows work. Leave the frozen platform-specific handoff alone.
    for f in (ROOT / "PROJECT").rglob("*.md"):
        if f.name != "APPLE.md":
            project_item(result, f)
    for folder in (
        "native/eden",
        "features/long-lyrics/native",
        "features/song-limit/native",
        "features/song-limit/scores",
        "profiles",
        "pjdios",
        "tools",
        "tests",
    ):
        for f in sorted((ROOT / folder).rglob("*")):
            if "__pycache__" in f.parts or f.name in ("apple.py", "mac_build.py") or not f.is_file():
                continue
            require(
                f == ROOT / "profiles" / TITLE / "features.json"
                or f.suffix.lower() in {
                    ".h",
                    ".py",
                    ".html",
                    ".cjs",
                    ".hxx",
                    ".md",
                    ".tsv",
                    ".txt",
                    ".c",
                    ".cpp",
                    ".ps1",
                    ".sh",
                },
                f"inspect before exporting new source type {f}",
            )
            project_item(result, f)
    for folder in (
        "nx/patched",
        "nx/embed",
        "nx/split",
        "extension/profile",
        "extension/rewrite",
        "lyric-hooks/combined",
        "shader-probe/result",
    ):
        for rel in inventory(PRIVATE / folder):
            p = PRIVATE / folder / rel
            if p.suffix.lower() in {
                ".sha256",
                ".tsv",
                ".json",
                ".o",
                ".s",
                ".bin",
                ".py",
                ".spv",
                ".metal",
            }:
                project_item(result, p)
    for rel in (
        "nx/modules.json",
        "nx/0100F3100DA46000_survey/survey.md",
        "arm64/replay.json",
        "probe/windows-results.json",
        "shader-review/report.json",
        "scores/sqlite.zip",
    ):
        project_item(result, PRIVATE / rel)
    return result


def checked_product():
    from .fixed import validate_output
    from .verify_outputs import verify_objects, verify_shaders

    verify_objects()
    verify_shaders()
    base = read(OUTPUT / "Base/FILES.json")
    require(base["binding"] == identity(), "rerun TransferBase for this version")
    final = read(PRIVATE / "MOD/reports/ensemble-readback.json")
    doc = validate_output(PRODUCT, final["manifest"])
    modules = read(PRIVATE / "MOD/reports/modules-readback.json")
    require(
        modules["manifest"] == final["parent"] and doc["coreAudio"]["parent"] == final["parent"],
        "old parent catalog",
    )
    evidence = [
        read(PRIVATE / path)
        for path in (
            "binding/data/session.json",
            "probe/source-parity.json",
            "lyric-runtime/product.json",
            "MOD/reports/ensemble-audio.json",
            "vfs/hle/result.json",
            "windows-report/records.json",
        )
    ]
    require(all(r["manifest"] == final["manifest"] for r in evidence), "stale local test report")
    session, sources, lyrics, audio, mounted, pages = evidence
    frames = read(PRIVATE / "probe/jacket-readback.json")
    require(
        frames["manifest"] == final["manifest"] and frames["samples"] == len(doc["packs"]) * 3,
        "rerun Sources to confirm the static movies",
    )
    require(
        read(PRIVATE / "core-review/audit.json")["ensemble"] == final["manifest"]
        and sources["counts"]["physicsPairs"] == 7
        and sources["counts"]["motionMembers"] == 2912,
        "rerun Sources for Core and selected garment data",
    )
    upgrade = read(PRIVATE / "upgrade/latest.json")
    require(
        upgrade["inputs"]["new_manifest"] == final["manifest"]
        and upgrade["inputs"]["new_session"] == digest(PRIVATE / "binding/data/session.json")
        and upgrade["old_rows_byte_identical"] == 130,
        "rerun Upgrade",
    )
    require(
        session["object"] == digest(PRIVATE / "lyric-hooks/combined/rewrite/modules.o")
        and session["generated"] == digest(PRIVATE / "binding/data/bound.inc")
        and session["catalogHeader"] == digest(PRIVATE / "binding/data/pjd_eden_catalog.h")
        and session["productRules"] == doc["rules"],
        "stale observer binding",
    )
    require(
        mounted["imageReport"] == base["binding"]["images"]
        and mounted["mounts"] == 21
        and mounted["overlayFiles"] == sum(name.startswith("romfs/") for name in doc["files"])
        and mounted["entries"] == digest(PRIVATE / "vfs/hle/read.tsv"),
        "stale merged view",
    )
    stats = modules["stats"]
    count = stats["songs"]
    require(
        count == len(sources["songs"]) == len(doc["packs"]) == upgrade["final_rows"] == session["extra"]
        and stats["charts"] == lyrics["counts"]["charts"] == audio["summary"]["charts"]
        and not audio["beforeLastTarget"]
        and pages["songsManifest"] == modules["manifest"],
        "transfer counts",
    )
    rules = read(PRODUCT / "rules/active.json")
    require(
        rules["offlineTestOnly"]
        and rules["judgment"] == "unchanged"
        and rules["mode"] == "standard"
        and not rules["scoreHook"]
        and not rules["autoplay"],
        "unexpected game rules",
    )
    return doc, dict(
        manifest=final["manifest"],
        songs=count,
        charts=stats["charts"],
        gm=modules["gmAfter"],
        targets=stats["targets"],
        mainAndAlternateTracks=audio["summary"]["tracks"],
        coreVoices=len(final["voices"]),
        dlc=len(DLC),
        parentBytes=modules["bytes"],
        productBytes=final["bytes"],
        productFiles=final["files"],
        visibleFiles=mounted["files"],
    )


def mod_files(doc, summary):
    result = {}
    project_item(result, PRODUCT / "manifest.json", summary["manifest"])
    for name, info in doc["files"].items():
        project_item(result, PRODUCT / name, info["sha256"])
    for name in ("index.html", "listen.html", "remaining.tsv", "records.json"):
        project_item(result, PRIVATE / "windows-report" / name)
    for row in read(PRODUCT / "catalog/songs.json"):
        pv = row["key"].split("/pv-")[1]
        for name in ("preview.png", "report.json"):
            project_item(result, PRIVATE / "media" / pv / name)
    for rel in (
        "MOD/selection.json",
        "MOD/experiments/ensemble.json",
        "MOD/experiments/modules.json",
        "MOD/experiments/extended.json",
        "MOD/experiments/expanded.json",
        "MOD/reports/modules-readback.tsv",
        "MOD/reports/modules-readback.json",
        "MOD/reports/ensemble-readback.json",
        "MOD/reports/ensemble-audio.json",
        "MOD/reports/extended-readback.json",
        "binding/data/session.json",
        "binding/data/pjd_eden_catalog.h",
        "binding/data/bound.inc",
        "lyric-runtime/product.json",
        "probe/source-parity.json",
        "vfs/hle/result.json",
        "vfs/hle/read.tsv",
        "vfs/hle/LICENSE-NXNative",
        "upgrade/latest.json",
        "module-test/evidence.json",
        "garment-physics/report.json",
        "core-review/audit.json",
        "core-review/rea.json",
        "MOD/reports/xpack-readback.tsv",
        "eden-remaining/IMPLICIT.md",
        "eden-remaining/MIKUDAYO.md",
        "eden-remaining/report.json",
        "eden-remaining/mikudayo.json",
        "edit-review/PV1521.md",
        "edit-review/REVIEW.md",
        "edit-review/evidence.json",
        "edit-review/pv1521.json",
        "scenes/report.json",
        "controls/report.json",
        "probe/jacket-readback.json",
        "eligibility/report.json",
        "module-slots/report.json",
        "eden/compat.json",
        "eden/dsc_compat.json",
        "eden/geometry.json",
        "eden/voice.json",
        "voices/analysis.json",
        "voices/tails.json",
        "history/ensemble130/probe/repeat-after.json",
        "history/ensemble130/vfs/hle/result.json",
        "scenes/f2nd.json",
        "scenes/x-pack.json",
        "echo-alignment/report.json",
        "rewind-review/evidence.json",
        "lyric-gaps/report.json",
    ):
        project_item(result, PRIVATE / rel)
    repeat = PRIVATE / "probe/repeat-after.json"
    if repeat.is_file():
        evidence = read(repeat)
        if (
            not evidence["changed"]
            and evidence["after"]["products/ensemble/MOD/manifest.json"] == summary["manifest"]
        ):
            project_item(result, repeat)
    return result


def ready_files(doc):
    from .fixed import fingerprint
    from .module_assets import READY

    result = {}
    for choice in doc["packs"]:
        part = PRIVATE / "MOD/ready/songs" / choice["id"]
        descriptions = {k: read(part / k) for k in ("files.json", "pack.json", "songs.json")}
        require(fingerprint(descriptions) == choice["lock"], f"stale pack {part.name}")
        for k, meta in descriptions["files.json"].items():
            project_item(result, part / k, meta["sha256"])
        for k in descriptions:
            project_item(result, part / k)
    assets = read(READY / "pack.json")
    require(fingerprint(assets) == doc["assets"], "wrong ready costume pack")
    project_item(result, READY / "pack.json")
    for k, expected in assets["files"].items():
        project_item(result, READY / k, expected)
    voices = PRIVATE / "MOD/ready/assets/eden-core-voices-full"
    require(
        fingerprint(read(voices / "voices.json")) == doc["coreAudio"]["voices"],
        "wrong Core voice selection",
    )
    project_item(result, voices / "voices.json")
    for name, meta in doc["files"].items():
        if name.startswith("romfs/rom_switch/rom/sound/song/") and (voices / Path(name).name).is_file():
            project_item(result, voices / Path(name).name, meta["sha256"])
    require(len([v for v, _ in result.values() if v.parent == voices]) == 11, "incomplete Core voices")
    return result


def build_current():
    doc, summary = checked_product()
    with stage(OUTPUT / "Current") as folder:
        archives = {}
        for name, files in (
            ("03-Project.zip", project_files()),
            ("04-Eden.zip", mod_files(doc, summary)),
            ("05-Ready.zip", ready_files(doc)),
        ):
            print(f"Writing {name} with {len(files)} files", flush=True)
            archives[name] = write_zip(folder / name, files)
        group_manifest(folder, archives, product=summary)
    shutil.copyfile(ROOT / "tools/verify_transfer.py", OUTPUT / "verify.py")
    shutil.copyfile(ROOT / "PROJECT/workspace/history/TRANSFER.md", OUTPUT / "README.md")
    checks = {
        n: digest(OUTPUT / n)
        for n in ("Base/FILES.json", "Current/FILES.json", "verify.py", "README.md")
    }
    save(
        OUTPUT / "TRANSFER.json",
        dict(binding=identity(), manifest=summary["manifest"], product=summary, checks=checks),
    )
    # A destination with a SHA-256 tool can also compare the ZIP files before extraction.
    hashes = {**checks, "TRANSFER.json": digest(OUTPUT / "TRANSFER.json")}
    for group in ("Base", "Current"):
        for filename in read(OUTPUT / group / "FILES.json")["archives"]:
            relative = f"{group}/{filename}"
            hashes[relative] = digest(OUTPUT / relative)
    (OUTPUT / "SHA256SUMS").write_text(
        "".join(f"{value} *{name}\n" for name, value in sorted(hashes.items())),
        encoding="ascii",
        newline="\n",
    )
    print("Local export", OUTPUT, summary)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("group", choices=["base", "current"])
    args = parser.parse_args()
    if args.group == "base":
        build_base()
    else:
        build_current()

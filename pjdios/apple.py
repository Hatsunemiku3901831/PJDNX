"""Stage JP host inputs. The legacy portable kit is separate from current iOS builds."""
import io
import os
import json
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

from .common import (DLC, INDEX, INDEX_HASH, MODULES, JP, NX, MAC_PIN, PRIVATE, PROFILE, ROOT, TITLE,
                     digest, inventory, read, require, save, stage, validate_nx)
from .fixed import BUILD, fingerprint, payload_files, record, validate_output

KIT = PRIVATE / "apple/PJDIOS"
CONTROLS = {
    "control.nacp": ("control.nacp", "10e57ccd422670976e205d88ea87e032971352136160fb3feec807e041c46b42"),
    "icon_Japanese.dat": ("icon.jpg", "53ed3434cbb351d25af6f584fd1310376a5db6f10997dc582ac9487dbc2b7320"),
}
IOS = "dm/ios/Sources/"


def once(src, a, b):
    require(src.count(a) == 1, f"unexpected upstream source: {a}")
    return src.replace(a, b)


def devmods_sources(*, ios):
    root = ROOT / "native/apple/devmods"
    folders = {"host": "dm/host/", "nvn": "dm/gfx/nvn/"}
    if ios:
        folders["ios"] = IOS
    return {dest + name: (root / folder / name).read_text()
            for folder, dest in folders.items() for name in sorted(inventory(root / folder))}


def devmods_project(text, *, package, base):
    text = once(text, 'SWIFT_ACTIVE_COMPILATION_CONDITIONS: "${PJD_SWIFT_FLAGS}"',
                'SWIFT_ACTIVE_COMPILATION_CONDITIONS: "${PJD_SWIFT_FLAGS} PJD_DEVMODS"')
    flags = "OTHER_CFLAGS: $(inherited) -mcpu=apple-m1"
    text = once(text, flags, flags + " -DPJD_DEVMODS=1")
    targets = "targets:\n  DmIOS:"
    text = once(text, targets, f"packages:\n  PJDModKit:\n    path: {package}\n" + targets)
    sqlite = "      - sdk: libsqlite3.tbd"
    text = once(text, sqlite, sqlite + "\n      - package: PJDModKit")
    main = "      - path: Gen/main/main.c"
    text = once(text, main, f"      - path: {base}\n        type: folder\n        buildPhase: resources\n" + main)
    properties = "      properties:"
    text = once(text, properties, properties +
                '\n        BGTaskSchedulerPermittedIdentifiers: ["$(PRODUCT_BUNDLE_IDENTIFIER).modimport"]')
    in_place = "        LSSupportsOpeningDocumentsInPlace: true"
    return once(text, in_place, in_place + """
        CFBundleDocumentTypes:
          - CFBundleTypeName: MOD 压缩包
            CFBundleTypeRole: Viewer
            LSHandlerRank: Alternate
            LSItemContentTypes: [public.zip-archive, org.7-zip.7-zip-archive, com.rarlab.rar-archive]
        UTImportedTypeDeclarations:
          - UTTypeIdentifier: com.rarlab.rar-archive
            UTTypeDescription: RAR 压缩包
            UTTypeConformsTo: [public.data, public.archive]
            UTTypeTagSpecification:
              public.filename-extension: [rar]
              public.mime-type: [application/vnd.rar]""")


def host_changes():
    """Only per-workspace inputs. Fixed host adaptations live in native/runtime."""
    files = {IOS + "PJDA1.m": (ROOT / "native/apple/PJDA1.m").read_text()}
    files["dm/games/" + TITLE + "/game.tsv"] = (PROFILE / "game.tsv").read_text("utf-8")
    files["dm/games/" + TITLE + "/pso_manifest.tsv"] = "# No device prewarm recording yet.\n"
    return files


def source_archive(out):
    edits = host_changes()
    for name in ("scores.h", "scores.c"):
        edits[IOS + name] = (ROOT / "features/song-limit/scores" / name).read_text()
    with tarfile.open(out / "nxnative.tar", "w") as dst:
        for name in sorted(inventory(NX)):
            if "__pycache__" not in name and not name.endswith(".DS_Store"):
                dst.add(NX / name, arcname=name)
        for name, source in edits.items():
            data = source.encode("utf-8")
            member = tarfile.TarInfo(name)
            member.size = len(data)
            dst.addfile(member, io.BytesIO(data))
    return dict.fromkeys(edits, "new")


def base_images(out):
    source = PRIVATE / "nx/images"
    report = read(source / "readback.json")
    names = {"extract/v524288/RomFS.img"} | {
        f"aoc/{int(k, 16) - int(TITLE, 16) - 4096}.img" for k in DLC}
    require(set(report) == names, "missing verified images")
    require(digest(INDEX) == INDEX_HASH, "unexpected index")
    original = {r["path"]: r["sha256"] for r in read(INDEX)["files"]}
    names.update(f"extract/v524288/ExeFS/{p}" for p in (*MODULES, "main.npdm", "rtld"))
    for name in sorted(names):
        dest = out / "images" / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        previous = KIT / "images" / name
        if name.endswith(".img") and previous.is_file() and not previous.is_symlink() and (
                digest(previous) == report[name]["sha256"]):
            # A published transport owns independent data. Reuse it across kit refreshes only.
            try:
                os.link(previous, dest)
            except OSError:
                shutil.copyfile(source / name, dest)
        else:
            shutil.copyfile(source / name, dest)
        if name.endswith(".img"):
            require(digest(dest) == report[name]["sha256"], f"stale image {name}, regenerate images")
        else:
            require(digest(dest) == original["code/updated/exefs/" + dest.name], f"stale NSO {name}")
    for name, (filename, expected) in CONTROLS.items():
        require(digest(JP / filename) == expected, f"unrecognized control metadata {name}")
        shutil.copyfile(JP / filename, out / "images/extract/v524288" / filename)


def scores_variant(out):
    """Opt-in only. No extensions or control-flow gates in either comparison build."""
    from .score_hooks import BUILD as bid, MAIN_SHA, OUT, sites
    from .score_hooks import verify_words, load_main
    verify_words(load_main())
    trial = read(OUT / "rewrite/trial.json")
    previous = read(OUT / "profile/sites.json")
    require(previous["main_sha256"] == MAIN_SHA and previous["build"] == bid and
            previous["sites"] == [list(row) for row in sites()] and
            trial["object"] == digest(OUT / "rewrite/modules.o"), "rerun score_hooks --trial-rewrite")
    dest = out / "variants/scores"
    mod = dest / "MOD"
    shutil.copytree(out / "variants/selected/MOD", mod)
    rules = read(mod / "rules/active.json")
    rules["scoreHook"] = "jp108-records-v1"
    save(mod / "rules/active.json", rules)
    doc = read(mod / "manifest.json")
    doc.update(purpose="extension-test", files=payload_files(mod), rules=fingerprint(rules))
    save(mod / "manifest.json", doc)
    validate_output(mod)
    rows = []
    for song in read(mod / "catalog/songs.json"):
        revision = fingerprint(sorted((c["difficulty"], c["edition"], c["revision"])
                                      for c in song["charts"].values()))
        require(re.fullmatch("[a-z0-9_/-]+", song["key"]) and type(song["slot"]) is int and
                0 < song["slot"] < 1000, "unexpected score registration")
        rows.append("    {%d, %s, \"%s\"}," % (song["slot"], json.dumps(song["key"]), revision))
    require(rows, "extension must have a catalog")
    glue = dest / "changes/dm"
    for folder in ("host", "ios/Sources", "games/" + TITLE):
        (glue / folder).mkdir(parents=True)
    (glue / "host/PJDRegistration.h").write_text(
        '#include "extension.h"\n#define PJD_RULE_SHA "' + doc["rules"] +
        '"\nstatic const pjd_ext_song pjd_songs[] = {\n' + "\n".join(rows) + "\n};\n",
        encoding="utf-8", newline="\n")
    (glue / "games" / TITLE / "patches.py").write_text(
        f"OBS = {{{bid[:32]!r}: {sites()!r}}}\n", encoding="utf-8", newline="\n")
    main = (NX / "dm/host/main.c").read_text("utf-8")
    main = once(main, '#include "dm.h"', '#include "dm.h"\n#include "PJDInstall.h"')
    call = "    load_modules(argv[1], names, n);"
    main = once(main, call, call + "\n    pjd_attach_records();")
    (glue / "host/main.c").write_text(main, encoding="utf-8", newline="\n")
    shutil.copyfile(ROOT / "native/apple/PJDInstall.h", glue / "host/PJDInstall.h")
    for filename in ("host/extension.h", "ios/Sources/extension.h", "ios/Sources/extension.c"):
        shutil.copyfile(ROOT / "features/song-limit/native" / Path(filename).name, glue / filename)
    return {"manifest": digest(mod / "manifest.json"), "purpose": doc["purpose"],
            "gates": [[row[0], row[1]] for row in sites()]}


def export(out):
    validate_nx()
    require((NX / "scripts/build_ipa_from_nsp.py").is_file(),
            "Historical NSP kit exporter requires the old full source tree. Use python -B -m pjdios.ios instead.")
    changes = source_archive(out)
    shutil.copyfile(ROOT / "tools/mac_build.py", out / "build.py")
    shutil.copyfile(ROOT / "PROJECT/host/history/APPLE.md", out / "README.md")
    variants = {}
    for name in ("baseline", "selected"):
        source = BUILD / name / "MOD"
        doc = validate_output(source)
        require(doc["purpose"] == ("baseline" if name == "baseline" else "static-cover-test"),
                f"unexpected purpose: {name}")
        require(doc["profile"] == digest(PROFILE / "game.tsv"), f"stale profile: {name}")
        shutil.copytree(source, out / "variants" / name / "MOD")
        variants[name] = {"manifest": digest(source / "manifest.json"), "purpose": doc["purpose"]}
    variants["scores"] = scores_variant(out)
    print("Copying the 21 verified images to the portable kit...", flush=True)
    base_images(out)
    contents = {n: record(out / n) for n in sorted(inventory(out))}
    save(out / "kit.json", dict(title=TITLE, revision=MAC_PIN, variants=variants, files=contents, changes=changes))
    subprocess.run([sys.executable, "-B", out / "build.py", "verify"], check=True)


def main():
    if KIT.exists():
        existing = set(read(KIT / "kit.json")["files"]) | {"kit.json"}
        require(not (KIT / "local").exists() and not (set(inventory(KIT)) - existing),
                "Mac build or extra files present, refusing to replace this kit")
    with stage(KIT) as dest:
        export(dest)
    print("Portable Mac input:", KIT)


if __name__ == "__main__":
    main()

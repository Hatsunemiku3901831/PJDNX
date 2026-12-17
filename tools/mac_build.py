#!/usr/bin/env python3
"""Offline, self-contained Apple build driver. Run from the exported folder."""
import argparse
import hashlib
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TITLE = "0100F3100DA46000"
REV = "77c6b875b1cc80837d0b0037dfac2903ef96f58a"
DLC = [f"{n}.img" for n in (*range(1, 14), *range(16, 21), 23, 24)]


def need(ok, reason):
    if not ok:
        raise ValueError(reason)


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def verify_file(path, spec):
    need(path.is_file() and not path.is_symlink() and path.stat().st_size == spec["bytes"]
         and sha(path) == spec["sha256"], f"file differs: {path}")


def content(folder):
    result = set()
    for p in folder.rglob("*"):
        need(not p.is_symlink() and not (hasattr(p, "is_junction") and p.is_junction()),
             f"unexpected link: {p}")
        if p.is_file():
            result.add(p.relative_to(folder).as_posix())
    return result


def check_mod(root, spec):
    manifest = root / "manifest.json"
    need(sha(manifest) == spec["manifest"], f"wrong fixed manifest: {root}")
    doc = json.loads(manifest.read_bytes())
    need(doc["purpose"] == spec["purpose"] and doc["target"] == {"title": TITLE, "version": "1.0.8"},
         "incompatible fixed manifest")
    need(content(root) == {"manifest.json", *doc["files"]}, "unexpected MOD files")
    for name, info in doc["files"].items():
        need(name.startswith(("catalog/", "romfs/", "rules/")), f"foreign mount: {name}")
        verify_file(root / name, info)
    return doc


def verify():
    kit = json.loads((ROOT / "kit.json").read_bytes())
    need(kit["revision"] == REV and kit["title"] == TITLE, "wrong target or NXNative revision")
    found = {k for k in ("nxnative.tar", "build.py", "README.md")}
    for base in ("images", "variants"):
        found.update(f"{base}/{p}" for p in content(ROOT / base))
    need(found == set(kit["files"]), "unexpected or missing kit files")
    need({p.name for p in (ROOT / "images/aoc").iterdir()} == set(DLC), "wrong add-on indices")
    for name, info in kit["files"].items():
        verify_file(ROOT / name, info)
    for key, variant in kit["variants"].items():
        check_mod(ROOT / "variants" / key / "MOD", variant)
    print("Verified", len(found), "kit files, 1.0.8 and", len(DLC), "DLC", flush=True)
    return kit


def prepare_source(kit, variant):
    header = kit["variants"][variant]
    key = sha(ROOT / "kit.json")[:16]
    output = ROOT / "local" / variant / key
    source = output / "src"
    out = output / "images"
    if not source.exists():
        output.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=output) as tmp:
            staging = Path(tmp) / "tree"
            staging.mkdir()
            with tarfile.open(ROOT / "nxnative.tar") as t:
                need(all(m.isfile() or m.isdir() for m in t), "source tar contains links")
                t.extractall(staging, filter="data")
            (staging / ".nxnative-commit").write_text(REV[:12] + "+pjdios\n")
            if variant == "scores":
                shutil.copytree(ROOT / "variants/scores/changes", staging, dirs_exist_ok=True)
            shutil.copytree(ROOT / "variants" / variant / "MOD", staging / "dm/pjd/MOD")
            (staging / "dm/ios/Sources/PJDBuild.h").write_text(
                f'#define PJD_MANIFEST_SHA "{header["manifest"]}"\n'
                f'#define PJD_PURPOSE "{header["purpose"]}"\n'
                f'#define PJD_HAS_MOD {int(variant != "baseline")}\n'
                f'#define PJD_EXTENSION {int(variant == "scores")}\n'
                f'#define PJD_AOC_FILES "{" ".join(DLC)}"\n')
            staging.rename(source)
    check_mod(source / "dm/pjd/MOD", header)
    patches = source / "dm/games" / TITLE / "patches.py"
    need(patches.is_file() == (variant == "scores"), "score hooks must be isolated")
    if variant == "scores":
        for rel in content(ROOT / "variants/scores/changes"):
            verify_file(source / rel, kit["files"]["variants/scores/changes/" + rel])
    if not out.exists():
        with tempfile.TemporaryDirectory(dir=output) as tmp:
            temp_images = Path(tmp) / "images"
            # Use APFS clonefile for the large, read-only inputs. ExeFS and the work tree
            # remain independent from the transport, and new build products stay local.
            if sys.platform == "darwin":
                subprocess.run(["/bin/cp", "-cR", ROOT / "images", temp_images], check=True)
            else:
                shutil.copytree(ROOT / "images", temp_images)
            temp_images.rename(out)
    for folder in ("aoc", "extract"):
        need(content(out / folder) == content(ROOT / "images" / folder), f"stale {folder} input set")
    for name, spec in kit["files"].items():
        if name.startswith("images/"):
            verify_file(output / name, spec)
    return output, source, out


def check_app(app, kit, variant, identifier):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    need(info["CFBundleIdentifier"] == identifier and info["DMTitleID"] == TITLE and
         "DMPrewarmUploadURL" not in info, "unexpected app identity or upload endpoint")
    need(not any((app / p).exists() for p in ("mods", "romfs", "dm/env.txt", "dm/variant", "jit")),
         "foreign mount/configuration in application")
    need((app / "msl").is_dir() and any((app / "msl").iterdir()), "no shader libraries")
    need(content(app / "aoc") == set(DLC), "unexpected DLC files in application")
    check_mod(app / "MOD", kit["variants"][variant])
    gates = []
    for line in (app / "dm/main.gates.tsv").read_text().splitlines():
        fields = line.split("\t")
        if len(fields) >= 4 and fields[1] == "obs" and (int(fields[2]) & 255) == 18:
            gates.append([int(fields[3], 0), int(fields[2])])
    need(sorted(gates) == sorted(kit["variants"][variant].get("gates", [])), "unexpected score gates")
    verify_file(app / "romfs.img", kit["files"]["images/extract/v524288/RomFS.img"])
    for name in DLC:
        verify_file(app / "aoc" / name, kit["files"][f"images/aoc/{name}"])
    need((app / "embedded.mobileprovision").is_file(), "missing provisioning profile")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", app], check=True)


def ipa(app, path):
    # Development-signed application as one ZIP64 payload. Verify CRC before publishing.
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        output = Path(tmp) / path.name
        with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_STORED, allowZip64=True) as z:
            for rel in sorted(content(app)):
                z.write(app / rel, f"Payload/{app.name}/{rel}")
        with zipfile.ZipFile(output) as z:
            need(z.testzip() is None, "IPA readback failed")
        os.replace(output, path)
    checksum = sha(path)
    print("Verified IPA:", path, checksum)
    return checksum


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["verify", "prepare", "sign"])
    parser.add_argument("--variant", default="baseline", choices=["baseline", "selected", "scores"])
    parser.add_argument("--team", help="existing Xcode development team ID")
    parser.add_argument("--prefix", default="local.pjdios", help="bundle ID prefix for the team")
    args = parser.parse_args()
    need(sys.version_info >= (3, 12), "use Python 3.12+")
    kit = verify()
    if args.action == "verify":
        return
    need(sys.platform == "darwin" and platform.machine() == "arm64", "requires Apple Silicon macOS")
    for tool in ("xcodebuild", "xcodegen", "xcrun"):
        need(shutil.which(tool), "missing " + tool)
    need(args.action != "sign" or args.team, "sign requires --team")
    need(not args.team or re.fullmatch(r"[A-Z0-9]{10}", args.team), "invalid team ID")
    need(re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", args.prefix), "invalid bundle prefix")
    identifier = args.prefix + ".m39." + args.variant
    label = "PJDIOS " + {"baseline": "JP", "selected": "Cover Test", "scores": "Save Test"}[args.variant]
    work, src, images = prepare_source(kit, args.variant)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("DM_", "DMSH_")) and
           k not in ("GAME", "XLATE", "IOSOUT", "PYTHONPATH", "PROGRAMS_TSV", "SPIRV_CROSS")}
    env.update(PYTHONDONTWRITEBYTECODE="1", DM_PREWARM_UPLOAD_URL="", DM_NETWORK="off",
               DM_SAVED_CHOICES="0", DM_LAUNCHER="0")
    cmd = [sys.executable, "-B", src / "scripts/build_ipa_from_nsp.py", images, "--prepare-xcode",
           "--platform", "ios", "--expect-title-id", TITLE, "--package", "v524288", "--romfs", "bundle",
           "--app-name", label, "--bundle-id", identifier, "--language", "ja", "--gpu", "none",
           "--no-show-fps", "--keep-extracted", "--xcode-workspace", work / "PJDIOS.xcworkspace"]
    if args.team:
        cmd.extend(["--team-id", args.team])
    subprocess.run(cmd, cwd=src, env=env, check=True)
    project = images / "xcode/DmIOS.xcodeproj"
    need((project / "project.pbxproj").is_file(), "missing Xcode project")
    print("Generated", project)
    if args.action == "sign":
        derived = work / "derived"
        subprocess.run(["xcodebuild", "-project", project, "-scheme", f"{label} ({TITLE})",
                        "-configuration", "Release", "-destination", "generic/platform=iOS",
                        "-derivedDataPath", derived, f"DM_XCODE_OUTPUT_ROOT={derived}",
                        f"SYMROOT={derived}/Build/Products", f"OBJROOT={derived}/Build/Intermediates.noindex",
                        "DEVELOPMENT_TEAM=" + args.team, "build"],
                       cwd=src, env=env, check=True)
        app = derived / "Build/Products/Release-iphoneos/DmIOS.app"
        check_app(app, kit, args.variant, identifier)
        ipa(app, work / f"PJDIOS-{args.variant}.ipa")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit("PJDIOS: " + str(error))

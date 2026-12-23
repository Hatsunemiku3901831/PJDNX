"""Prepare, link and check a private, fixed JP 1.0.8 iOS build from Mac outputs."""

import argparse
import json
from datetime import UTC, datetime
import os
import plistlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

from . import apple, cn_font, cover, eden_preset, embed, features, ios_pad, mac_arm, mac_session, metal
from .common import (
    BUNDLE_PREFIX, GAME, LANGUAGE, LOCK, MAC_PIN, MODULES, PACKAGE, ROOT, TITLE, VERSION, WORK,
    digest, inventory, read, require, runtime_id, save, stage, tool_env, validate_mac_nx,
)
from .fixed import fingerprint, record, validate_output
from .mac_product import PRODUCTS, expected, prepare
from .mac_inputs import AOC, IMAGE_INDEX, ROM, clone, export_nx, images, prepare_images

OUT = WORK / "mac/ios"
DIVA = LOCK["app"]
GRAPHICS = metal.ROOT / "result"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["inputs", "prepare", "build", "sign", "verify", "ipa"])
    parser.add_argument("--variant", choices=PRODUCTS, default="baseline")
    parser.add_argument("--prefix", default=BUNDLE_PREFIX)
    parser.add_argument("--team", default=os.getenv("PJD_TEAM"))
    parser.add_argument("--provision", action="store_true", help="authorize Xcode provisioning updates")
    parser.add_argument("--device", help="target UDID for provisioning or signature verification")
    args = parser.parse_args()
    require(not args.provision or args.action == "sign", "--provision requires sign")
    require(not args.device or args.provision or args.action in ("verify", "ipa"),
            "a device build requires explicit provisioning")
    validate_mac_nx()
    require(re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", args.prefix), "invalid prefix")
    require(not args.team or re.fullmatch("[A-Z0-9]{10}", args.team), "invalid team ID")
    require(args.action != "sign" or args.team, "pass --team or set PJD_TEAM for local signing")
    variant = args.variant
    work = OUT / variant
    identifier = f"{args.prefix}.{variant}"
    arm = mac_session.rewrite(variant)
    if args.action == "inputs":
        inputs(work, variant)
        return
    proof = validate_artifacts(arm, variant)
    if args.action in ("prepare", "build", "sign"):
        env = prepare_project(work, arm, variant, identifier, args.team)
        if args.action == "prepare":
            print(work / "xcode/DmIOS.xcodeproj")
            return
        compile_app(work, env, variant, args)
    app = work / "derived/Build/Products/Release-iphoneos/DmIOS.app"
    signed = args.action in ("sign", "ipa") or bool(args.device) or (app / "embedded.mobileprovision").is_file()
    verify_build(work, app, arm, variant, identifier, proof, signed, args.device)
    if args.action == "ipa":
        from tools.mac_build import ipa
        ipa(app, work / f"PJDIOS-{variant}.ipa")


def prepare_project(work, arm, variant, identifier, team, *, expansion=None):
    inputs(work, variant, expansion=expansion)
    env = environment(work, arm, variant, identifier, team, expansion=expansion)
    run(work, env, "prepare", ["/bin/bash", work / "src/dm/ios/tools/build_ipa.sh", "--prepare-xcode"])
    return env


def verify_build(work, app, arm, variant, identifier, proof, signed, device, *, devmods=False):
    verify_app(app, arm, variant, identifier, proof, signed, devmods=devmods)
    if signed:
        proof["provisioning"] = provisioning(app, identifier, device)
    proof["bytes"] = sum((app / rel).stat().st_size for rel in inventory(app))
    save(work / "verified.json", dict(proof, bundle=identifier, language=LANGUAGE, signed=signed,
                                     executable=digest(app / "DmIOS"), variant=variant))
    print("Verified", app, "signed" if signed else "unsigned", flush=True)


def provisioning(app, identifier, device):
    """Check effective entitlements and profile without copying developer or device IDs to reports."""
    profile = plistlib.loads(subprocess.check_output(
        ["security", "cms", "-D", "-i", app / "embedded.mobileprovision"], stderr=subprocess.DEVNULL))
    signed = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--xml", "--entitlements", "-", app], stderr=subprocess.DEVNULL))
    registered = profile["ProvisionedDevices"]
    require(not device or device in registered, "test device is absent from the development profile")
    expiry = profile["ExpirationDate"].replace(tzinfo=UTC)
    require(expiry > datetime.now(UTC), "expired development profile")
    allowed = profile["Entitlements"]
    require(signed["application-identifier"] == allowed["application-identifier"] and
            signed["application-identifier"].partition(".")[2] == identifier and
            signed["com.apple.developer.team-identifier"] in profile["TeamIdentifier"],
            "development profile does not match the signed app")
    require(signed.get("get-task-allow") is True and allowed.get("get-task-allow") is True,
            "missing development entitlement: get-task-allow")
    require("com.apple.developer.kernel.increased-memory-limit" not in signed,
            "signed app must omit increased-memory-limit to use the default memory limit")
    return dict(expires=expiry.isoformat(), registered=len(registered),
                deviceChecked=bool(device), increasedMemory=False)


def inputs(work, variant, *, expansion=None):
    mod = expansion.mod if expansion else prepare(variant)
    doc = read(mod / "manifest.json")
    count = len(doc["packs"])
    manifest = digest(mod / "manifest.json")
    edits = apple.host_changes()
    combined = variant == "ensemble"
    if count and not combined:
        edits.update(cn_font.host_sources(mod))
    if combined:
        edits.update(mac_session.session_sources(mod, ios=True, expansion=expansion))
    edits[apple.IOS + "PJDBuild.h"] = build_header(manifest, doc, count, combined)
    with stage(work / "src") as src:
        export_nx(src)
        if expansion and expansion.device:
            clone(expansion.base, src / "dm/pjd/DeviceBase")
            project = "dm/ios/project.yml"
            edits[project] = apple.devmods_project((src / project).read_text(), package=ROOT / "native/modkit",
                                                   base=work / "src/dm/pjd/DeviceBase")
        for rel, text in edits.items():
            (src / rel).parent.mkdir(parents=True, exist_ok=True)
            (src / rel).write_text(text, encoding="utf-8", newline="\n")
        clone(mod, src / "dm/pjd/MOD")
        save(src / "pjdios.json", dict(upstream=MAC_PIN, runtime=runtime_id(), manifest=manifest,
                                       edits={p: digest(src / p) for p in sorted(edits)}))
    prepare_images(work / "data")
    print("Staged", variant, "with", len(AOC) + 1, "images and", count, "additional songs", flush=True)


def build_header(manifest, doc, count, combined):
    presentation = ""
    if combined:
        presentation = f'#define PJD_FUNCTION_MODS "{fingerprint(features.MODS)}"\n'
        env = features.REGISTRIES[doc.get("extension", {}).get("spriteSetBits", 12)].env
        presentation += "".join(f'#define PJD_{key} {json.dumps(str(value), ensure_ascii=False)}\n' for key, value in env.items())
        presentation += '#define PJD_ENV_KEYS "' + " ".join(env) + '"\n'
        presentation += '#define PJD_SET_ENV (' + " || ".join(
            f'setenv("{key}", PJD_{key}, 1)' for key in env) + ')\n'
    return (f'#define PJD_MANIFEST_SHA "{manifest}"\n'
            f'#define PJD_VERSION "{VERSION}"\n'
            f'#define PJD_PACKAGE "{PACKAGE}"\n'
            f'#define PJD_PURPOSE "{doc["purpose"]}"\n'
            f'#define PJD_HAS_MOD {int(combined or count > 0)}\n'
            f'#define PJD_EXTENSION {int(combined)}\n'
            f'#define PJD_ENSEMBLE {int(combined)}\n'
            f'#define PJD_AOC_FILES "{" ".join(AOC)}"\n' + presentation)


def validate_artifacts(arm, variant, *, expansion=None):
    require(arm == mac_session.rewrite(variant, expansion=expansion), "sprite reader does not match the product")
    report = mac_session.check_rewrite(arm, variant)
    gfx = read(GRAPHICS / "report.json")
    require(gfx["upstream"] == MAC_PIN and not gfx["sources_only"] and gfx["chain"] == metal.CHAIN and
            gfx["stages"] == {"vs": 404, "ps": 404}, "wrong Metal build")
    for rel, sha in gfx["sha256"].items():
        require(digest(GRAPHICS / rel) == sha, f"changed Metal artifact: {rel}")
    require(gfx["sha256"][TITLE + "/game.tsv"] == digest(GAME / "game.tsv"), "wrong profile")
    return dict(upstream=MAC_PIN, runtime=runtime_id(), object=report["object"], shader=gfx["sha256"][f"ios/b-{metal.CHAIN}.img"],
                manifest=expansion.manifest if expansion else expected(variant),
                imageIndex=IMAGE_INDEX, chain=metal.CHAIN)


def environment(work, arm, variant, identifier, team, *, expansion=None):
    env = {k: v for k, v in tool_env().items() if not k.startswith("DMSH_")
           and k not in ("PROGRAMS_TSV", "SDKROOT", "V", "IOSOUT", "FONT_PY", "STD_FONT")}
    env.update(GAME=TITLE, W=str(work), DM_GAMES_DIR=str(work / "src/dm/games"), GFXAPI="nvn",
               DM_PYTHON=sys.executable, PATCHED=str(arm), MSL_IOS=str(GRAPHICS / "ios"),
               ROMFS=str(work / "data" / ROM), AOC=str(work / "data/aoc"),
               DM_XCODE_DERIVED_DATA=str(work / "derived"), DM_APP_VERSION=VERSION, DM_ENTITLEMENTS="",
               DM_DISPLAY_NAME=DIVA if expansion and expansion.device else PRODUCTS[variant][0],
               DM_BUNDLE_ID=identifier, DM_LANG=LANGUAGE,
               DM_LAUNCHER="0", DM_NETWORK="off", DM_SAVED_CHOICES="0", DM_PSO_GPUS="none",
               PJD_RUNTIME_ID=runtime_id(), PJD_BUILD_NUMBER=ios_pad.BUILD_NUMBER if variant == "ensemble" else VERSION,
               PJD_SWIFT_FLAGS="PJD_ENSEMBLE" if variant == "ensemble" else "",
               PATH=f"{Path(sys.executable).parent}:{env['PATH']}")
    if team:
        env["DM_TEAM_ID"] = team
    for path in (GRAPHICS / TITLE).glob("*.tsv"):
        shutil.copyfile(path, work / "src/dm/games" / TITLE / path.name)
    return env


def run(work, env, name, cmd):
    log = work / f"{name}.log"
    print(name, "→", log, flush=True)
    with log.open("wb") as stream:
        status = subprocess.run(cmd, cwd=work / "src", env=env, stdout=stream, stderr=subprocess.STDOUT)
    require(status.returncode == 0, f"{name} failed: {log}")


def compile_app(work, env, variant, args):
    destination = f"platform=iOS,id={args.device}" if args.device else "generic/platform=iOS"
    cmd = ["xcodebuild", "-project", work / "xcode/DmIOS.xcodeproj", "-scheme",
           f"{env['DM_DISPLAY_NAME']} ({TITLE})", "-configuration", "Release",
           "-destination", destination, "-derivedDataPath", work / "derived",
           "-jobs", "6", "ONLY_ACTIVE_ARCH=YES", "ARCHS=arm64"]
    sign = args.action == "sign"
    if args.provision:
        cmd.append("-allowProvisioningUpdates")
    if args.device:
        cmd.append("-allowProvisioningDeviceRegistration")
    if not sign:
        cmd.extend(["CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY="])
    run(work, env, "sign" if sign else "build", [*cmd, "build"])


def verify_app(app, arm, variant, identifier, proof, signed, *, devmods=False):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if variant == "ensemble":
        require(info.get("CADisableMinimumFrameDurationOnPhone") is True,
                "iPhone ProMotion is disabled")
        require(info["CFBundleVersion"] == ios_pad.BUILD_NUMBER and info["PJDPadLayoutVersion"] == 1
                and LANGUAGE in info["CFBundleLocalizations"], "wrong EDAN control layout or language")
    require(info["CFBundleIdentifier"] == identifier and info["DMTitleID"] == TITLE and
            info["CFBundleShortVersionString"] == VERSION and info["DMChain"] == proof["chain"] and
            info["DMLanguage"] == LANGUAGE and info["CFBundleDisplayName"] == (DIVA if devmods else PRODUCTS[variant][0]) and
            info["DMCommit"] == proof["runtime"] and "DMPrewarmUploadURL" not in info,
            "wrong app identity or embedded endpoint")
    settings = read(app / "dm/launcher.json")["settings"]
    require([s["default"] for s in settings if s["env"] == "DM_LANG"] == [LANGUAGE],
            "launcher language differs from the bundle")
    require(not any((app / rel).exists() for rel in
                    ("mods", "romfs", "dm/env.txt", "dm/variant", "dm/pso_manifest.tsv.gz", "jit")),
            "foreign mount, prewarm or runtime settings")
    doc = validate_output(app / "MOD", proof["manifest"])
    if devmods or "extension" in doc:
        wide = arm in (mac_arm.WIDE, mac_arm.TIMED_WIDE, mac_arm.DEVICE)
        bits = doc["extension"]["spriteSetBits"]
        from_jp = doc["extension"].get("base") == "jp"
        start = 0 if from_jp else PRODUCTS["ensemble"][1]
        slots = [p["slot"] for p in doc["packs"][start:]]
        previews = doc["extension"].get("modulePreviews", 0)
        expected_wide = devmods or cover.wide_sprites(len(slots) + previews, from_jp=from_jp)
        require(bits == (13 if wide else 12) and wide == expected_wide, "安装包内的精灵表和读取器版本不匹配")
        sprites = cover.check_extension(app / "MOD/romfs", slots, wide=wide, from_jp=from_jp, previews=previews)
        proof["sprites"] = dict(setBits=bits, **sprites)
        proof["customSongs"] = len(slots)
    require(set(inventory(app / "aoc")) == set(AOC), "wrong DLC set")
    for rel, row in images().items():
        path = app / ("romfs.img" if rel == ROM else rel)
        require(path.stat().st_size == row["bytes"] and digest(path) == row["sha256"],
                f"wrong image: {path.name}")
    require(digest(app / "dm/control.nacp") == apple.CONTROLS["control.nacp"][1], "wrong control data")
    require(digest(app / f"msl/b-{metal.CHAIN}.img") == proof["shader"], "wrong iOS Metal archive")
    for name in ("shader_map", "c1_full", "cb_extent", "shader_pairs", "pso_pairs"):
        path = app / "dm" / f"{name}.tsv"
        require(digest(path) == digest(GRAPHICS / TITLE / path.name), f"wrong {path.name}")
    for role in MODULES:
        for table in ("fixups", "cuts", "gates", "obs"):
            rel = f"{role}.{table}.tsv"
            require(digest(app / "dm" / rel) == digest(arm / rel), f"wrong runtime table: {rel}")
    executable = (app / "DmIOS").read_bytes()
    if devmods:
        archives = {"public.zip-archive", "org.7-zip.7-zip-archive", "com.rarlab.rar-archive"}
        require(archives.issubset(info["CFBundleDocumentTypes"][0]["LSItemContentTypes"]),
                "安装包内的 MOD 压缩包文档类型不全")
        require(f"{identifier}.modimport" in info["BGTaskSchedulerPermittedIdentifiers"],
                "安装包内缺少 MOD 导入后台任务标识")
        base = app / "DeviceBase"
        tables = read(base / "base.json")
        files = {"files/" + name: row for name, row in tables["files"].items()}
        require(tables["preset"] == eden_preset.MANIFEST and
                files == {name: record(base / name) for name in inventory(base) if name != "base.json"},
                "安装包内的设备基础表不匹配")
        proof["deviceBase"] = digest(base / "base.json")
        require(b"PJDIOS: device layer" in executable and b"PJDIOS: modkit" in executable,
                "设备层或 PJDModKit 未链入应用")
    if variant == "ensemble":
        mods = read(app / "MOD/rules/active.json")["functionMods"]
        require(mods == features.MODS and fingerprint(mods).encode() in executable,
                "function MOD profile differs from the linked host")
        proof["functionMods"] = mods
        features.REGISTRIES[doc.get("extension", {}).get("spriteSetBits", 12)].check(app, executable, proof)
        proof["appBuild"] = info["CFBundleVersion"]
    parts = embed.sections(executable, linked=True)
    require(parts == embed.sections((arm / "modules.o").read_bytes()), "linked module sections differ")
    if signed:
        require((app / "embedded.mobileprovision").is_file(), "no iOS development profile")
        subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)


if __name__ == "__main__":
    main()

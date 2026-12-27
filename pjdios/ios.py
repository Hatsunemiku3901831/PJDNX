"""准备、编译并核对设备端导入版 iOS 应用。"""

import json
from datetime import UTC, datetime
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

from . import apple, common, embed, features, ios_pad, mac_session, metal
from .common import (
    GAME, LANGUAGE, LOCK, MAC_PIN, MODULES, PACKAGE, ROOT, TITLE, VERSION,
    digest, inventory, read, require, runtime_id, save, stage, tool_env,
)
from .fixed import fingerprint
from .mac_inputs import export_nx

DIVA = LOCK["app"]
GRAPHICS = metal.ROOT / "result"
THIRD_PARTY = common.NX / "dm/third_party"
VENDOR = ROOT / "native/modkit/Vendor"
LICENSES = (
    ("PJDIOS", ROOT / "LICENSE"),
    ("NXNative", common.NX / "LICENSE"),
    ("dav1d", THIRD_PARTY / "dav1d/COPYING"),
    ("libvpx", THIRD_PARTY / "libvpx/LICENSE", THIRD_PARTY / "libvpx/PATENTS"),
    ("Opus", THIRD_PARTY / "opus/COPYING"),
    ("stb_vorbis", THIRD_PARTY / "stb_vorbis/LICENSE"),
    ("SPIRV-Cross", THIRD_PARTY / "spirv-cross/LICENSE",
     THIRD_PARTY / "spirv-cross/LICENSES/LicenseRef-KhronosFreeUse.txt"),
    ("Vulkan-Headers", THIRD_PARTY / "vulkan-headers/LICENSE.md", THIRD_PARTY / "spirv-cross/LICENSES/MIT.txt"),
    ("MacNativeGames", THIRD_PARTY / "macnativegames/LICENSE"),
    ("libarchive", VENDOR / "CArchive/COPYING", VENDOR / "CArchive/NOTICES"),
    ("XZ Utils", VENDOR / "CLzma/COPYING", VENDOR / "CLzma/COPYING.0BSD"),
    ("TOMLDecoder", VENDOR / "TOMLDecoder/LICENSE.md"),
    ("Open-PD-Script-Editor", ROOT / "native/modkit/LICENSE-DSC.txt"),
    ("NVN 头文件、deko3d、mtld3d、MikuMikuLibrary", ROOT / "native/apple/NOTICES.txt"),
)
LIMIT = 120_000_000
CONTENTS = {
    "DmIOS", "Info.plist", "PkgInfo", "Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png",
    f"msl/b-{metal.CHAIN}.img", "dm/launcher.json", "dm/licenses.txt",
    *(f"dm/{name}.tsv" for name in ("shader_map", "c1_full", "cb_extent", "shader_pairs", "pso_pairs", "pso_manifest")),
    *(f"dm/{role}.{table}.tsv" for role in MODULES for table in ("fixups", "cuts", "gates", "obs")),
}


def prepare_project(work, arm, identifier, team):
    inputs(work)
    env = environment(work, arm, identifier, team)
    run(work, env, "prepare", ["/bin/bash", work / "src/dm/ios/tools/build_ipa.sh", "--prepare-xcode"])
    return env


def verify_build(work, arm, identifier, proof, *, signed, device=None):
    app = work / "derived/Build/Products/Release-iphoneos/DmIOS.app"
    verify_app(app, arm, identifier, proof, signed)
    if signed:
        proof["provisioning"] = provisioning(app, identifier, device)
    save(work / "verified.json", dict(proof, bundle=identifier, language=LANGUAGE, signed=signed,
                                     executable=digest(app / "DmIOS")))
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


def inputs(work):
    manifest = LOCK["products"]["device"]
    edits = apple.host_changes()
    edits.update(mac_session.session_sources(ios=True))
    edits[apple.IOS + "PJDBuild.h"] = build_header()
    edits["dm/pjd/licenses.txt"] = licenses()
    with stage(work / "src") as src:
        export_nx(src)
        project = "dm/ios/project.yml"
        edits[project] = apple.devmods_project((src / project).read_text(), package=ROOT / "native/modkit")
        for rel, text in edits.items():
            (src / rel).parent.mkdir(parents=True, exist_ok=True)
            (src / rel).write_text(text, encoding="utf-8", newline="\n")
        save(src / "pjdios.json", dict(upstream=MAC_PIN, runtime=runtime_id(), manifest=manifest,
                                       edits={p: digest(src / p) for p in sorted(edits)}))


def licenses():
    return "\n".join(f"==== {name} ====\n" + "".join(path.read_text(encoding="utf-8") for path in paths)
                     for name, *paths in LICENSES)


def build_header():
    presentation = f'#define PJD_FUNCTION_MODS "{fingerprint(features.MODS)}"\n'
    env = features.DEVICE.env
    presentation += "".join(f'#define PJD_{key} {json.dumps(str(value), ensure_ascii=False)}\n' for key, value in env.items())
    presentation += '#define PJD_ENV_KEYS "' + " ".join(env) + '"\n'
    presentation += '#define PJD_SET_ENV (' + " || ".join(
        f'setenv("{key}", PJD_{key}, 1)' for key in env) + ')\n'
    return (f'#define PJD_VERSION "{VERSION}"\n'
            f'#define PJD_PACKAGE "{PACKAGE}"\n'
            '#define PJD_ENSEMBLE 1\n' + presentation)


def validate_artifacts(arm):
    report = mac_session.check_rewrite(arm, "ensemble")
    gfx = read(GRAPHICS / "report.json")
    require(gfx["upstream"] == MAC_PIN and not gfx["sources_only"] and gfx["chain"] == metal.CHAIN and
            gfx["stages"] == {"vs": 404, "ps": 404}, "wrong Metal build")
    for rel, sha in gfx["sha256"].items():
        require(digest(GRAPHICS / rel) == sha, f"changed Metal artifact: {rel}")
    require(gfx["sha256"][TITLE + "/game.tsv"] == digest(GAME / "game.tsv"), "wrong profile")
    return dict(upstream=MAC_PIN, runtime=runtime_id(), object=report["object"], shader=gfx["sha256"][f"ios/b-{metal.CHAIN}.img"],
                manifest=LOCK["products"]["device"], chain=metal.CHAIN)


def environment(work, arm, identifier, team):
    env = {k: v for k, v in tool_env().items() if not k.startswith("DMSH_")
           and k not in ("PROGRAMS_TSV", "SDKROOT", "V", "IOSOUT", "FONT_PY", "STD_FONT")}
    env.update(GAME=TITLE, W=str(work), DM_GAMES_DIR=str(work / "src/dm/games"), GFXAPI="nvn",
               DM_PYTHON=sys.executable, PATCHED=str(arm), MSL_IOS=str(GRAPHICS / "ios"),
               ROMFS=str(common.ROMFS), AOC="", DM_COPY_ROMFS="NO", DM_ICON=str(GAME / "icon.png"),
               DM_XCODE_DERIVED_DATA=str(work / "derived"), DM_APP_VERSION=VERSION, DM_ENTITLEMENTS="",
               DM_DISPLAY_NAME=DIVA,
               DM_BUNDLE_ID=identifier, DM_LANG=LANGUAGE,
               DM_LAUNCHER="0", DM_NETWORK="off", DM_SAVED_CHOICES="0", DM_PSO_GPUS="none",
               PJD_RUNTIME_ID=runtime_id(), PJD_BUILD_NUMBER=ios_pad.BUILD_NUMBER,
               PJD_SWIFT_FLAGS="PJD_ENSEMBLE",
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


def compile_app(work, env, *, sign, provision=False):
    cmd = ["xcodebuild", "-project", work / "xcode/DmIOS.xcodeproj", "-scheme",
           f"{env['DM_DISPLAY_NAME']} ({TITLE})", "-configuration", "Release",
           "-destination", "generic/platform=iOS", "-derivedDataPath", work / "derived",
           "-jobs", "6", "ONLY_ACTIVE_ARCH=YES", "ARCHS=arm64"]
    if provision:
        cmd.append("-allowProvisioningUpdates")
    if not sign:
        cmd.extend(["CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY="])
    run(work, env, "sign" if sign else "build", [*cmd, "build"])


def verify_app(app, arm, identifier, proof, signed):
    proof["bytes"] = check_contents(app, signed)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info.get("CADisableMinimumFrameDurationOnPhone") is True,
            "iPhone ProMotion is disabled")
    require(info["CFBundleVersion"] == ios_pad.BUILD_NUMBER and info["PJDPadLayoutVersion"] == 1
            and LANGUAGE in info["CFBundleLocalizations"], "wrong EDAN control layout or language")
    require(info["CFBundleIdentifier"] == identifier and info["DMTitleID"] == TITLE and
            info["CFBundleShortVersionString"] == VERSION and info["DMChain"] == proof["chain"] and
            info["DMLanguage"] == LANGUAGE and info["CFBundleDisplayName"] == DIVA and
            info["DMCommit"] == proof["runtime"] and "DMPrewarmUploadURL" not in info,
            "wrong app identity or embedded endpoint")
    settings = read(app / "dm/launcher.json")["settings"]
    require([s["default"] for s in settings if s["env"] == "DM_LANG"] == [LANGUAGE],
            "launcher language differs from the bundle")
    require(not any((app / rel).exists() for rel in
                    ("mods", "romfs", "dm/env.txt", "dm/variant", "dm/pso_manifest.tsv.gz", "jit")),
            "foreign mount, prewarm or runtime settings")
    require(digest(app / f"msl/b-{metal.CHAIN}.img") == proof["shader"], "wrong iOS Metal archive")
    for name in ("shader_map", "c1_full", "cb_extent", "shader_pairs", "pso_pairs"):
        path = app / "dm" / f"{name}.tsv"
        require(digest(path) == digest(GRAPHICS / TITLE / path.name), f"wrong {path.name}")
    for role in MODULES:
        for table in ("fixups", "cuts", "gates", "obs"):
            rel = f"{role}.{table}.tsv"
            require(digest(app / "dm" / rel) == digest(arm / rel), f"wrong runtime table: {rel}")
    executable = (app / "DmIOS").read_bytes()
    archives = {"public.zip-archive", "org.7-zip.7-zip-archive", "com.rarlab.rar-archive"}
    require(archives.issubset(info["CFBundleDocumentTypes"][0]["LSItemContentTypes"]),
            "安装包内的 MOD 压缩包文档类型不全")
    require(f"{identifier}.modimport" in info["BGTaskSchedulerPermittedIdentifiers"],
            "安装包内缺少 MOD 导入后台任务标识")
    require(b"PJDIOS: device layer" in executable and b"PJDIOS: modkit" in executable,
            "设备层或 PJDModKit 未链入应用")
    require(proof["manifest"].encode() in executable, "底层覆盖清单摘要未链入应用")
    require(fingerprint(features.MODS).encode() in executable, "function MOD profile differs from the linked host")
    proof["functionMods"] = features.MODS
    features.DEVICE.check(app, executable, proof)
    proof["appBuild"] = info["CFBundleVersion"]
    parts = embed.sections(executable, linked=True)
    require(parts == embed.sections((arm / "modules.o").read_bytes()), "linked module sections differ")
    if signed:
        require((app / "embedded.mobileprovision").is_file(), "no iOS development profile")
        subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)


def check_contents(app, signed):
    expected = CONTENTS | {"_CodeSignature/CodeResources", "embedded.mobileprovision"} if signed else CONTENTS
    files = set(inventory(app))
    require(files == expected, f"应用文件不符，多出 {sorted(files - expected)}，缺少 {sorted(expected - files)}")
    sizes = {rel: (app / rel).stat().st_size for rel in files}
    total = sum(sizes.values())
    require(total <= LIMIT, f"应用共 {total} 字节，超过 {LIMIT} 字节，最大文件为 {max(sizes, key=sizes.get)}")
    if not signed:
        for rel in files:
            require(b"/Users/" not in (app / rel).read_bytes(), f"{rel} 含本机路径")
    require((app / "dm/licenses.txt").read_bytes() == licenses().encode(), "dm/licenses.txt 与许可原文不符")
    return total

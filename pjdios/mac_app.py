"""组装、签名和回读 Mac 游戏应用。"""
import json
import os
import plistlib
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
from pathlib import Path

from . import features, ios, ios_pad, mac_arm, mac_run, mac_session, metal, modkit
from .common import (BUNDLE_PREFIX, GAME, LANGUAGE, LOCK, MODULES, PACKAGE, ROOT, TITLE, VERSION, WORK,
                     digest, fingerprint, read, require, save, stage, validate_mac_nx)

BASE = WORK / "devmods/macapp"
APP = BASE / "app" / (LOCK["app"] + ".app")
MANAGER = ROOT / "native/apple/devmods/manager"
HELPER = f"Helpers/{LOCK['app']} 管理器.app"
INNER = f"{HELPER}/Contents"
EXECUTABLE = f"{INNER}/MacOS/DIVAManager"
HOST = "MacOS/DIVA"
KIT = "Helpers/pjdmod"
LIBRARY = f"b-{metal.CHAIN}.img"
SOURCES = {
    **{f"Resources/dm/{role}.{suffix}": mac_arm.DEVICE / f"{role}.{suffix}"
       for role in MODULES for suffix in ("patched.bin", "fixups.tsv", "gates.tsv", "cuts.tsv", "obs.tsv")},
    **{f"Resources/dm/{name}.tsv": mac_run.GFX / TITLE / f"{name}.tsv"
       for name in ("shader_map", "c1_full", "cb_extent", "shader_pairs", "pso_pairs")},
    f"Resources/msl/{LIBRARY}": mac_run.GFX / "mac" / LIBRARY,
}
CONTENTS = {EXECUTABLE, f"{INNER}/Info.plist", f"{INNER}/PkgInfo", f"{INNER}/Resources/AppIcon.icns",
            f"{INNER}/Resources/licenses.txt", f"{INNER}/_CodeSignature/CodeResources", *SOURCES, HOST, KIT, "Info.plist", "PkgInfo", "Resources/AppIcon.icns",
            "Resources/dm/licenses.txt", "_CodeSignature/CodeResources"}


def environment_header():
    values = dict(PJD_PACKAGE=PACKAGE, PJD_MAIN_BUILD=mac_session.measured_build().hex(),
                  PJD_OBJECT=digest(mac_arm.DEVICE / "modules.o"), **features.PRESENTATION)
    values.update(DM_PRESENT_LINK="0", DM_PRESENT_DEPTH="3", DM_LANG=LANGUAGE, DM_NETWORK="off",
                  DM_SAVED_CHOICES="0", DM_USER="1", DM_HOME_QUIT="0",
                  DM_CTRL_PROMPT_TEXT="需要 {min} 位玩家\n请按下每个手柄上的任意按键加入。\n玩家：{joined} / {min}\n完成\n取消")
    rows = [f'        @"{key}": @{json.dumps(str(value), ensure_ascii=False)},' for key, value in values.items()]
    return "static NSDictionary *builtEnvironment(void) {\n    return @{\n" + "\n".join(rows) + "\n    };\n}\n"


def compile_app():
    verify_inputs()
    subprocess.run(["swift", "build", "--package-path", ROOT / "native/modkit", "-c", "release",
                    "--disable-sandbox", "--product", "pjdmod"], check=True)
    mac_run.build(BASE / "src")
    with stage(APP.parent) as folder:
        app = folder / APP.name
        inside = app / "Contents"
        for rel, source in SOURCES.items():
            target = inside / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
        for rel, source in ((HOST, BASE / "src/dm/host/dmhost"), (KIT, modkit.BINARY)):
            (inside / rel).parent.mkdir()
            shutil.copy(source, inside / rel)
            subprocess.run(["strip", "-Sx", inside / rel], check=True)
        (inside / "Info.plist").write_bytes(plistlib.dumps(info()))
        (inside / "PkgInfo").write_bytes(b"APPL????")
        (inside / "Resources/dm/licenses.txt").write_text(ios.licenses())
        icon(inside / "Resources/AppIcon.icns")
        compile_manager(inside / HELPER)
        seal(app, "-")
        save(folder / "build.json", identity(app))


def info():
    return dict(
        CFBundlePackageType="APPL", CFBundleExecutable="DIVA", CFBundleDisplayName=LOCK["app"],
        CFBundleName=LOCK["app"],
        CFBundleIdentifier=os.environ.get("PJD_BUNDLE_PREFIX", BUNDLE_PREFIX) + ".mac",
        CFBundleIconFile="AppIcon", CFBundleShortVersionString=VERSION, CFBundleVersion=ios_pad.BUILD_NUMBER,
        LSMinimumSystemVersion="26.6", LSApplicationCategoryType="public.app-category.music-games",
        LSSupportsGameMode=False, LSMultipleInstancesProhibited=True,
        CFBundleDevelopmentRegion="zh-Hans", CFBundleLocalizations=["zh-Hans"],
        GCSupportsControllerUserInteraction=True, GCSupportedGameControllers=[dict(ProfileName="ExtendedGamepad")],
        NSBluetoothAlwaysUsageDescription="连接蓝牙手柄。", NSRemovableVolumesUsageDescription="读取外接盘上的游戏数据。",
        PJDKit=modkit.call("version")["kit"])


def manager_info():
    game = info()
    common = {key: game[key] for key in (
        "CFBundlePackageType", "CFBundleIconFile", "CFBundleShortVersionString", "CFBundleVersion",
        "LSMinimumSystemVersion", "LSMultipleInstancesProhibited", "CFBundleDevelopmentRegion",
        "CFBundleLocalizations", "PJDKit", "NSRemovableVolumesUsageDescription")}
    types = ["public.zip-archive", "org.7-zip.7-zip-archive", "com.rarlab.rar-archive", "public.folder"]
    name = game["CFBundleDisplayName"] + " 管理器"
    return common | dict(
        CFBundleName=name, CFBundleDisplayName=name, CFBundleExecutable="DIVAManager",
        CFBundleIdentifier=game["CFBundleIdentifier"] + ".manager", PJDPackage=PACKAGE,
        LSApplicationCategoryType="public.app-category.utilities",
        NSDownloadsFolderUsageDescription="读取“下载”文件夹里的游戏内容和 MOD。",
        NSDocumentsFolderUsageDescription="读取“文稿”文件夹里的游戏内容和 MOD。",
        NSDesktopFolderUsageDescription="读取桌面上的游戏内容和 MOD。",
        CFBundleDocumentTypes=[dict(CFBundleTypeName="MOD", CFBundleTypeRole="Viewer",
                                    LSHandlerRank="Alternate", LSItemContentTypes=types)])


def compile_manager(app):
    with TemporaryDirectory(dir=BASE) as work:
        src = Path(work) / "manager"
        shutil.copytree(MANAGER, src)
        spec = src / "project.yml"
        spec.write_text(spec.read_text().replace("../../../modkit", str(ROOT / "native/modkit")))
        subprocess.run(["xcodegen", "generate", "--spec", spec], check=True)
        derived = Path(work) / "derived"
        subprocess.run(["xcodebuild", "-project", src / "DIVAManager.xcodeproj", "-scheme", "DIVAManager",
                        "-configuration", "Release", "-destination", "generic/platform=macOS",
                        "-derivedDataPath", derived, "ARCHS=arm64", "build"], check=True)
        inside = app / "Contents"
        (inside / "MacOS").mkdir(parents=True)
        (inside / "Resources").mkdir()
        binary = "MacOS/DIVAManager"
        shutil.copy(derived / "Build/Products/Release/DIVAManager.app/Contents" / binary, inside / binary)
        subprocess.run(["strip", "-Sx", inside / binary], check=True)
        (inside / "Info.plist").write_bytes(plistlib.dumps(manager_info()))
        (inside / "PkgInfo").write_bytes(b"APPL????")
        icon(inside / "Resources/AppIcon.icns", MANAGER / "icon.png")
        (inside / "Resources/licenses.txt").write_text(ios.licenses())


def icon(target, source=GAME / "icon.png"):
    with TemporaryDirectory(dir=BASE) as tmp:
        folder = Path(tmp) / "AppIcon.iconset"
        folder.mkdir()
        for size in (16, 32, 128, 256, 512):
            for scale, suffix in ((1, ""), (2, "@2x")):
                path = folder / f"icon_{size}x{size}{suffix}.png"
                subprocess.run(["sips", "-Z", str(size * scale), source, "--out", path],
                               stdout=subprocess.DEVNULL, check=True)
        subprocess.run(["iconutil", "-c", "icns", folder, "-o", target], check=True)


def identity(app):
    adapters = ROOT / "native/apple/devmods"
    kit = ROOT / "native/modkit"
    folders = [adapters / name for name in ("mac", "host", "nvn", "manager")]
    folders += [kit / "Sources", kit / "Vendor"]
    files = [kit / "Package.swift", *(p for folder in folders for p in folder.rglob("*") if p.is_file())]
    sources = fingerprint({str(p.relative_to(ROOT)): digest(p) for p in files})
    return mac_run.host_identity(app / "Contents" / HOST) | dict(sources=sources)


def check_current():
    record = APP.parent / "build.json"
    require(record.is_file() and (APP / "Contents" / HOST).is_file() and read(record) == identity(APP),
            "Mac 应用缺失或来源已变，请用 tools/build_mac.py compile 重编")


def verify_inputs():
    validate_mac_nx()
    mac_run.verified_inputs()
    for path in (*SOURCES.values(), GAME / "icon.png"):
        require(path.is_file(), f"缺少 {path}")


def check():
    verify_inputs()
    if APP.parent.exists():
        check_current()
        verify(APP)


def check_contents(app, signed):
    inside = app / "Contents"
    files = {str(p.relative_to(inside)): p for p in inside.rglob("*") if p.is_file() or p.is_symlink()}
    require(list(app.iterdir()) == [inside], "应用目录只能有 Contents")
    require(files.keys() == CONTENTS, f"多了 {files.keys() - CONTENTS}，少了 {CONTENTS - files.keys()}")
    require(sum(p.stat().st_size for p in files.values()) <= 160_000_000, "Mac 应用超过 160,000,000 字节")
    for rel, path in files.items():
        require(not path.is_symlink(), f"{rel} 是链接")
        if not signed:
            require(b"/Users/" not in path.read_bytes(), f"{rel} 含本机路径")
        if rel in SOURCES:
            require(digest(path) == digest(SOURCES[rel]), f"{rel} 和来源不同")
    for rel in ("Resources/dm/licenses.txt", f"{INNER}/Resources/licenses.txt"):
        require(files[rel].read_bytes() == ios.licenses().encode(), "许可原文不同")


def verify(app, signed=False):
    check_contents(app, signed)
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    inside = app / "Contents"
    for rel in (HOST, KIT, EXECUTABLE):
        arch = subprocess.check_output(["lipo", "-archs", inside / rel], text=True).strip()
        require(arch == "arm64", f"{rel} 架构不符：{arch}")
    for rel, folder, expected in ((HOST, inside, info()), (EXECUTABLE, inside / INNER, manager_info())):
        build = subprocess.check_output(["vtool", "-show-build", inside / rel], text=True)
        require(re.search(r"minos 26\.6\s", build) and int(re.search(r"sdk (\d+)", build)[1]) >= 26,
                f"{rel} 最低系统或 SDK 不符")
        require(plistlib.loads((folder / "Info.plist").read_bytes()) == expected, f"{rel} Info.plist 不符")


def seal(app, identity):
    for path in (app / "Contents" / KIT, app / "Contents" / HELPER, app):
        subprocess.run(["codesign", "--force", "--sign", identity, path], check=True)
    verify(app, signed=identity != "-")


def sign(identity):
    check_current()
    verify(APP)
    with stage(BASE / "signed") as folder:
        app = folder / APP.name
        subprocess.run(["ditto", APP, app], check=True)
        seal(app, identity)


def zip_app():
    check_current()
    verify(APP)
    with stage(BASE / "public") as folder, TemporaryDirectory(dir=BASE) as tmp:
        archive = folder / f"PJDIOS-Mac-{VERSION}.zip"
        subprocess.run(["ditto", "-c", "-k", "--keepParent", APP, archive], check=True)
        subprocess.run(["ditto", "-x", "-k", archive, tmp], check=True)
        verify(Path(tmp) / APP.name)

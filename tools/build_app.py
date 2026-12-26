#!/usr/bin/env python3
"""检查、编译、开发签名或打包设备端导入版 iOS 应用。"""

import argparse
import os
from pathlib import Path
import plistlib
import platform
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile

ROOT = Path(__file__).resolve().parents[1]
VENV = ROOT / ".venv"
if __name__ == "__main__" and Path(sys.prefix).resolve() != VENV.resolve():
    python = VENV / "bin/python"
    if not python.is_file():
        raise SystemExit(f"找不到项目的 Python 环境 {python}")
    os.execv(python, [str(python), "-B", str(Path(__file__).resolve()), *sys.argv[1:]])

sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT))
# Finder and IDE run configurations may not inherit the interactive shell PATH.
os.environ["PATH"] = os.pathsep.join([os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin"])
from pjdios import features, inputs, ios, mac_arm, metal
from pjdios.common import (BUNDLE_PREFIX, DLC, INDEX, INDEX_HASH, LOCATOR, MOUNTS, PRIVATE, VERSION, WORK,
                           digest, read, require, stage, validate_mac_nx)
from pjdios.mac_inputs import clone

APP = Path("derived/Build/Products/Release-iphoneos/DmIOS.app")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    for name in ("check", "compile", "sign", "ipa"):
        command = actions.add_parser(name)
        command.add_argument("--bundle-prefix", default=os.environ.get("PJD_BUNDLE_PREFIX", BUNDLE_PREFIX))
        if name != "check":
            command.add_argument("--rebuild", action="store_true", help="重新生成 ARM64 对象和 Metal 库")
        if name == "sign":
            command.add_argument("--team", default=os.environ.get("PJD_TEAM"))
            command.add_argument("--provision", action="store_true", help="允许 Xcode 更新开发描述文件")
    args = parser.parse_args()
    print(f"JP {VERSION}", flush=True)
    require(re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*", args.bundle_prefix), "无效的应用标识前缀")
    bundle = args.bundle_prefix + ".diva"
    if args.action == "check":
        validate_mac_nx()
        check_inputs()
        return
    work = WORK / "devmods/app"
    sign = args.action == "sign"
    team = _team(args.team, work) if sign else None
    subprocess.run(["swift", "build", "--package-path", "native/modkit", "-c", "release", "--disable-sandbox"],
                   cwd=ROOT, check=True)
    validate_mac_nx()
    require(MOUNTS, "请先用 tools/import_inputs.py 导入明文，见 docs/cards/workspace.md")
    inputs.restore_index(MOUNTS)
    if args.rebuild:
        for module, *options in (("mac_arm", "--device"), ("metal",)):
            subprocess.run([sys.executable, "-B", "-m", "pjdios." + module, *options], cwd=ROOT, check=True)
    arm = mac_arm.prepare(features.DEVICE)
    proof = ios.validate_artifacts(arm)
    work.mkdir(parents=True, exist_ok=True)
    env = ios.prepare_project(work, arm, bundle, team)
    ios.compile_app(work, env, sign=sign, provision=sign and args.provision)
    if not sign:
        ios.verify_build(work, arm, bundle, proof, signed=False)
        if args.action == "ipa":
            _ipa(work)
        return
    device_file = PRIVATE / "mac/logs/ipad.json"
    udid = read(device_file)["result"]["hardwareProperties"]["udid"] if device_file.is_file() else None
    ios.verify_build(work, arm, bundle, proof, signed=True, device=udid)
    _publish(work)
    print(f"已完成 {work / 'signed' / APP.name}", flush=True)


def check_inputs():
    """Preflight only. Each production stage still verifies its pinned content."""
    missing = []
    if sys.platform != "darwin" or platform.machine() != "arm64":
        missing.append("请使用 Apple Silicon Mac 的原生 arm64 环境")
    if sys.version_info[:2] != (3, 12):
        missing.append("请用 Python 3.12 重建 .venv")
    if not MOUNTS:
        missing.append(f"{LOCATOR}，用 tools/import_inputs.py 导入 JP {VERSION} RomFS、ExeFS 和 {len(DLC)} 个 DLC")
    missing.extend(f"{key} → {folder}，请重新定位明文" for key, folder in MOUNTS.items() if not folder.is_dir())
    for report in (mac_arm.DEVICE / "report.json", metal.ROOT / "result/report.json"):
        if not report.is_file():
            missing.append(f"{report}，先跑 tools/build_app.py compile --rebuild")
    for package, commands in (("Xcode", ("xcodebuild", "xcrun", "swift")), ("XcodeGen", ("xcodegen",))):
        missing.extend(f"{name}，请安装 {package} 并加入 PATH" for name in commands if not shutil.which(name))
    if shutil.which("xcrun"):
        result = subprocess.run(["xcrun", "metal", "--version"], stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)
        match = re.search(r"metal version (\d+)\.(\d+)", result.stdout)
        if not match or tuple(map(int, match.groups())) < (32023, 920):
            missing.append("请在 Xcode 安装 Metal Toolchain ≥ 32023.920")
        if subprocess.run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], capture_output=True).returncode:
            missing.append("请在 Xcode 安装 iPhoneOS SDK")
    require(not missing, "缺少构建输入或工具，见 docs/cards/workspace.md\n" + "\n".join(missing))
    inputs.restore_index(MOUNTS)
    require(digest(INDEX) == INDEX_HASH, "索引摘要不符，请重新运行 tools/import_inputs.py")
    print("仓内运行层、明文和构建产物路径检查通过。")


def _team(requested, work):
    if not requested:
        # Read the existing team locally without placing an identifier in the repo.
        for app in (work / "signed" / APP.name, WORK / "devmods/ios/diva/release" / APP.name):
            profile = app / "embedded.mobileprovision"
            if profile.is_file():
                raw = subprocess.check_output(["security", "cms", "-D", "-i", profile], stderr=subprocess.DEVNULL)
                requested = plistlib.loads(raw)["TeamIdentifier"][0]
                break
    require(requested and re.fullmatch("[A-Z0-9]{10}", requested),
            "未找到已有 EDAN 签名团队，请设置 PJD_TEAM 或使用 --team 指定开发团队")
    return requested


def _publish(work):
    with stage(work / "signed") as out:
        clone(work / APP, out / APP.name)  # an APFS clone: the next compile rewrites derived/, not this one
        shutil.copyfile(work / "verified.json", out / "verified.json")


def _ipa(work):
    name = f"PJDIOS-{VERSION}.ipa"
    target = work / "public"
    with TemporaryDirectory(dir=work) as folder:
        ipa = Path(folder) / name
        pack = ROOT / "native/runtime/dm/ios/tools/pack_ipa.py"
        subprocess.run([sys.executable, "-B", pack, ipa, f"Payload/DmIOS.app={work / APP}"], check=True)
        with ZipFile(ipa) as archive:
            files = sorted(item.filename for item in archive.infolist() if not item.is_dir())
            require(files == sorted(f"Payload/DmIOS.app/{rel}" for rel in ios.CONTENTS), "IPA 文件名单不符")
            bad = archive.testzip()
            require(bad is None, f"IPA 内文件损坏 {bad}")
        with stage(target) as out:
            ipa.rename(out / name)
    public = target / name
    print(f"{public}  {public.stat().st_size} 字节  SHA-256 {digest(public)}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, BadZipFile, KeyError, TypeError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"构建已停止，未替换上次成功的应用。\n{error}") from error

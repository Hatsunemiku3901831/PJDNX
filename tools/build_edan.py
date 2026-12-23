#!/usr/bin/env python3
"""从 MODS 合并普通歌曲，构建并签名 EDAN iOS 安装包。"""

import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import platform
import re
import shutil
import subprocess
import sys
import tempfile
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
from pjdios import apple, cover, inputs, binding, device, edan_mods, eden_preset, features, ios, mac_arm, mac_product, mac_session
from pjdios.common import INDEX, INDEX_HASH, JP, LOCATOR, MOUNTS, PRIVATE, digest, inventory, read, require, save, stage, validate_mac_nx
from pjdios.mac_inputs import clone
from tools.mac_build import ipa

WORKSPACES = {"jp": "jp-mods", "eden144": "edan-mods"}
DEFAULT_MODS = ROOT / "MODS"
APP = Path("derived/Build/Products/Release-iphoneos/DmIOS.app")
BUNDLES = {"jp": "jpmods", "eden144": "ensemble", "diva": "diva"}
ARCHIVE = "PJDIOS-EDAN-MODS.ipa"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preset", choices=edan_mods.PRESETS, default="jp",
                        help="jp 直接合并自选曲包（默认），eden144 从本地素材重建固定预设后再追加，diva 在设备上导入")
    parser.add_argument("--mods", type=Path, default=DEFAULT_MODS, help="歌曲包目录，默认项目下的 MODS")
    parser.add_argument("--ledger", type=Path, help="diva 初始曲号账本使用的计划文件")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-inputs", action="store_true", help="检查仓内运行层和 EDAN 输入路径，不编译")
    parser.add_argument("--rebuild", action="store_true", help="从明文重新生成镜像、ARM64 对象和 Metal 库")
    mode.add_argument("--plan", action="store_true", help="仅列出歌曲、分配编号并检查容量")
    mode.add_argument("--content-only", action="store_true", help="只生成并校验 MOD，不编译、签名或打包")
    mode.add_argument("--prepare-only", action="store_true", help="合并并生成 Xcode 工程，不签名或打包")
    mode.add_argument("--compile-only", action="store_true", help="编译并回读，不签名或打包")
    parser.add_argument("--bundle-prefix", default=os.environ.get("PJD_BUNDLE_PREFIX", "local.pjdios.jp108"))
    parser.add_argument("--team", default=os.environ.get("PJD_TEAM"), help="覆盖本机已有的 EDAN 开发团队")
    parser.add_argument("--provision", action="store_true", help="允许 Xcode 更新开发描述文件")
    args = parser.parse_args()
    subprocess.run(["swift", "build", "--package-path", "native/modkit", "-c", "release"], cwd=ROOT, check=True)
    validate_mac_nx()
    require(not args.rebuild or not (args.plan or args.check_inputs or args.content_only),
            "--rebuild 不能与预检、计划或仅生成内容同时使用")
    diva = args.preset == "diva"
    require(not (diva and args.plan), "diva 没有曲目计划")
    work = PRIVATE / "devmods/ios/diva" if diva else ios.OUT / WORKSPACES[args.preset]
    require(re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*", args.bundle_prefix), "无效的应用标识前缀")
    bundle = args.bundle_prefix + "." + BUNDLES[args.preset]
    if args.check_inputs or args.rebuild:
        check_inputs(args.preset, args.mods)
        if args.check_inputs:
            return
    elif not MOUNTS:
        raise ValueError("请先用 tools/import_inputs.py 导入明文，见 docs/cards/workspace.md")
    else:
        inputs.restore_index(MOUNTS)
    work.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="ingest-", dir=work) as td:
        scratch = Path(td)
        if diva:
            mod = scratch / "diva"
            manifest = device.preset(mod)
            base = scratch / "DeviceBase"
            device.base(base, args.ledger)
            expansion = mac_product.EdanExpansion(mod / "MOD", manifest, (), False, device=True, base=base)
            registry = features.DEVICE
        else:
            if args.mods == DEFAULT_MODS:
                DEFAULT_MODS.mkdir(exist_ok=True)
            mods = args.mods.absolute()
            print(f"读取歌曲目录 {mods}", flush=True)
            prior = work / "release/plan.json"
            released = read(prior) if prior.is_file() else {}
            previous = released.get("previousSongs", released.get("songs", []))
            pending = edan_mods.discover(mods, scratch)
            plan = edan_mods.plan(pending, previous, preset=args.preset)
            save(work / "plan.json", plan)
            print("内置功能 " + "、".join(f"{k} {v['version']}" for k, v in plan["functionMods"].items()))
            if plan["moduleBindings"]:
                print(f"有 {len(plan['moduleBindings'])} 首自选歌曲使用扩展衣装，绑定见 plan.json。")
            for row in plan["songs"]:
                print(f"  {row['source']}   PV{row['original']} → PV{row['slot']}")
            print(f"基础组合 {args.preset}，{len(pending)} 首自选歌曲，剩余候选曲号 {plan['capacity']-len(pending)} 个。"
                  f"本次使用 {plan['spriteSetBits']} 位精灵组索引。", flush=True)
            if args.plan:
                print(f"曲目计划 {work / 'plan.json'}")
                return
            registry = features.REGISTRIES[plan["spriteSetBits"]]
        team = None if args.prepare_only or args.content_only or args.compile_only else _team(args.team, work, diva)
        if args.rebuild:
            if diva:
                options_arm = ("mac_arm", "--device")
            else:
                options_arm = ("mac_arm", "--wide-sprites") if registry.bits == 13 else ("mac_arm",)
            for module, *options in (("nx", "images"), options_arm, ("metal",)):
                subprocess.run([sys.executable, "-B", "-m", "pjdios." + module, *options], cwd=ROOT, check=True)
        if not diva:
            expansion = edan_mods.prepare(pending, plan, scratch)
            shutil.copyfile(scratch / "selection.json", work / "selection.json")
        if args.content_only:
            publish_content(work, expansion)
            return
        mac_arm.prepare(registry)
        arm = mac_session.rewrite("ensemble", expansion=expansion)
        proof = ios.validate_artifacts(arm, "ensemble", expansion=expansion)
        env = ios.prepare_project(work, arm, "ensemble", bundle, team, expansion=expansion)
    if args.prepare_only:
        print(f"已生成工程 {work / 'xcode/DmIOS.xcodeproj'}")
        return
    if not args.compile_only:
        print("开始编译和开发签名。", flush=True)
    options = argparse.Namespace(action="build" if args.compile_only else "sign",
                                 provision=args.provision and not args.compile_only, device=None)
    ios.compile_app(work, env, "ensemble", options)
    if args.compile_only:
        ios.verify_build(work, work / APP, arm, "ensemble", bundle, proof, False, None, devmods=diva)
        return
    device_file = PRIVATE / "mac/logs/ipad.json"
    udid = read(device_file)["result"]["hardwareProperties"]["udid"] if device_file.is_file() else None
    ios.verify_build(work, work / APP, arm, "ensemble", bundle, proof, True, udid, devmods=diva)
    archive = _publish(work, diva)
    print(f"已完成 {work / 'release' / archive}", flush=True)


def publish_content(work, expansion):
    mod = expansion.mod if expansion else mac_product.prepare("ensemble")
    manifest = expansion.manifest if expansion else mac_product.expected("ensemble")
    _, songs, policy = binding.deployment_catalog(mod, manifest)
    with stage(work / "content") as out:
        if expansion:
            mod.rename(out / "MOD")
        else:
            clone(mod, out / "MOD")
        if expansion and expansion.device:
            expansion.base.rename(out / "DeviceBase")
        else:
            for name in ("plan.json", "selection.json"):
                shutil.copyfile(work / name, out / name)
        save(out / "verified.json", dict(manifest=manifest, songs=len(songs), scorePolicy=policy,
                                         functionMods=features.MODS, **({"customSongs": 0} if not songs else {})))
    print(f"已生成 {len(songs)} 首歌曲的内容和功能清单：{work / 'content'}")


def check_inputs(preset, mods):
    """Preflight only. Each production stage still verifies its pinned content."""
    missing = []
    if sys.platform != "darwin" or platform.machine() != "arm64":
        missing.append("请使用 Apple Silicon Mac 的原生 arm64 环境")
    if sys.version_info[:2] != (3, 12):
        missing.append("请用 Python 3.12 重建 .venv")
    if not MOUNTS:
        missing.append(f"{LOCATOR}，用 tools/import_inputs.py 导入 JP 1.0.8 RomFS、ExeFS 和 20 个 DLC")
    missing.extend(f"{key} → {folder}，请重新定位明文" for key, folder in MOUNTS.items() if not folder.is_dir())
    for name, (target, sha) in {**apple.CONTROLS, "spr_sel_pvtmb.bin": ("spr_sel_pvtmb.bin", cover.TMB_SHA)}.items():
        path = JP / target
        if not path.is_file() or digest(path) != sha:
            missing.append(f"{path}，请重新导入 {name}")
    if preset != "diva" and mods != DEFAULT_MODS and not mods.is_dir():
        missing.append(f"{mods}，请指定已有歌曲目录")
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
    if preset in ("eden144", "diva"):
        if (eden_preset.OUTPUT / "manifest.json").is_file():
            require(digest(eden_preset.OUTPUT / "manifest.json") == eden_preset.MANIFEST,
                    "Eden 预设缓存摘要不符")
        else:
            eden_preset.song_selection()
    print(f"仓内运行层和 {preset} 基础输入路径检查通过。曲包内容、签名另验。")


def _team(requested, work, diva):
    if not requested:
        # Read the existing team locally without placing an identifier in the repo.
        apps = [work / APP, ios.OUT / "ensemble" / APP]
        if diva:
            apps.append(ios.OUT / WORKSPACES["eden144"] / APP)
        for app in apps:
            profile = app / "embedded.mobileprovision"
            if profile.is_file():
                raw = subprocess.check_output(["security", "cms", "-D", "-i", profile], stderr=subprocess.DEVNULL)
                requested = plistlib.loads(raw)["TeamIdentifier"][0]
                break
    require(requested and re.fullmatch("[A-Z0-9]{10}", requested),
            "未找到已有 EDAN 签名团队，请设置 PJD_TEAM 或使用 --team 指定开发团队")
    return requested


def _publish(work, diva):
    app = work / APP
    print("正在写入 IPA 并校验全部文件，原安装包在校验通过前保持不变。", flush=True)
    with stage(work / "release") as out:
        archive = out / ("PJDIOS-DIVA.ipa" if diva else ARCHIVE)
        sha = ipa(app, archive)
        prefix = "Payload/DmIOS.app/"
        with ZipFile(archive) as z:
            members = {prefix + name: (app / name).stat().st_size for name in inventory(app)}
            require(len(members) == len(z.infolist()) and
                    members == {i.filename: i.file_size for i in z.infolist()}, "IPA 文件清单不一致")
            for name in ("DmIOS", "embedded.mobileprovision", "Info.plist", "MOD/manifest.json"):
                with z.open(prefix + name) as f:
                    require(hashlib.file_digest(f, "sha256").hexdigest() == digest(app / name),
                            f"IPA 成员回读不符 {name}")
        shutil.copyfile(work / "verified.json", out / "verified.json")
        if not diva:
            for name in ("plan.json", "selection.json"):
                shutil.copyfile(work / name, out / name)
            shutil.copyfile(app / "MOD/catalog/songs.json", out / "songs.json")
        save(out / "package.json", dict(ipa=archive.name, sha256=sha, bytes=archive.stat().st_size,
                                        files=len(members), manifest=digest(app / "MOD/manifest.json")))
    return archive.name


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, BadZipFile, KeyError, TypeError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"构建已停止，未替换上次成功的 IPA。\n{error}") from error

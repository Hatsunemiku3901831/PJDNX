"""Rebuild the three reference ARM64 objects and the Apple deployment."""

import argparse
import json
import os
import subprocess
import sys

from . import features, lyric_hooks, nx, score_hooks
from .common import (
    MAC_PIN, MODULES, NX, PRIVATE, PROFILE, TITLE, digest, read, require, save, stage, tool_env,
    validate_mac_nx,
)
from .embed import check_role, clang_path, sections

ROOT = PRIVATE / "mac/arm"
DEVICE = PRIVATE / "devmods/arm/device"
LOCK_FILE = PROFILE / "arm-locks.json"
LOCKS = read(LOCK_FILE)
WIDE = ROOT / "ensemble-wide"
TIMED = ROOT / "ensemble-timed"
TIMED_WIDE = ROOT / "ensemble-timed-wide"


def destination(registry):
    if registry.device:
        return DEVICE
    if features.FRAME["framerate"] == 120:
        return TIMED_WIDE if registry.bits == 13 else TIMED
    return WIDE if registry.bits == 13 else ROOT / "ensemble"


def expected(registry):
    key = registry.fingerprint()
    require(key in LOCKS["combinations"], f"未登记 ARM 组合 {key}，请先审查并显式记录")
    return LOCKS["combinations"][key]


def verify_lock(report, stamp):
    require(report["modules"]["main"]["sha256"] == stamp["main"], "unexpected main.patched.bin")
    for role, sha in LOCKS["roles"].items():
        require(report["modules"][role]["sha256"] == sha, f"unexpected {role}.patched.bin")
    if report.get("clang", LOCKS["clang"]) == LOCKS["clang"]:
        require(report["object"] == stamp["object"], "ARM object reference changed")


def prepare(registry, *, rebuild=False, record=False):
    key = registry.fingerprint()
    dest = destination(registry)
    root = dest.parent
    if record:
        require(key not in LOCKS["combinations"], f"禁止覆盖已有 ARM 锁 {key}")
        dest = root / "review" / key
    else:
        stamp = expected(registry)
        if not rebuild and (dest / "report.json").is_file() and (dest / "main.patched.bin").is_file():
            if digest(dest / "main.patched.bin") == stamp["main"]:
                return dest
    index = nx.setup(validator=validate_mac_nx, output=root, revision=MAC_PIN)
    plan, cuts = registry.arm(score_hooks.load_main())
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
    with stage(dest) as out:
        build(out, plan, index, sdk, cuts)
        report = read(out / "report.json")
        if record:
            require(report["clang"] == LOCKS["clang"], "请用基准 clang 记录新组合")
            stamp = dict(main=report["modules"]["main"]["sha256"], object=report["object"])
        verify_lock(report, stamp)
    if record:
        LOCKS["combinations"][key] = stamp
        LOCK_FILE.write_text(json.dumps(LOCKS, indent=2) + "\n")
        print("请评审", key, stamp, dest)
    return dest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ensemble-only", action="store_true")
    parser.add_argument("--wide-sprites", action="store_true")
    parser.add_argument("--device", action="store_true")
    parser.add_argument("--record-lock", action="store_true", help="显式记录当前新组合，禁止更改已有锁")
    args = parser.parse_args()
    registry = features.DEVICE if args.device else features.REGISTRIES[13 if args.wide_sprites else 12]
    if args.record_lock:
        prepare(registry, record=True)
        return
    expected(registry)
    if not (args.ensemble_only or args.wide_sprites or args.device):
        index = nx.setup(validator=validate_mac_nx, output=ROOT, revision=MAC_PIN)
        text = score_hooks.load_main()
        plans = dict(baseline=[], scores=score_hooks.sites(), combined=lyric_hooks.verified_sites(text))
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
        for name, plan in plans.items():
            with stage(ROOT / name) as dest:
                build(dest, plan, index, sdk)
                verify_lock(read(dest / "report.json"), LOCKS["reference"][name])
            print(name, "verified", flush=True)
    print(prepare(registry, rebuild=True))


def compiler_version():
    return subprocess.check_output([clang_path(), "--version"], text=True).splitlines()[0]


def build(dest, plan, index, sdk, cuts=()):
    env = tool_env()
    if plan or cuts:
        profile = dest / "profile" / TITLE
        profile.mkdir(parents=True)
        script = f"OBS = {{{score_hooks.BUILD[:32]!r}: {plan!r}}}\n"
        if cuts:
            script += f"CUTS = {{{score_hooks.BUILD[:32]!r}: {list(cuts)!r}}}\n"
        (profile / "patches.py").write_text(script)
        env["DM_GAMES_DIR"] += os.pathsep + str(dest / "profile")
    for role in MODULES:
        result = subprocess.run(
            [sys.executable, "-B", "-X", "utf8", NX / "dm/tools/patch_nso.py",
             nx.EXE / role, dest, role],
            env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
        require(result.returncode == 0, result.stdout.decode("utf8", "replace")[-2000:])
        (dest / f"{role}.log").write_bytes(result.stdout)
    require(
        all(digest(nx.EXE / role) == index[f"code/updated/exefs/{role}"][1] for role in nx.ROLES),
        "source changed during rewrite",
    )
    info = {role: check_role(dest, role) for role in MODULES}
    require(info["main"]["cuts"] == len(cuts), "unexpected main cut count")
    rows = [line.split("\t") for line in (dest / "main.gates.tsv").read_text().splitlines()]
    require(
        sorted((int(r[3], 0), int(r[2])) for r in rows if r[1] == "obs")
        == sorted((p[0], p[1]) for p in plan), "observation gates differ",
    )
    if plan:
        layout = dict(
            line[2:].split(maxsplit=1)
            for line in (dest / "main.fixups.tsv").read_text().splitlines()
            if line.startswith("# ")
        )
        lyric_hooks.check_replay((dest / "main.patched.bin").read_bytes(), layout, rows, plan)
    subprocess.run(
        [sys.executable, "-B", NX / "dm/ios/tools/gen_embed.py", ".", "modules.S", *MODULES],
        cwd=dest, env=env, check=True, stdout=subprocess.PIPE,
    )
    subprocess.run(
        [clang_path(), "--target=arm64-apple-ios26.0", "-isysroot", sdk, "-c", "-x",
         "assembler", "modules.S", "-o", "modules.o"], cwd=dest, check=True,
    )
    parts = sections((dest / "modules.o").read_bytes())
    for role in MODULES:
        labels = (
            ("__TEXT", f"__dm{role}x0"), (f"__DM{role}W", "__img"),
            ("__TEXT", f"__dm{role}x1"),
        )
        chunks = [parts.pop(label) for label in labels]
        raw = (dest / f"{role}.patched.bin").read_bytes()
        require(b"".join(chunks) == raw + bytes(-len(raw) % 0x4000), f"{role}: embedded bytes differ")
    require(not parts, "unexpected section")
    tables = {f"{role}.{kind}.tsv": digest(dest / f"{role}.{kind}.tsv")
              for role in MODULES for kind in ("fixups", "gates", "cuts", "obs")}
    save(dest / "report.json", {
        "upstream": MAC_PIN, "clang": compiler_version(), "modules": info, "object": digest(dest / "modules.o"),
        "observers": len(plan),
        "tables": tables,
    })


if __name__ == "__main__":
    main()

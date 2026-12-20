#!/usr/bin/env python3
"""构建、逐文件核对或删除一次设备 MOD 对照运行。"""

import argparse
from pathlib import Path
import shutil
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios import eden_preset, ios
from pjdios.common import PRIVATE, digest, inventory
from tools import build_edan

INPUTS = PRIVATE / "devmods/inputs"
RUNS = PRIVATE / "devmods/runs"
ROOTS = {"eden144": "preset/MOD", **{key: f"{key}/content" for key in ("dingzhen", "doatz", "both", "jp")}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("build", "check", "drop"):
        sub = commands.add_parser(command)
        sub.add_argument("name", type=run_path)
        if command == "check":
            sub.add_argument("reference", type=run_path, nargs="?", default="base")
    args = parser.parse_args()
    if args.command == "build":
        build(args.name)
    elif args.command == "check":
        return check(args.name, args.reference)
    else:
        if args.name.name.casefold() == "base":
            parser.error("不能删除基准 base")
        shutil.rmtree(args.name)


def run_path(name):
    if name in ("", ".", "..") or "/" in name:
        raise argparse.ArgumentTypeError("请指定单个运行目录名")
    return RUNS / name


def files(root):
    return {path: ((root / path).stat().st_size, digest(root / path))
            for path in sorted(inventory(root), key=str.encode)}


def build(run):
    run.mkdir()
    ios.OUT = run
    eden_preset.OUTPUT = run / ROOTS["eden144"]
    for key, folder in ROOTS.items():
        root = run / folder
        if key == "eden144":
            eden_preset.prepare()
            mod = root
        else:
            preset = "jp" if key == "jp" else "eden144"
            if preset == "eden144":
                release = run / key / "release"
                release.mkdir(parents=True)
                shutil.copyfile(INPUTS / "ledger.json", release / "plan.json")
            build_edan.WORKSPACES[preset] = key
            sys.argv = ["build_edan.py", "--preset", preset, "--mods", str(INPUTS / key), "--content-only"]
            build_edan.main()
            mod = root / "MOD"
        records = files(root)
        with (run / f"{key}.tsv").open("w", encoding="utf-8", newline="\n") as out:
            for path, (size, sha) in records.items():
                print(path, size, sha, sep="\t", file=out)
        print(key, len(records), digest(mod / "manifest.json"), flush=True)


def check(run, reference):
    failed = False
    for key, folder in ROOTS.items():
        here, there = files(run / folder), files(reference / folder)
        if here == there:
            print(f"PASS {key} {len(here)} files")
            continue
        failed = True
        for path in sorted(here.keys() | there.keys(), key=str.encode):
            if path not in here:
                reason = "missing"
            elif path not in there:
                reason = "extra"
            elif here[path] != there[path]:
                offset = first_difference(run / folder / path, reference / folder / path)
                reason = f"bytes {here[path][0]}/{there[path][0]} first difference at {offset}"
            else:
                continue
            print(f"DIFF {key} {path} {reason}")
    return int(failed)


def first_difference(left, right):
    offset = 0
    with left.open("rb") as a, right.open("rb") as b:
        while True:
            x, y = a.read(65536), b.read(65536)
            if x != y:
                return offset + next((i for i, (s, t) in enumerate(zip(x, y)) if s != t), min(len(x), len(y)))
            offset += len(x)


if __name__ == "__main__":
    sys.exit(main())

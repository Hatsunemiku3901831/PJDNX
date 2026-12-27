"""Build and inspect the pinned JP 1.0.8 NVN libraries with NXNative's Apple tools."""

import argparse
import json
import re
import shutil
import struct
import subprocess
import sys
from collections import Counter
from hashlib import sha256

from . import nx
from .common import (
    GAME, MAC_PIN, NX, TITLE, WORK, digest, read, require, save, stage, tool_env,
    validate_mac_nx,
)

ROOT = WORK / "mac/graphics"
TOOLS = NX / "dm/gfx/tools"
CHAIN = "52ce8b6964cb"
PAIR_TABLES = {
    "geo_pairs.tsv": "677a6e9faf7f3dc862451c756d0c9aa0deac5d1de8685151ab1d2cff4e0ca73a",
    "mesh_pairs.tsv": "b13b090c904bbc61acffb3e13bb32e6e0cd51d1112ff905c0d64221708956dc4",
    "pso_pairs.tsv": "09fd880a623bde41a350fcd1f162950f012143a484ff326570d03c20792a2185",
    "shader_pairs.tsv": "1c84a21f4425bf83e4c10270afd3c48d3371961779ff28c0829f06de210177ff",
}
VARIANTS = {"alpha": "bx", "pull": "bp", "fetch": "bf", "vin": "bv"}


INPUTS = {
    "pkg/ps_shader.bin": "24884ab87336680177f9956aad25b478fc42b700627e3464f77cf110cbb5cfdf",
    "pkg/vs_shader.bin": "b5b4fa6e29cb67ce6e7d827352894fb9ff204bc61abbd6b471c97eeb5823daf2",
    "tables/shader_map.tsv": "fe95f1ce407ec738ef7c3f7d1d7eac87ab3f0f0908e3ee7cb10f9dccf02b8db9",
    "tables/shader_facts.tsv": "ac50e302bec693d63dff93495805764852109994aa76783bd5de2bd46b0f7a59",
}


def checked_inputs(split):
    inputs = {}
    for name, expected in INPUTS.items():
        data = (split / name).read_bytes()
        require(sha256(data).hexdigest() == expected, f"unexpected JP shader input: {name}")
        inputs[name] = data
    require(
        all(not row or row.startswith(b"#") for row in inputs["tables/shader_facts.tsv"].splitlines()),
        "non-empty shader query table requires new handling",
    )
    return inputs


def records(package, stage):
    """Only the single-program Maxwell graphics layout present in this JP split."""
    offsets = [m.start() for m in re.finditer(b"BTCDBTCD", package)]
    require(offsets and offsets[0] == 0, "bad package start")
    for index, (start, stop) in enumerate(zip(offsets, offsets[1:] + [len(package)])):
        raw = package[start:stop]
        key = raw[8:16].hex()
        where = f"{stage}[{index}] {key}"
        marker = raw.find(b"\x34\x12\x76\x98", 0x38)
        require(marker >= 0x38 + 0x80 and len(raw) - marker >= 0x719, f"{where}: missing control")
        code, ctl = raw[0x38:marker], raw[marker:]
        require(code[:4] == b"\x78\x56\x34\x12", f"{where}: invalid Maxwell header")
        sph = struct.unpack_from("<I", code, 0x30)[0]
        require(
            (sph & 31, (sph >> 10) & 15) == {"vs": (1, 1), "ps": (2, 5)}[stage],
            f"{where}: unsupported program or stage",
        )
        require(not any(ctl[0x6DC:0x6E4]), f"{where}: unsupported transform feedback")
        fixed, total = struct.unpack_from("<II", ctl, 0x700)
        require(
            0x80 <= fixed <= total == len(code) and total - fixed in (0, 256), f"{where}: bad c1 bounds"
        )
        job = {
            "key": key,
            "stage": stage,
            "c1": code[fixed:total].hex(),
            "tex": {},
            "img": {},
            "attr": {},
            "fout": {},
            "debug": True,
            "reduced": True,
            "no_facts": True,
        }
        if stage == "ps" and ctl[0x718] and not (struct.unpack_from("<I", code, 0x7C)[0] & 2):
            job["early_fragment_tests"] = True
        yield job, code[0x30:]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sources", action="store_true", help="Only prepare MSL and reflection")
    parser.add_argument("--verify", action="store_true", help="Reopen a published build")
    args = parser.parse_args()
    index = nx.setup(validator=validate_mac_nx, output=ROOT, revision=MAC_PIN)
    if args.verify:
        inputs = checked_inputs(ROOT / "split")
    else:
        nx.check_paths(index)
        inputs = resplit()
    jobs = shader_keys(inputs)
    dest = ROOT / ("sources" if args.sources else "result")
    if args.verify:
        report = inspect(dest, jobs, args.sources)
        require(report == read(dest / "report.json"), "published graphics files changed")
    else:
        with stage(dest) as out:
            build(out, jobs, args.sources)
            report = inspect(out, jobs, args.sources)
            save(out / "report.json", report)
    print(dest, report["stages"], report["libraries"])


def shader_keys(inputs):
    # hle_nvn.c nvn_ctl_lens/keys_hash: each JP control block supplies at least 0x880.
    jobs = {}
    for kind in ("vs", "ps"):
        package = inputs[f"pkg/{kind}_shader.bin"]
        parts = package.split(b"BTCDBTCD")[1:]
        for (job, _), part in zip(records(package, kind), parts, strict=True):
            key = job["key"]
            split = part.index(b"\x34\x12\x76\x98", 48)
            code, ctl = part[48:split], part[split:]
            own = int.from_bytes(ctl[32:36], "little")
            length = own if 0x760 <= own < 0x880 else 0x880
            require(sha256(ctl[:length] + code).hexdigest()[:16] == key, f"NVN key: {key}")
            jobs[key] = kind
    require(Counter(jobs.values()) == {"vs": 404, "ps": 404}, "incomplete JP shader set")
    return jobs


def environment(out):
    env = {k: v for k, v in tool_env().items() if not k.startswith("DMSH_")
           and not k.startswith("XLATE") and k not in ("SPIRV_CROSS", "IOSOUT", "SDKROOT")}
    return dict(env, WORK=str(out), TMPDIR=str(out), DM_GAMES_DIR=str(out),
                XLATE=str(TOOLS / "dmsh_xlate_bin/dmsh_xlate"),
                SPIRV_CROSS=str(TOOLS / "spirv_cross_bin/spirv-cross"))


def resplit():
    with stage(ROOT / "split") as out:
        (out / "tables").mkdir()
        cmd = [
            sys.executable, "-B", TOOLS / "shader_split.py", "--json-paths",
            json.dumps([str(nx.ROM)]), json.dumps([str(nx.EXE / "main")]), out / "pkg",
            *(out / "tables" / name for name in nx.TABLES),
            json.dumps([str(nx.AOC[key]) for key in nx.DLC]),
        ]
        env = environment(out) | {"DM_GAMES_DIR": str(GAME.parent)}
        log = ROOT / "split.log"
        with log.open("w") as stream:
            status = subprocess.run(cmd, cwd=out, env=env, stdout=stream, stderr=subprocess.STDOUT)
        require(status.returncode == 0 and "[RED]" not in log.read_text(), f"split failed: {log}")
        expected = set(INPUTS) | {"tables/" + name for name in PAIR_TABLES}
        actual = {str(p.relative_to(out)) for folder in ("pkg", "tables") for p in (out / folder).iterdir()}
        require(actual == expected, f"unexpected split entries: {actual ^ expected}")
        # Reproduce the frozen JP tables and hence the original chain input stamp.
        for path in (out / "tables").glob("*.tsv"):
            path.write_bytes(path.read_bytes().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"))
        for name, sha in PAIR_TABLES.items():
            require(digest(out / "tables" / name) == sha, f"changed JP split: {name}")
        return checked_inputs(out)


def build(out, jobs, sources):
    profile = out / TITLE
    profile.mkdir()
    shutil.copyfile(GAME / "game.tsv", profile / "game.tsv")
    tables = {k.removeprefix("tables/"): v for k, v in INPUTS.items() if k.startswith("tables/")}
    for name, expected in (PAIR_TABLES | tables).items():
        shutil.copyfile(ROOT / "split/tables" / name, profile / name)
        require(digest(profile / name) == expected,
                f"unexpected split table: {name}")
    env = environment(out)
    driver = "dmsh_build.py" if sources else "own_compilers.py"
    cmd = [sys.executable, "-B", TOOLS / driver, ROOT / "split/pkg", out / "mac"]
    if sources:
        env["DMSH_SOURCE_ONLY"] = "1"
        cmd.extend(jobs)
    else:
        cache = ROOT / "cache"
        cache.mkdir(exist_ok=True)
        env.update(IOSOUT=str(out / "ios"), DMSH_TARGETS="mac,ios", J="8",
                   DMSH_CAS=str(cache), DMSH_PROGRESS=str(ROOT / "progress.json"))
        versions = {}
        for sdk in ("iphoneos", "macosx"):
            versions[sdk] = subprocess.check_output(
                ["xcrun", "-sdk", sdk, "metal", "--version"], text=True, env=env
            ).splitlines()[0]
        save(out / "compilers.json", versions)
    log = ROOT / ("sources.log" if sources else "build.log")
    with log.open("w") as stream:
        status = subprocess.run(cmd, cwd=out, env=env, stdout=stream, stderr=subprocess.STDOUT)
    require(status.returncode == 0, f"dmsh_build failed, see {log}")
    shutil.copyfile(log, out / "build.log")


def verify_library(view, jobs, sdk=None):
    suffix = ".runtime.metal" if not sdk else ".metallib"
    counts = Counter()
    bindings = Counter()
    for key, kind in jobs.items():
        ref = json.loads((view / (key + "_b.json")).read_text())
        require((ref["dm_ctl"], ref["chain"], ref["stage"]) == (key, CHAIN, kind),
                f"wrong reflection: {key}")
        require(not ref["drv_unfillable"] and not ref.get("entries_lost"), f"lost inputs: {key}")
        if sdk:
            require(f"-sdk {sdk} " in ref["chain_metal"], f"expected {sdk}: {key}")
        bindings.update(b["kind"] for b in ref["bindings"])
        for tag in ["b", *(tag for field, tag in VARIANTS.items() if field in ref)]:
            path = view / f"{key}_{tag}{suffix}"
            data = path.read_bytes()
            require(data and (not sdk or data.startswith(b"MTLB")), f"invalid library: {path.name}")
            counts[tag] += 1
    return dict(counts), dict(bindings)


def inspect(out, jobs, sources):
    sys.path.insert(0, str(NX / "dm/tools"))
    import shader_lib

    mac = out / "mac" / f"b-{CHAIN}.img"
    ios = out / "ios" / mac.name
    profile = out / TITLE
    require((profile / "game.tsv").read_bytes() == (GAME / "game.tsv").read_bytes(),
            "stale game profile")
    results = json.loads((shader_lib.view(mac) / "_b_build.json").read_text())
    require(Counter(row["key"] for row in results if row["st"] == "ok") == Counter(jobs.keys()),
            "incomplete translation")
    files = [mac, *sorted(profile.glob("*.tsv"))]
    inputs = subprocess.check_output(
        [sys.executable, "-B", TOOLS / "dmsh_chain.py", "--inputs"], env=environment(out), text=True
    ).strip()
    counts, bindings = verify_library(shader_lib.view(mac), jobs, None if sources else "macosx")
    if not sources:
        files.extend([ios, out / "compilers.json"])
        require(verify_library(shader_lib.view(ios), jobs, "iphoneos") == (counts, bindings),
                "platform reflection counts differ")
        for path in (mac, ios):
            require(shader_lib.read_stamp(path) == {"game": TITLE, "inputs": inputs},
                    f"wrong stamp: {path}")
        for name in ("c1_full.tsv", "cb_extent.tsv"):
            require((profile / name).read_text().startswith(shader_lib.table_head(ios)),
                    f"wrong stamp: {name}")
    require(counts == {"b": 808, "bx": 404, "bp": 301, "bf": 299, "bv": 18}, "lost variants")
    return dict(upstream=MAC_PIN, chain=CHAIN, inputs=inputs, sources_only=sources,
                stages=dict(Counter(jobs.values())), libraries=counts, bindings=bindings,
                sha256={str(p.relative_to(out)): digest(p) for p in files})


if __name__ == "__main__":
    main()

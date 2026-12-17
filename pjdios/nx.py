"""Offline NXNative stages. No guest execution, network access, signing or keys."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

from .common import (
    DLC,
    INDEX,
    INDEX_HASH,
    MODULES,
    AOC, EXEFS as EXE, ROMFS as ROM, MOUNTS, source, NS,
    NX,
    MAC_PIN,
    PRIVATE,
    PROFILE,
    ROLES,
    TITLE,
    VERSION,
    digest,
    inventory,
    read,
    require,
    save,
    stage,
    tool_env,
    validate_nx,
)

OUT = PRIVATE / "nx"
TABLES = ("shader_map.tsv", "shader_facts.tsv", "shader_pairs.tsv", "pso_pairs.tsv")
REPORT = "fb4f78849612090606a440773586995ac2cc4742626071d0f26a7345822ff196"


def setup(*, validator=validate_nx, output=OUT, revision=MAC_PIN):
    validator()
    output.mkdir(parents=True, exist_ok=True)
    for folder in ("dm/tools", "dm/games"):
        sys.path.insert(0, str(NX / folder))
    os.environ.update(tool_env())
    import game
    import npdm

    profile = game.Game(PROFILE)
    require(
        profile.title_id == int(TITLE, 16) == npdm.program_id((EXE / "main.npdm").read_bytes()),
        "JP NPDM or profile mismatch",
    )
    require(
        profile.words("modules") == list(MODULES) and profile.get("package") == "v524288",
        "profile module roles/version changed",
    )
    require(digest(INDEX) == INDEX_HASH, "unexpected content index, need the frozen JP 1.0.8 index")
    doc = read(INDEX)
    require(
        doc["titleId"] == TITLE and doc["gameVersion"] == VERSION and sorted(doc["dlc"]) == list(DLC),
        "title/version/DLC mismatch",
    )
    index = {f["path"]: (f["bytes"], f["sha256"]) for f in doc["files"]}
    require(len(index) == len(doc["files"]), "duplicate content path")
    require(set(inventory(EXE)) == {*ROLES, "main.npdm"}, "unexpected ExeFS files")
    builds = profile.builds()["v524288"]
    require(builds["display"] == VERSION, "display version mismatch")
    metadata = {}
    for role in (*ROLES, "main.npdm"):
        path = EXE / role
        size, sha = index["code/updated/exefs/" + role]
        require(path.stat().st_size == size and digest(path) == sha, f"module hash mismatch: {role}")
        with path.open("rb") as f:
            header = f.read(0x100)
        if role == "main.npdm":
            continue
        bid = header[64:80].hex()
        expected = "b3a9ec8c848106ca724f7893825e387d" if role == "rtld" else builds[role]
        require(header[:4] == b"NSO0" and bid == expected, f"build ID: {role}")
        metadata[role] = dict(
            sha256=sha,
            build=bid,
            full=header[64:96].hex(),
            bss=int.from_bytes(header[60:64], "little"),
            handling="host-loader" if role == "rtld" else "rewrite",
        )
    save(
        output / "modules.json",
        dict(nxnative=revision, title=TITLE, modules=metadata, profile=digest(PROFILE / "game.tsv")),
    )
    return index


def check_paths(index):
    actual = {
        prefix + "/" + path
        for prefix, folder in MOUNTS.items()
        for path in inventory(folder)
    }
    require(set(AOC) == set(DLC), "unexpected DLC set")
    require(actual == set(index), f"content path mismatch: {sorted(actual ^ set(index))[:8]}")


def verify(index):
    check_paths(index)

    def compare(entry):
        rel, (size, sha) = entry
        f = source(rel)
        require(f.stat().st_size == size and digest(f) == sha, f"content mismatch: {rel}")

    with ThreadPoolExecutor(4) as pool:
        list(pool.map(compare, index.items()))
    report = NS / "verification.json"
    require(report.is_file(), f"本机历史核验需要 {report}")
    require(digest(report) == REPORT, "unexpected verification record")
    history = read(report)
    failed = [i["nca"] for i in history["items"] if i["signature_failures"]]
    result = dict(
        files=len(index),
        bytes=sum(size for size, _ in index.values()),
        sha256Index=INDEX_HASH,
        title=TITLE,
        version=VERSION,
        dlc=DLC,
        historicalNcaSignatureFailures=failed,
        ncaReverified=False,
    )
    save(OUT / "verified.json", result)
    print(
        f"SHA256 OK {len(index)} files, {result['bytes']} bytes. Historical NCA signature failures: {len(failed)}."
    )


def run(logname, script, *args):
    path = OUT / (logname + ".log")
    with path.open("wb") as log:
        proc = subprocess.run(
            [sys.executable, "-B", "-X", "utf8", NX / script, *args],
            env=tool_env(),
            stdout=log,
            stderr=subprocess.STDOUT,
            cwd=OUT,
        )
    report = path.read_text("utf-8", errors="replace")
    require(proc.returncode == 0, f"{script} exit {proc.returncode} ({path})\n{report[-1600:]}")
    return report


def rewrite(index):
    from tool_inputs import missing_rewrite_outputs

    with stage(OUT / "patched") as dest:

        def patch(role):
            msg = run("rewrite-" + role, "dm/tools/patch_nso.py", EXE / role, dest, role)
            print(msg.strip()[-430:], flush=True)
            # Upstream text files opened with platform newline on Windows are consumed by C on Darwin.
            for f in dest.glob(role + ".*.tsv"):
                data = f.read_bytes()
                f.write_bytes(data.replace(b"\r\n", b"\n"))
            require((dest / (role + ".patched.bin")).stat().st_size > 0, f"empty {role}")

        with ThreadPoolExecutor(3) as pool:
            list(pool.map(patch, MODULES))
        missing = missing_rewrite_outputs(dest, MODULES, False)
        require(not missing, f"incomplete rewrite: {missing}")
        require(
            all(digest(EXE / name) == index[f"code/updated/exefs/{name}"][1] for name in ROLES),
            "NSO changed while rewriting",
        )
        save(dest / "pjd-output.json", {p.name: digest(p) for p in dest.iterdir()})


def images(index):
    import romfs_image

    check_paths(index)
    with stage(OUT / "images") as work:
        root = work / "extract/v524288"
        shutil.copytree(EXE, root / "ExeFS")
        (work / "aoc").mkdir()
        mounts = [("game/romfs/", ROM, root / "RomFS.img")] + [
            (f"dlc/{k}/romfs/", AOC[k], work / f"aoc/{int(k, 16) - int(TITLE, 16) - 4096}.img") for k in DLC
        ]
        summary = {}
        for prefix, folder, path in mounts:
            romfs_image.pack(folder, path)
            lengths = {
                p.removeprefix(prefix): size for p, (size, _) in index.items() if p.startswith(prefix)
            }
            items = {
                p: (off, size)
                for p, (directory, off, size) in romfs_image.read_index(path).items()
                if not directory
            }
            require({k: n for k, (_, n) in items.items()} == lengths, f"{prefix} index mismatch")
            with path.open("rb") as file:
                for rel, (offset, size) in sorted(items.items(), key=lambda row: row[1][0]):
                    file.seek(offset)
                    h = hashlib.sha256()
                    while size:
                        b = file.read(min(2**20, size))
                        require(b, f"truncated {prefix}{rel}")
                        h.update(b)
                        size -= len(b)
                    require(h.hexdigest() == index[prefix + rel][1], f"readback mismatch: {prefix}{rel}")
            print(prefix, len(items), path.name, flush=True)
            summary[path.relative_to(work).as_posix()] = dict(
                folder=prefix, files=len(items), bytes=path.stat().st_size, sha256=digest(path)
            )
        save(work / "readback.json", summary)


def shaders(index):
    check_paths(index)

    def paths(values):
        return json.dumps([v.as_posix() for v in values])

    with stage(OUT / "split") as dest:
        (dest / "tables").mkdir()
        report = run(
            "shader-split",
            "dm/gfx/tools/shader_split.py",
            "--json-paths",
            paths([ROM]),
            paths([EXE / "main"]),
            dest / "pkg",
            *(dest / "tables" / n for n in TABLES),
            paths([AOC[k] for k in DLC]),
        )
        print(report[-1100:])
        require(
            re.search(r"shaders: [1-9]\d* \(", report) and "[RED]" not in report,
            "shader split incomplete, see shader-split.log",
        )
        require(all((dest / "tables" / k).is_file() for k in TABLES), "missing shader table")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = {"verify": verify, "rewrite": rewrite, "images": images, "shaders": shaders}
    parser.add_argument("stages", nargs="+", choices=actions)
    args = parser.parse_args()
    # An Apple image refresh must not relabel the archived Windows rewrite.
    index = setup(output=PRIVATE / "mac/images" if args.stages == ["images"] else OUT)
    for name in args.stages:
        print(f"== {name} ==", flush=True)
        actions[name](index)


if __name__ == "__main__":
    main()

"""Generate an opt-in JP 1.0.8 experiment profile, never the control build."""

import os
import shutil
import struct
import subprocess
import sys
from hashlib import sha256

from .common import (
    MODULES,
    EXEFS,
    NX,
    MAC_PIN,
    PRIVATE,
    TITLE,
    VERSION,
    digest,
    read,
    require,
    save,
    stage,
    tool_env,
    validate_nx,
)

MAIN_SHA = "fd61b057421968e121cbf22801f1898e6599daea1f50db10601be8e8bf5682ce"
BUILD = "e2c90615267660a5a9d164454fdc99ca1c348268000000000000000000000000"
GATE = 18
OUT = PRIVATE / "extension"
# Offset, original word, PV register, destination pointer register, BL to registry.
STORES = (
    (0xC5630, 0xB9000020, 0, 1, 0xC5634),
    (0xC5B78, 0xB9000261, 1, 19, 0xC5B84),
    (0xC5F4C, 0xB9000020, 0, 1, 0xC5F50),
    (0xC6648, 0xB9000380, 0, 28, 0xC6650),
    (0xC68B0, 0xB9000340, 0, 26, 0xC68B8),
    (0xC6B0C, 0xB9000360, 0, 27, 0xC6B14),
    (0xC88AC, 0xB9000281, 1, 20, 0xC88B8),
    (0xC8B58, 0xB9000261, 1, 19, 0xC8B64),
    (0xC9DB4, 0xB90002A0, 0, 21, 0xC9DBC),
    (0xCA06C, 0xB9000280, 0, 20, 0xCA074),
    (0xCA3B4, 0xB90002A0, 0, 21, 0xCA3BC),
)
EVENTS = (
    (0xC9318, 0xB9400280, "load: before reading record PV"),
    (0xC932C, 0xF1000739, "load: before decrementing remaining records"),
    (0xC90E0, 0xAA1303E0, "write: primary record count in x0"),
    (0xC9540, 0x394002C8, "commit: nn::fs::Commit result in w0"),
)


def sites():
    result = [(off, word, f"create: STR w{pv}, [x{pointer}]") for off, word, pv, pointer, _ in STORES]
    return [
        (off, GATE | (index << 8), f"{word:08x}", reason)
        for index, (off, word, reason) in enumerate(result + list(EVENTS), 1)
    ]


def direct_calls(text, target):
    for index, (word,) in enumerate(struct.iter_unpack("<I", text)):
        if word >> 26 not in (0b100101, 0b000101):
            continue
        distance = (word & 0x1FFFFFF) - (word & 0x2000000)
        if (index + distance) * 4 == target:
            yield index * 4


def verify_words(text):
    for offset, _, original, _ in sites():
        require(
            text[offset : offset + 4] == int(original, 16).to_bytes(4, "little"),
            f"main +{offset:#x}: expected {original}",
        )
    for off, word, pv, pointer, call in STORES:
        require(word == 0xB9000000 | (pointer << 5) | pv, f"store register mismatch {off:#x}")
        expected = ([0x2A0103E0] if pv else []) + (
            [0xAA0003E1 | (pointer << 16)] if pointer != 1 else []
        )
        expected.append(0x94000000 | (((0xC7F60 - call) // 4) & 0x3FFFFFF))
        require(
            text[off + 4 : call + 4] == struct.pack(f"<{len(expected)}I", *expected),
            f"main +{off:#x}: register transfer or registration changed",
        )
    calls = list(direct_calls(text, 0xC7F60))
    require(
        calls == sorted([x[-1] for x in STORES] + [0xC9328]), f"registration call set changed: {calls}"
    )
    return calls


def load_main():
    data = (EXEFS / "main").read_bytes()
    require(
        sha256(data).hexdigest() == MAIN_SHA and data[:4] == b"NSO0" and data[64:96].hex() == BUILD,
        "expected JP main NSO v524288",
    )
    sys.path.insert(0, str(NX / "dm/tools"))
    try:
        import nso

        module = nso.load(data, "main")
    finally:
        sys.path.pop(0)
    require(module.build_id.hex() == BUILD and module.text_end == 0x9EA580, "wrong JP text")
    return module.image[: module.text_end]


def run():
    validate_nx()
    calls = verify_words(load_main())
    with stage(OUT / "profile") as profile:
        folder = profile / TITLE
        folder.mkdir()
        (folder / "patches.py").write_text(
            "# Experimental only. Requires features/song-limit/native before guest start.\n"
            f"OBS = {{{BUILD[:32]!r}: {sites()!r}}}\n",
            encoding="utf-8",
        )
        save(
            profile / "sites.json",
            {
                "title": TITLE,
                "version": VERSION,
                "build": BUILD,
                "main_sha256": MAIN_SHA,
                "direct_registrations": calls,
                "nxnative": MAC_PIN,
                "sites": sites(),
                "experiment_only": True,
            },
        )
    print(f"Verified {len(calls)} registration paths, generated {len(sites())} observation sites.")


def trial_rewrite():
    env = tool_env()
    env["DM_GAMES_DIR"] += os.pathsep + str(OUT / "profile")
    original = PRIVATE / "nx/patched"
    inventory = read(original / "pjd-output.json")
    require(
        all(digest(original / name) == value for name, value in inventory.items()),
        "stale baseline rewrite",
    )
    with stage(OUT / "rewrite") as work:
        proc = subprocess.run(
            [
                sys.executable,
                "-B",
                "-X",
                "utf8",
                NX / "dm/tools/patch_nso.py",
                EXEFS / "main",
                work,
                "main",
            ],
            cwd=work,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        require(proc.returncode == 0, proc.stdout.decode("utf-8", "replace")[-1500:])
        (work / "log.txt").write_bytes(proc.stdout)
        observed = [
            row.split("\t")
            for row in (work / "main.obs.tsv").read_text("utf-8").splitlines()
            if not row.startswith("#")
        ]
        require(
            observed == [[hex(a), str(b), c, d] for a, b, c, d in sites()],
            "unexpected observation table",
        )
        gates = [line.split("\t") for line in (work / "main.gates.tsv").read_text("utf-8").splitlines()]
        require(
            sorted((int(row[3], 0), int(row[2])) for row in gates if row[1] == "obs")
            == sorted((off, oid) for off, oid, _, _ in sites()),
            "unexpected gate table",
        )
        embed_trial(work, original, inventory, env)


def embed_trial(work, original, inventory, env):
    """Assemble a local mixed-role experiment and verify each section."""
    from .embed import check_role, clang_path, sections

    for name in inventory:
        if name.startswith(tuple(role + "." for role in MODULES if role != "main")):
            shutil.copyfile(original / name, work / name)
    for table in work.glob("*.tsv"):
        table.write_text(table.read_text("utf-8"), encoding="utf-8", newline="\n")
    asm, obj = work / "modules.S", work / "modules.o"
    flags = subprocess.check_output(
        [sys.executable, "-B", "-X", "utf8", NX / "dm/ios/tools/gen_embed.py", ".", asm.name, *MODULES],
        cwd=work,
        env=env,
    )
    asm.write_text(asm.read_text("utf-8").replace("\\", "/"), encoding="utf-8", newline="\n")
    subprocess.run(
        [
            clang_path(),
            "--target=arm64-apple-ios26.0",
            "-c",
            "-x",
            "assembler",
            asm.name,
            "-o",
            obj.name,
        ],
        cwd=work,
        env=env,
        check=True,
    )
    parts = sections(obj.read_bytes())
    summary = {}
    for name in MODULES:
        summary[name] = check_role(work, name)
        pieces = [
            ("__TEXT", f"__dm{name}x0"),
            (f"__DM{name}W", "__img"),
            ("__TEXT", f"__dm{name}x1"),
        ]
        raw = (work / f"{name}.patched.bin").read_bytes()
        embedded = b"".join(parts.pop(pair) for pair in pieces)
        require(embedded == raw + bytes(-len(raw) % 0x4000), f"bad embedding: {name}")
    require(not parts, f"unrecognized sections: {parts.keys()}")
    save(work / "trial.json", {"modules": summary, "flags": flags.decode(), "object": digest(obj)})
    print("Trial main SHA-256:", digest(work / "main.patched.bin"))


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trial-rewrite", action="store_true")
    args = parser.parse_args()
    run()
    if args.trial_rewrite:
        trial_rewrite()

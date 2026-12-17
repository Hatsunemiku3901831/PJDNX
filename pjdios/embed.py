"""Build and read back the iOS Mach-O module object with Clang's integrated assembler."""

import os
import shutil
import struct
import subprocess

from .common import MODULES, digest, read, require, save, stage
from .nx import EXE, OUT, run, setup

PAGE = 0x4000


def sections(obj, *, linked=False):
    magic, cpu, _, kind, count, size, _, _ = struct.unpack_from("<8I", obj)
    require(
        (magic, cpu, kind) == (0xFEEDFACF, 0x0100000C, 2 if linked else 1),
        "not an arm64 Mach-O object",
    )
    wanted = {
        pair for role in MODULES for pair in (
            ("__TEXT", f"__dm{role}x0"), (f"__DM{role}W", "__img"),
            ("__TEXT", f"__dm{role}x1"),
        )
    }
    cursor = 32
    found = {}
    ios = False
    for _ in range(count):
        command, length = struct.unpack_from("<II", obj, cursor)
        require(8 <= length <= 32 + size - cursor, "damaged load command")
        if command == 0x32:  # LC_BUILD_VERSION, PLATFORM_IOS
            ios = struct.unpack_from("<I", obj, cursor + 8)[0] == 2
        if command == 0x19:  # LC_SEGMENT_64
            nsects = struct.unpack_from("<I", obj, cursor + 64)[0]
            require(72 + nsects * 80 <= length, "truncated section list")
            for i in range(nsects):
                sec, seg, address, n, start, alignment = struct.unpack_from(
                    "<16s16sQQII", obj, cursor + 72 + 80 * i
                )
                if not n:
                    continue
                key = tuple(x.rstrip(b"\0").decode() for x in (seg, sec))
                if linked and key not in wanted:
                    continue
                require(
                    key not in found
                    and alignment >= 14
                    and address % PAGE == n % PAGE == 0
                    and start >= 32 + size
                    and start + n <= len(obj),
                    f"invalid section {key}",
                )
                found[key] = memoryview(obj)[start : start + n]
        cursor += length
    require(ios and cursor == 32 + size, "expected iOS platform and complete commands")
    return found


def check_role(folder, role):
    import nso

    original = nso.read(EXE / role)

    def lines(ext):
        return (folder / f"{role}.{ext}.tsv").read_text("utf-8").splitlines()

    hdr = dict(line[2:].split(maxsplit=1) for line in lines("fixups") if line.startswith("# "))
    require(hdr["BUILD_ID"] == original.build_id[:16].hex(), f"{role}: build ID mismatch")
    image = (folder / f"{role}.patched.bin").read_bytes()
    require(int(hdr["TEXT_END"], 0) == original.text_end, f"{role}: text size")
    # Recorded explicit cuts must match the actual NSO, even when two roles are byte-identical.
    cuts = 0
    for row in lines("cuts"):
        if row.startswith("#"):
            continue
        offset, before, after, _ = row.split("\t", 3)
        at = int(offset, 0)
        a, b = bytes.fromhex(before), bytes.fromhex(after)
        require(
            at >= 0
            and len(a) == len(b)
            and original.image[at : at + len(a)] == a
            and image[at : at + len(b)] == b,
            f"{role}: bad instruction at {offset}",
        )
        cuts += 1
    for row in lines("obs"):
        if not row.startswith("#"):
            offset, _, before, _ = row.split("\t", 3)
            require(
                struct.unpack_from("<I", original.image, int(offset, 0))[0] == int(before, 16),
                f"{role}: original observation bytes at {offset}",
            )
    return dict(
        bytes=len(image),
        sha256=digest(folder / f"{role}.patched.bin"),
        cuts=cuts,
        gates=len(lines("gates")),
        patchOffset=int(hdr["PATCH_OFF"], 0),
    )


def clang_path():
    compiler = os.environ.get("PJD_CLANG") or shutil.which("clang")
    if compiler:
        return compiler
    raise FileNotFoundError("clang missing from PATH, set PJD_CLANG")


def main():
    setup()
    folder = OUT / "patched"
    expected = read(folder / "pjd-output.json")
    require(
        {p.name: digest(p) for p in folder.iterdir() if p.name != "pjd-output.json"} == expected,
        "stale or modified rewrite",
    )
    compiler = clang_path()
    with stage(OUT / "embed") as dest:
        result = {name: check_role(folder, name) for name in MODULES}
        asm, obj = dest / "modules.S", dest / "modules.o"
        flags = run("embed", "dm/ios/tools/gen_embed.py", folder, asm, *MODULES)
        asm.write_text(asm.read_text("utf-8").replace("\\", "/"), "utf-8", newline="\n")
        subprocess.run(
            [compiler, "--target=arm64-apple-ios26.0", "-c", "-x", "assembler", asm, "-o", obj],
            check=True,
        )
        parts = sections(obj.read_bytes())
        for name in MODULES:
            pieces = [
                ("__TEXT", f"__dm{name}x0"),
                (f"__DM{name}W", "__img"),
                ("__TEXT", f"__dm{name}x1"),
            ]
            embedded = b"".join(parts.pop(pair) for pair in pieces)
            raw = (folder / f"{name}.patched.bin").read_bytes()
            require(embedded == raw + bytes(-len(raw) % PAGE), f"Mach-O bytes differ for {name}")
        require(not parts, f"unexpected sections: {list(parts)}")
        save(dest / "report.json", dict(modules=result, sha256=digest(obj), flags=flags.strip()))
        print(f"iOS arm64 object, {len(result) * 3} sections verified. {obj.stat().st_size} bytes")


if __name__ == "__main__":
    main()

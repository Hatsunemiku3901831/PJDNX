"""Execute only the short NXNative observation stubs on Windows with synthetic registers and memory."""

import struct
import sys

from . import lyric_hooks, score_hooks
from .common import PRIVATE, digest, read, require, save

OUT = PRIVATE / "arm64"
# PyPI unicorn 2.1.4 cp37-abi3-win_amd64. Isolated project-local dependency.
DLL = "010d85dce84b8f6ffaec3d5420f1b5f7768f859eb831be574c7da23e656ee8f1"
BASE, TLS, HOST = 0x100000000, 0x210000000, 0x220000000
HEAP, STACK = 0x230000000, 0x240000000
ORIGINAL, EXTRA = HEAP + 0x100, HEAP + 0x400
FLAGS = 0xA0000000


def initial(gate, event):
    regs = [0x41000000 + 0x10 * i for i in range(31)]
    if gate == 18:
        if event <= 11:
            word = int(score_hooks.sites()[event - 1][2], 16)
            pv, dst = word & 31, word >> 5 & 31
            regs[pv], regs[dst] = 910, ORIGINAL
        elif event == 12:
            regs[20] = ORIGINAL
        elif event == 13:
            regs[25] = 1
        elif event == 14:
            regs[0], regs[19] = 1, 320
        elif event == 15:
            regs[0], regs[22] = 0, ORIGINAL
    else:
        if event == 1:
            regs[19] = ORIGINAL
        elif event == 2:
            regs[19], regs[2] = ORIGINAL, 76
        elif event == 3:
            regs[21] = ORIGINAL
        elif event == 4:
            regs[0] = 99
        elif event == 5:
            regs[0], regs[11] = ORIGINAL - 64, 64
        elif event == 6:
            regs[21] = ORIGINAL
        elif event == 7:
            regs[8], regs[9] = ORIGINAL - 64, 64
    return regs


def expected(gate, event, alternate):
    """Register effects requested by the mock observer and by the original single word."""
    regs = initial(gate, event)
    memory = bytearray([0x5A] * 4096)
    flags = FLAGS
    changes = {}
    if gate == 18:
        if event <= 11:
            word = int(score_hooks.sites()[event - 1][2], 16)
            pv, dst = word & 31, word >> 5 & 31
            if alternate:
                changes[dst] = EXTRA
            struct.pack_into("<I", memory, changes.get(dst, ORIGINAL) - HEAP, regs[pv])
        elif event == 12:
            regs[0] = 0x5A5A5A5A
        elif event == 13:
            if alternate:
                changes[20] = EXTRA
                changes[25] = 98
            regs[25] = changes.get(25, regs[25]) - 1
            flags = 0x20000000 if alternate else 0x60000000
        elif event == 14:
            regs[0] = regs[19]
        else:
            regs[8] = 0x5A
    else:
        if event in (1, 5, 6, 7):
            struct.pack_into("<Q", memory, ORIGINAL - HEAP, 0)
        elif event == 2:
            if alternate:
                changes[19], changes[2] = EXTRA, 256
            regs[0] = changes.get(19, ORIGINAL)
        elif event == 3:
            if alternate:
                changes[21] = EXTRA
            regs[1] = changes.get(21, ORIGINAL)
        else:
            regs[8] = 0x3C
    for index, val in changes.items():
        if index != 25:
            regs[index] = val
    return changes, regs, flags, memory


def execute(uc, arm, layout, blob, row, alternate):
    gate, event = row["event"] & 255, row["event"] >> 8
    site, entry, ret = (int(row[f], 0) for f in ("site", "entry", "ret"))
    require(ret - entry == 32 and int(row["resume"], 0) == site + 4, "unexpected observer length")
    code = int(layout["FILE_IMAGE_LEN"], 0) + entry - int(layout["PATCH_OFF"], 0)
    page = BASE + int(layout["KEY_PAGE_OFF"], 0)
    slot = int(layout["KEY_KGATE_IDX"])
    cpu = uc.Uc(uc.UC_ARCH_ARM64, uc.UC_MODE_ARM)
    for region in (BASE + site, BASE + entry, page, TLS, HOST, HEAP, STACK):
        cpu.mem_map(region & -4096, 8192)
    # No game function or host binary is mapped. The only original word is
    # the verified instruction replayed at the end of this generated gate.
    cpu.mem_write(BASE + site, blob[site : site + 4])
    cpu.mem_write(BASE + entry, blob[code : code + 44])
    cpu.mem_write(page + slot * 8, struct.pack("<Q", 64))
    cpu.mem_write(TLS + 64, struct.pack("<Q", HOST))
    cpu.mem_write(HOST, struct.pack("<I", 0xD65F03C0))  # synthetic RET
    cpu.mem_write(HEAP, b"\x5a" * 4096)
    cpu.mem_write(STACK + 0x808, b"\x3c")
    rr = [getattr(arm, "UC_ARM64_REG_X" + str(i)) for i in range(31)]
    before = initial(gate, event)
    edits, after, flags, mem = expected(gate, event, alternate)
    for r, v in zip(rr, before, strict=True):
        cpu.reg_write(r, v)
    cpu.reg_write(arm.UC_ARM64_REG_SP, STACK + 0x800)
    cpu.reg_write(arm.UC_ARM64_REG_TPIDRRO_EL0, TLS)
    cpu.reg_write(arm.UC_ARM64_REG_NZCV, FLAGS)
    # Stop immediately after the initial B and the eight instruction prologue.
    cpu.emu_start(BASE + site, BASE + site + 4, count=9)
    require(
        cpu.reg_read(arm.UC_ARM64_REG_PC) == HOST and cpu.reg_read(rr[30]) == BASE + ret,
        "gate target or dispatch key differs",
    )
    require(
        cpu.reg_read(arm.UC_ARM64_REG_SP) == STACK + 0x7F0
        and [cpu.reg_read(r) for r in rr[:-1]] == before[:-1]
        and cpu.reg_read(arm.UC_ARM64_REG_NZCV) == FLAGS,
        "register state changed before observer",
    )
    for index, v in edits.items():
        cpu.reg_write(rr[index], v)
    cpu.emu_start(HOST, BASE + site + 4, count=6)
    require(
        cpu.reg_read(arm.UC_ARM64_REG_PC) == BASE + site + 4
        and cpu.reg_read(arm.UC_ARM64_REG_SP) == STACK + 0x800,
        "incorrect return",
    )
    require(
        cpu.mem_read(HEAP, 4096) == mem
        and [cpu.reg_read(r) for r in rr] == after
        and cpu.reg_read(arm.UC_ARM64_REG_NZCV) == flags,
        f"unexpected effect for {gate}/{event}",
    )
    return len(edits)


def main():
    lib = OUT / "lib"
    require(digest(lib / "unicorn/lib/unicorn.dll") == DLL, "install the pinned local Windows wheel")
    sys.path.insert(0, str(lib))
    import unicorn as uc
    from unicorn import arm64_const as arm

    folder = lyric_hooks.OUT / "combined"
    trial = read(folder / "report.json")
    source = folder / "rewrite"
    image = source / "main.patched.bin"
    require(
        uc.__version__ == "2.1.4" and trial["rewrite"]["main_sha256"] == digest(image),
        "engine version or combined observer mismatch",
    )
    layout = dict(
        line[2:].split(maxsplit=1)
        for line in (source / "main.fixups.tsv").read_text().splitlines()
        if line.startswith("# ")
    )
    blob = image.read_bytes()
    rows = [line.split("\t") for line in (source / "main.gates.tsv").read_text().splitlines()]
    proof = lyric_hooks.check_replay(blob, layout, rows, score_hooks.sites() + lyric_hooks.sites())
    results = []
    for row in proof:
        execute(uc, arm, layout, blob, row, False)
        writes = execute(uc, arm, layout, blob, row, True)
        results.append({"site": row["site"], "event": row["event"], "mockWrites": writes})
    save(
        OUT / "replay.json",
        dict(
            engine=uc.__version__,
            source=digest(image),
            observations=results,
            passes=2 * len(results),
            scope="generated stubs only, mock host",
        ),
    )
    print(
        f"ARM64 isolated observation replay OK: {len(results)} stubs x 2 passes, "
        f"{sum(bool(r['mockWrites']) for r in results)} with register changes"
    )


if __name__ == "__main__":
    main()

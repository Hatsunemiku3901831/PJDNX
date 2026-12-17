"""Read-only JP 1.0.8 empty TIME review. No DSC writer and no runtime code."""

import struct
from collections import Counter
from hashlib import sha256

from pjdios.common import NS, PRIVATE, STEAM, read, require, save
from pjdios.control_probe import _decode
from pjdios.score_hooks import BUILD, MAIN_SHA

BASE = PRIVATE / "rewind-review"
PINS = {
    "pv_1219_hard": "929f7ef833ae2a1926bdedb85804efa2247e60807f26f1435bee987ed8220762",
    "pv_1219_normal": "644f4ff5891822cbab075d6064a89db0c4a8c4b40658f481ba78cc53866b32cb",
    "pv_1125_hard": "cc290117fa86a1e0f2613f03d1baa071c7abfd750d39e86deca81a12bdf090b9",
}
ORIGINAL = {
    0x1802E0: 0xB8296A68,
    0x1749E0: 0x94005844,
    0x174C80: 0x94002E24,
    0x180510: 0x5298A408,
    0x182830: 0xB8296A68,
    0x1848A4: 0xB9800D08,
    0x1848CC: 0x54014FAD,
    0x1872C0: 0x34007C8A,
    0x188250: 0xCB0802A8,
    0x18917C: 0x540008AA,
    0x18AC4C: 0x5400808C,
    0x18AC64: 0xF9000128,
    0x18918C: 0xB90002E8,
    0x1834EC: 0x3707D0FB,
    0x182EF8: 0x38286A7F,
    0x185024: 0xB90001E8,
    0x1833BC: 0x94000251,
    0x1891B4: 0x97FFEAD3,
    0x16EE3C: 0x9400686D,
    0x16EE54: 0x94004EEB,
    0x17D89C: 0x540000E1,
    0x18A8A0: 0x9B0A7D34,
    0x18AF10: 0xB9000268,
    0x170EE8: 0x940045E6,
    0x19A20C: 0x97FFA11D,
}


def evidence():
    data = (NS / "code/updated/exefs/main").read_bytes()
    require(
        sha256(data).hexdigest() == MAIN_SHA
        and data[64:96].hex() == BUILD
        and data[:4] == b"NSO0"
        and not (data[12] & 3),
        "JP main mismatch",
    )
    t, rva = struct.unpack_from("<II", data, 16)
    r, ro = struct.unpack_from("<II", data, 32)
    for k, w in ORIGINAL.items():
        require(struct.unpack_from("<I", data, t + k - rva)[0] == w, hex(k))
    tables = {}
    for base, count in ((0xB027E0, 107), (0xB0299C, 83), (0xB02AE8, 33), (0xB02B6C, 59)):
        dest = {
            str(i): hex(base + x)
            for i, x in enumerate(struct.unpack_from(f"<{count}i", data, r + base - ro))
            if i in (0, 1, 4, 6, 14, 24, 25, 26, 28, 32, 58, 67, 68, 98)
        }
        tables[hex(base)] = dest
    require(
        [m["1"] for m in tables.values()] == ["0x18489c", "0x189160", "0x18a894", "0x18ac48"],
        "TIME dispatch mismatch",
    )
    return dict(
        main_sha256=MAIN_SHA,
        build=BUILD,
        tables=tables,
        original={hex(k): f"{v:08x}" for k, v in ORIGINAL.items()},
    )


def observe(commands, index, a, clock, seek, alternative, start=0):
    """Only the TIME/cursor projection. Preserve all commands and original indices.

    'alternative' substitutes a single model scalar A for B; never constructs a DSC.
    Seek stops at equality, ordinary playback on a strictly future TIME.
    """
    trace = []
    tick = None
    for i in range(start, len(commands)):
        off, op, args = commands[i]
        if op == 1:
            tick = a if alternative and i == index else args[0]
            if clock is not None and (tick > clock or (seek and tick == clock)):
                return off, tick, trace
        else:
            trace.append((off, op, args, tick))
            if op in (0, 32):
                return off, tick, trace
    return -1, tick, trace


def compare(cmds, i):
    high, low, high2 = cmds[i - 3][2][0], cmds[i][2][0], cmds[i + 1][2][0]
    require(
        [x[1] for x in cmds[i - 3 : i + 4]] == [1, 67, 68, 1, 1, 58, 6]
        and 0 <= low < high < high2
        and not any(op in (6, 24, 58, 98) for _, op, _ in cmds[:i]),
        "not the reviewed empty pre-target structure",
    )
    projections = [observe(cmds, i, high, None, False, m) for m in (False, True)]
    require(projections[0] == projections[1], "precompute event projection mismatch")
    clocks = {0}
    for _, op, args in cmds[: i + 2]:
        if op == 1:
            clocks.update([args[0] - 1, args[0], args[0] + 1])
    cases = continuations = 0
    by_offset = {off: n for n, (off, op, args) in enumerate(cmds)}
    for seek in (False, True):
        for clock in clocks:
            x, y = [observe(cmds, i, high, clock, seek, m) for m in (False, True)]
            require(x == y, "reachable prefix mismatch")
            require(x[0] != cmds[i][0], "parked on empty TIME")
            cases += 1
            # Resume a parked TIME at an equal/later clock; not an audio/host state model.
            for later in {clock, clock + 1, high, high + 1, high2, high2 + 1}:
                if later >= clock:
                    u, v = [
                        observe(cmds, i, high, later, False, m, by_offset[x[0]]) for m in (False, True)
                    ]
                    require(u == v and u[0] != cmds[i][0], "parked cursor mismatch")
                    continuations += 1
    # A hypothetical independently restored cursor at B can tell the two apart.
    x, y = [observe(cmds, i, high, low, False, m, i) for m in (False, True)]
    require(x != y, "negative control unexpectedly equal")
    return dict(
        time_abc=[high, low, high2],
        byte_offset=hex(cmds[i][0]),
        cases=cases,
        continuations=continuations,
        event_count=len(projections[0][2]),
        restart_assumption="fresh cursor at first command",
        direct_B_entry_at_clock_B=[hex(x[0]), hex(y[0])],
    )


def scan(s):
    pack, pv = STEAM / s["pack"], s["pv"]
    db = (pack / "rom/mod_pv_db.txt").read_bytes()
    require(sha256(db).hexdigest() == s["db_sha256"], "database changed")
    fields = dict(
        x.split("=", 1) for x in db.decode("utf8").splitlines() if x.startswith(f"pv_{pv}.") and "=" in x
    )
    results = {}
    for ch in s["charts"]:
        path = pack / ch["path"]
        raw = path.read_bytes()
        digest = sha256(raw).hexdigest()
        require(digest == ch["sha256"] == PINS.get(path.stem, digest), str(path))
        cmds = list(_decode(raw))
        require(
            set(o for _, o, _ in cmds) <= {0, 1, 4, 6, 14, 24, 25, 32, 58, 67, 68}, "unexpected opcode"
        )
        rewinds, geometry, long_lines, groups = [], [], [], []
        tick, pending, ended, flight, latest = 0, 0, False, 0, 0
        for i, (off, op, args) in enumerate(cmds):
            if op == 1:
                if pending:
                    groups.append(pending)
                    pending = 0
                if args[0] < tick:
                    rewinds.append(compare(cmds, i))
                tick = args[0]
            elif op == 6:
                require(not ended and flight > 0, "target without active window")
                latest = max(latest, tick + flight * 100)
                pending += 1
                if not (24000 <= args[1] <= 456000 and 36000 <= args[2] <= 224000):
                    geometry.append([hex(off), tick, *args])
            elif op == 24 and args[0] > 0:
                key = f"pv_{pv}.lyric.{args[0]:03}"
                line = fields[key].encode()
                if len(line) > 75:
                    long_lines.append([hex(off), tick, key, len(line), sha256(line).hexdigest()])
            elif op == 32:
                ended = True
                end_tick = tick
            elif op == 58:
                flight = args[0]
        require(ended and max(groups + [pending]) <= 4, "PV_END or group count")
        require(len(rewinds) == int(path.stem in PINS), "unexpected anomaly")
        results[path.stem] = dict(
            sha256=digest,
            rewind=rewinds,
            geometry=geometry,
            jp_long=long_lines,
            max_targets_before_next_TIME=max(groups + [pending]),
            nominal_last_hit=latest,
            pv_end=end_tick,
            counts={str(k): v for k, v in Counter(c[1] for c in cmds).items()},
        )
    return results


if __name__ == "__main__":
    data = evidence()
    sample = [
        (4, 1, (0,)),
        (12, 25, ()),
        (16, 1, (15,)),
        (24, 67, (1,)),
        (32, 68, (1,)),
        (40, 1, (3,)),
        (48, 1, (30,)),
        (56, 58, (1200,)),
        (64, 6, (1, 100, 100, 0, 0, 0, 0)),
        (96, 32, ()),
    ]
    data["synthetic"] = compare(sample, 5)
    # An event inside the alleged gap must be observable at a different authored time.
    nonempty = sample[:6] + [(48, 24, (2, -1))] + [(off + 12, op, args) for off, op, args in sample[6:]]
    require(
        observe(nonempty, 5, 15, 15, False, False) != observe(nonempty, 5, 15, 15, False, True),
        "nonempty negative control",
    )
    data["charts"] = {}
    for s in read(PRIVATE / "controls/report.json")["samples"]:
        if s["pv"] in (1125, 1219):
            data["charts"].update(scan(s))
    require(len(data["charts"]) == 6 and PINS.keys() <= data["charts"].keys(), "missing source")
    save(BASE / "evidence.json", data)
    for name, chart in data["charts"].items():
        print(
            name,
            chart["rewind"],
            chart["max_targets_before_next_TIME"],
            len(chart["geometry"]),
            len(chart["jp_long"]),
        )

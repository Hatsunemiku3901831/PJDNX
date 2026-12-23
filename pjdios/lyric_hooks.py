"""Offline JP long-lyric gate experiment. Never publishes into a game build."""

import argparse
import os
import struct
import subprocess
import sys
from collections import Counter
from hashlib import sha256

from . import score_hooks
from .common import (
    EXEFS,
    NX,
    MAC_PIN,
    PRIVATE,
    STEAM,
    TITLE,
    VERSION,
    check_plain,
    digest,
    hook_rows,
    read,
    require,
    save,
    stage,
    tool_env,
    validate_nx,
)
from .lyrics import simulate_lyrics
from .songs import extract_song, inspect_dsc

OUT = PRIVATE / "lyric-hooks"


# Event numbering is shared with the isolated native fixtures. A gate executes
# BEFORE the stored word. Only events 2 and 3 request register changes.
def sites():
    return hook_rows("observe", "long-lyrics")


def verified_sites(text):
    score_hooks.verify_words(text)
    merged = score_hooks.sites() + sites()
    require(len({row[0] for row in merged}) == 22, "unexpected or overlapping observation sites")
    require(len({row[1] for row in merged}) == 22, "duplicate observation parameters")
    return merged


def references(text):
    """Census of direct calls and the compiler's MOVZ Wn,#0xcef0 form."""
    calls = {0x172FA0: [], 0x174650: [], 0x1BDD50: [], 0x4B7140: []}
    constants = []
    for i, (word,) in enumerate(struct.iter_unpack("<I", text)):
        if word >> 26 in (0b100101, 0b000101):
            dest = (i + (word & 0x1FFFFFF) - (word & 0x2000000)) * 4
            if dest in calls:
                calls[dest].append(hex(i * 4))
        elif word & 0xFFFFFFE0 == 0x52800000 | (0xCEF0 << 5):
            constants.append(hex(i * 4))
    return {"direct": {hex(k): v for k, v in calls.items()}, "movz_cef0": constants}


def _branch(address, word):
    require(word >> 26 == 0b000101, f"expected B at {address:#x}")
    return address + 4 * ((word & 0x1FFFFFF) - (word & 0x2000000))


def check_replay(image, layout, rows, plan):
    """Cross-check both branches and original word in every NXNative OBS block."""
    front = int(layout["PATCH_OFF"], 0)
    file_end = int(layout["FILE_IMAGE_LEN"], 0)
    require(front < 0 and file_end <= len(image), "unexpected JP front-patch layout")
    gates = {(int(site, 0), int(event)): int(ret, 0) for ret, kind, event, site in rows if kind == "obs"}
    require(len(gates) == len(plan) == sum(row[1] == "obs" for row in rows), "wrong observer count")
    proof = []
    for off, event, original, _ in plan:
        ret = gates.get((off, event))
        require(ret is not None, f"gate missing at +{off:#x}")
        start = _branch(off, struct.unpack_from("<I", image, off)[0])
        pos = file_end + ret - front
        require(front <= start < ret < 0 and pos + 12 <= len(image), f"invalid gate at +{off:#x}")
        first = struct.unpack_from("<I", image, file_end + start - front)[0]
        call, restore, replay, back = struct.unpack_from("<4I", image, pos - 4)
        require(
            (first, call, restore) == (0xA9BF7BFD, 0xD63F03C0, 0xA8C17BFD),
            f"unexpected observation prologue or return at +{off:#x}",
        )
        require(
            replay == int(original, 16) and _branch(ret + 8, back) == off + 4,
            f"bad instruction replay at +{off:#x}",
        )
        proof.append(
            {
                "site": hex(off),
                "event": event,
                "entry": hex(start),
                "ret": hex(ret),
                "replayed": original,
                "resume": hex(off + 4),
            }
        )
    return proof


def rewrite(work, plan):
    env = tool_env()
    env["DM_GAMES_DIR"] += os.pathsep + str(work / "profile")
    output = work / "rewrite"
    output.mkdir()
    proc = subprocess.run(
        [
            sys.executable,
            "-B",
            "-X",
            "utf8",
            NX / "dm/tools/patch_nso.py",
            EXEFS / "main",
            output,
            "main",
        ],
        cwd=work,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    require(proc.returncode == 0, proc.stdout.decode("utf-8", "replace")[-2000:])
    (output / "log.txt").write_bytes(proc.stdout)
    layout = dict(
        line[2:].split(maxsplit=1)
        for line in (output / "main.fixups.tsv").read_text().splitlines()
        if line.startswith("# ")
    )
    require(layout["BUILD_ID"] == score_hooks.BUILD[:32], "wrong rewritten main")
    obs = [
        line.split("\t")
        for line in (output / "main.obs.tsv").read_text("utf-8").splitlines()
        if not line.startswith("#")
    ]
    require(obs == [[hex(a), str(b), c, d] for a, b, c, d in plan], "observer table differs")
    rows = [line.split("\t") for line in (output / "main.gates.tsv").read_text("utf-8").splitlines()]
    image = (output / "main.patched.bin").read_bytes()
    return {
        "main_sha256": sha256(image).hexdigest(),
        "gate_types": Counter(r[1] for r in rows),
        "replay": check_replay(image, layout, rows, plan),
    }


def long_events(chart_events, long_ids):
    """Keep duplicate and same-tick events. A zero is not implicitly dropped."""
    result = []
    for i, (off, tick, index, color) in enumerate(chart_events):
        if index not in long_ids:
            continue
        following = chart_events[i + 1] if i + 1 < len(chart_events) else None
        result.append(
            {
                "operand": off,
                "ticks": tick,
                "index": index,
                "color": color,
                "next_ticks": following[1] if following else None,
                "next_index": following[2] if following else None,
            }
        )
    return result


def candidates():
    """Only check Japanese lines in this experiment. The source scan is a prerequisite."""
    source = PRIVATE / "lyrics/probe.json"
    report = read(source)
    require(report["main"]["sha256"] == score_hooks.MAIN_SHA, "rerun pjdios.lyrics for JP main")
    result, excluded = [], []
    for song in report["catalogs"]:
        if not song["pack"].endswith("Pack") or song["status"] != "long-buffer-required":
            continue
        if song["out_of_range"] or not any(v["language"] == "lyric" for v in song["used_overlong"]):
            continue
        pv, pack = song["pv"], song["pack"]
        require(pack.isascii() and pack.isalnum() and pack.startswith("Eden"), "unknown Eden package")
        root = STEAM / pack
        db = root / "rom/mod_pv_db.txt"
        for node in (root, db.parent, db, root / "rom/script"):
            check_plain(node)
        data = db.read_bytes()
        require(sha256(data).hexdigest() == song["source_sha256"], f"{pack}: stale catalog")
        try:
            # Dry-run the single-song extractor. No runtime ID is allocated here.
            _, refs = extract_song(data, pv, pv, source=pack)
        except ValueError as exc:
            excluded.append({"pack": pack, "pv": pv, "reason": str(exc)})
            continue
        charts = {}
        for path in song["active"]:
            require(path in refs and path.endswith(".dsc"), f"{pack} / {pv}: unexpected chart")
            check_plain(root / path)
            raw = (root / path).read_bytes()
            require(sha256(raw).hexdigest() == song["charts"][path]["sha256"], f"{path}: stale chart")
            charts[path] = raw
        verified = simulate_lyrics(data, pv, charts)
        jp = [v for v in verified["used_overlong"] if v["language"] == "lyric"]
        long_ids = {v["index"] for v in jp}
        checks = {}
        for path, raw in charts.items():
            proof = verified["charts"][path]
            checks[path] = {
                "sha256": proof["sha256"],
                "event_digest": proof["trace_sha256"],
                "movie_review": inspect_dsc(raw, source=path, movie_only=True)["review"],
                "events": long_events(proof["events"], long_ids),
            }
        result.append(
            {
                "pack": pack,
                "pv": pv,
                "jp_lines": jp,
                "max_bytes": max(v["bytes"] for v in jp),
                "events": sum(len(c["events"]) for c in checks.values()),
                "charts": checks,
                "db_sha256": verified["source_sha256"],
            }
        )
    return {"source_sha256": digest(source), "jp_candidates": result, "excluded": excluded}


def run(trial=False):
    validate_nx()
    text = score_hooks.load_main()
    plan = verified_sites(text)
    summary = {
        "status": "offline-only",
        "title": TITLE,
        "version": VERSION,
        "nxnative": MAC_PIN,
        "main_sha256": score_hooks.MAIN_SHA,
        "build": score_hooks.BUILD,
        "sites": plan,
        "references": references(text),
        "samples": candidates(),
    }
    with stage(OUT / ("combined" if trial else "evidence")) as work:
        folder = work / "profile" / TITLE
        folder.mkdir(parents=True)
        (folder / "patches.py").write_text(
            "# Offline experiment only. Requires matching lyric and score observers.\n"
            f"OBS = {{{score_hooks.BUILD[:32]!r}: {plan!r}}}\n",
            encoding="utf-8",
            newline="\n",
        )
        if trial:
            summary["rewrite"] = rewrite(work, plan)
            original = PRIVATE / "nx/patched"
            inventory = read(original / "pjd-output.json")
            require(
                all(digest(original / name) == sha for name, sha in inventory.items()),
                "baseline modules changed",
            )
            score_hooks.embed_trial(work / "rewrite", original, inventory, tool_env())
        save(work / "report.json", summary)
    print(
        f"{len(sites())} lyric and {len(score_hooks.sites())} score gates,"
        f" {len(summary['samples']['jp_candidates'])} JP lyric candidates"
    )
    if trial:
        print("Verified main:", summary["rewrite"]["main_sha256"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trial-rewrite", action="store_true")
    run(parser.parse_args().trial_rewrite)

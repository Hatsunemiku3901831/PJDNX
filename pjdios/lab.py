"""Separate Windows trial requiring verified JP long-line observation support."""

import argparse
from concurrent.futures import ThreadPoolExecutor

from . import batch
from .adaptations import OUT as ADAPTED
from .adaptations import REINDEX, VARIANTS
from .backdrop import WIDE_TARGETS
from .check_catalog import analyze
from .common import PRIVATE, digest, read, require, save
from .fixed import BUILD, LAB, LONG_LYRIC, MOD, TARGET, build, validate_output
from .geometry import CHARTS, GEOMETRY
from .lyric_hooks import OUT, sites
from .reviewed import PASSTHROUGH, STRETCH, TAGS, WIDER
from .score_hooks import MAIN_SHA
from .score_hooks import sites as score_sites

# These IDs are above the last JP base row and leave the 900..982 control unchanged.
WIDE = (
    ("EdenCatchyPopPack", 1028, 850),
    ("EdenCatchyPopPack", 1317, 851),
    ("EdenCatchyPopPack", 1508, 852),
    ("EdenCutePack", 1000, 853),
    ("EdenCutePack", 1014, 854),
    ("EdenDarkPack", 1313, 855),
    ("EdenHeavyMetalPack", 1314, 856),
    ("EdenHighOctanePack", 1292, 857),
    ("EdenHighOctanePack", 1304, 858),
    ("EdenMasochistPack", 1261, 859),
    ("EdenMasochistPack", 1296, 860),
    # 861 reserved for PV1299. Its declared pv_1299_sekai.ogg is absent.
    ("EdenRockPack", 1244, 862),
    ("EdenVibesPack", 1209, 863),
)
EXTRA = tuple(sorted((*WIDE, *CHARTS, *VARIANTS, *PASSTHROUGH), key=lambda entry: entry[2]))
WIDE_ENTRIES = set(WIDE) | WIDER | {e for e, policy in VARIANTS.items() if policy == REINDEX}
GEOMETRY_ENTRIES = set(CHARTS) | WIDE_TARGETS | STRETCH | {("EdenXPack", 818, 846)}
SELECT = MOD / "experiments/extended.json"
DEST = BUILD / "extended/MOD"


def evidence():
    proof = read(OUT / "combined/report.json")
    require(
        proof["main_sha256"] == MAIN_SHA
        and proof["sites"] == [list(s) for s in score_sites() + sites()]
        and len(proof["rewrite"]["replay"]) == 22
        and proof["rewrite"]["main_sha256"] == digest(OUT / "combined/rewrite/main.patched.bin"),
        "combined observer proof missing or inconsistent",
    )
    require(
        proof["samples"]["source_sha256"] == digest(PRIVATE / "lyrics/probe.json"), "stale lyric audit"
    )
    rows = {(s["pack"], s["pv"]): s for s in proof["samples"]["jp_candidates"]}
    for pack, pv, _ in WIDE:
        require((pack, pv) in rows, f"missing observer evidence {pv}")
    return rows


def prepare(workers):
    from .eden_sample import convert

    proof = evidence()

    def make(entry):
        name, pv, slot = entry
        choice = convert(
            name, pv, slot, long_lyrics=entry in WIDE_ENTRIES, geometry=entry in GEOMETRY_ENTRIES
        )
        check_one(choice, entry, proof)
        return choice

    with ThreadPoolExecutor(workers) as pool:
        extra = list(pool.map(make, EXTRA))
    base = read(batch.SELECT)
    save(SELECT, dict(format="a1-selection/1", purpose=LAB, target=TARGET, packs=extra + base["packs"]))


def check_one(choice, entry, proofs):
    folder = MOD / "ready/songs" / choice["id"]
    pack = read(folder / "pack.json")
    (item,) = read(folder / "songs.json")
    if entry in PASSTHROUGH:
        approved = PASSTHROUGH[entry]
        require(
            TAGS[approved["policy"]] in pack["requires"]
            and pack["sourceSha256"] == approved["db"]
            and {k: v["revision"] for k, v in item["charts"].items()} == approved["charts"],
            f"{choice['id']}: unreviewed source revision",
        )
        return
    if entry in VARIANTS:
        proof = read(ADAPTED / str(entry[1]) / "proof.json")
        require(
            proof["method"] == VARIANTS[entry]
            and proof["method"] in pack["requires"]
            and pack["adaptation"] == {k: v for k, v in proof.items() if k != "detail"},
            "incorrect adapted source",
        )
        return
    if entry in CHARTS:
        require(
            GEOMETRY in pack["requires"]
            and {k: v["revision"] for k, v in item["charts"].items()} == CHARTS[entry],
            f"{choice['id']}: chart geometry differs from reviewed revisions",
        )
        return
    proof = proofs[entry[:2]]
    require(
        LONG_LYRIC in pack["requires"]
        and pack["sourceSha256"] == proof["db_sha256"]
        and {k: v["revision"] for k, v in item["charts"].items()}
        == {k: v["sha256"] for k, v in proof["charts"].items()},
        f"{choice['id']}: mismatch with original long lyrics and chart evidence",
    )


def verify_selection():
    proof = evidence()
    selected = read(SELECT)
    base = read(batch.SELECT)
    require(
        selected["purpose"] == LAB and selected["packs"][len(EXTRA) :] == base["packs"],
        "unexpected change to the control roster",
    )
    for (pack, pv, slot), choice in zip(EXTRA, selected["packs"][: len(EXTRA)], strict=True):
        require(choice["id"] == f"{pack.lower()}-{pv}" and choice["slot"] == slot, "long lyric mapping")
        check_one(choice, (pack, pv, slot), proof)
    return selected


def verify_lab(folder, choices):
    doc = validate_output(folder)
    require(doc["purpose"] == LAB and doc["packs"] == choices["packs"], "lab selection differs")
    rules = read(folder / "rules/active.json")
    require(
        rules["requires"] == sorted({LONG_LYRIC, GEOMETRY, *VARIANTS.values(), *TAGS.values()})
        and rules["offlineTestOnly"] is True,
        "missing experimental observer constraint",
    )
    report = analyze("extended", staged=folder)
    covers = read(MOD / "reports/expanded-readback.json")
    original = {r["key"]: r for r in covers["entries"]}
    inherited = [r for r in report["entries"] if r["key"] in original]
    require(
        len(inherited) == len(original) and all(r == original[r["key"]] for r in inherited),
        "existing chart IDs or revisions changed",
    )
    require(
        report["stats"]["longLyricSongs"] == len(WIDE_ENTRIES)
        and report["stats"]["geometrySongs"] == len(GEOMETRY_ENTRIES),
        "missing extra songs",
    )
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["prepare", "build", "verify", "all"])
    parser.add_argument("--jobs", type=int, default=3, choices=range(1, 7))
    args = parser.parse_args()
    if args.action in ("prepare", "all"):
        prepare(args.jobs)
    choices = verify_selection()
    if args.action in ("build", "all"):
        build(choices, DEST, workers=args.jobs, before_publish=lambda root: verify_lab(root, choices))
    if args.action == "verify":
        verify_lab(DEST, choices)
    if args.action != "prepare":
        analyze("extended")


if __name__ == "__main__":
    main()

"""Explicit Windows-only multi-song cover experiment. Never activates a subset on error."""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed

from .common import read, require, save
from .fixed import BUILD, MOD, TARGET, build, fingerprint, validate_output

SAMPLES = (("EdenClubMixPack", 1369, 900), ("EdenDarkPack", 1272, 901))
# Recorded JP trial slots. Append new pairs instead of renumbering existing songs.
# PV numbers are the source package's identifiers, never used as runtime slots.
ADDITIONS = (
    ("EdenBeginnerPack", 902, (1205, 1207, 1230, 1252, 1281, 1287, 1303, 1316, 1364)),
    ("EdenCatchyPopPack", 911, (1300, 1360)),
    ("EdenClubMixPack", 913, (1233, 1240, 1284, 1288, 1311, 1327, 1363)),
    ("EdenDarkPack", 920, (1117, 1226, 1241, 1246, 1274, 1291, 1293, 1315, 1341, 1355)),
    ("EdenHeavyMetalPack", 930, (1343, 1367)),
    ("EdenHighOctanePack", 932, (1242, 1265, 1273, 1344)),
    ("EdenMasochistPack", 936, (1214, 1229, 1262, 1297)),
    ("EdenRockPack", 940, (1243, 1251, 1290, 1320, 1321, 1326, 1368, 1379)),
    ("EdenVibesPack", 948, (1203, 1225, 1271, 1275, 1276)),
    ("EdenBeginnerPack", 953, (1013, 1164, 1279, 1575)),
    ("EdenCatchyPopPack", 957, (1126, 1138, 1189)),
    ("EdenClubMixPack", 960, (1032, 1132, 1301)),
    ("EdenCutePack", 963, (1168, 1253, 1266, 1269, 1285, 1294, 1598)),
    ("EdenHeavyMetalPack", 970, (1211, 1238)),
    ("EdenHighOctanePack", 972, (1195, 1235, 1270)),
    ("EdenMasochistPack", 975, (1131, 1218)),
    ("EdenRockPack", 977, (1555,)),
    ("EdenVibesPack", 978, (1199,)),
    ("EdenCatchyPopPack", 979, (1590,)),
    ("EdenRockPack", 980, (1565,)),
    ("EdenHeavyMetalPack", 981, (1210,)),
    ("EdenMasochistPack", 982, (1282,)),
)
REPORT = MOD / "reports/expanded.json"
SELECT = MOD / "experiments/expanded.json"
OUTPUT = BUILD / "expanded/MOD"


def roster():
    entries = [*SAMPLES, *((p, i, start + n) for p, start, ids in ADDITIONS for n, i in enumerate(ids))]
    require(
        len(entries) == len({i for _, i, _ in entries}) == len({v for _, _, v in entries}),
        "ambiguous media ID or PV mapping",
    )
    return entries


def prepare(workers, after=0):
    from .eden_sample import convert

    entries = [r for r in roster() if r[2] > after]
    report = REPORT if not after else REPORT.with_name(f"expanded-after-{after}.json")
    done, failed = {}, {}
    with ThreadPoolExecutor(workers) as pool:
        jobs = {pool.submit(convert, *sample): sample for sample in entries}
        for job in as_completed(jobs):
            p, original, slot = jobs[job]
            try:
                done[slot] = job.result()
            except (OSError, ValueError, KeyError, TypeError) as error:
                failed[f"{p}/{original}"] = str(error)
            print(
                f"{len(done) + len(failed)}/{len(entries)} complete, {len(failed)} blocked", flush=True
            )
            save(report, {"done": done, "failed": failed, "total": len(entries)})
    require(not failed and len(done) == len(entries), f"blocked sample(s), see {report}")
    if after:
        return
    lock_reports([report])


def lock_reports(reports):
    """Join only completed, explicitly selected conversions. No scan of unlisted packs."""
    done = {}
    for report in reports:
        result = read(report)
        require(
            not result["failed"] and len(result["done"]) == result["total"],
            f"incomplete conversion report {report}",
        )
        for slot, entry in result["done"].items():
            require(int(slot) == entry["slot"] and int(slot) not in done, "duplicate mapping")
            done[int(slot)] = entry
    require(set(done) == {row[2] for row in roster()}, "incomplete roster")
    for pack, pv, slot in roster():
        pid = f"{pack.lower()}-{pv}"
        path = MOD / "ready/songs" / pid
        lock = fingerprint({n: read(path / n) for n in ("pack.json", "songs.json", "files.json")})
        require(done[slot] == dict(id=pid, slot=slot, lock=lock), f"stale {pid}")
    save(
        SELECT,
        dict(
            format="a1-selection/1",
            target=TARGET,
            purpose="static-cover-test",
            packs=[done[k] for k in sorted(done)],
        ),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "build", "verify", "all"))
    parser.add_argument("--jobs", type=int, default=3, choices=range(1, 7))
    args = parser.parse_args()
    if args.action in ("all", "prepare"):
        prepare(args.jobs)
    if args.action in ("all", "build"):
        selection = read(SELECT)
        require(
            [(p["id"], p["slot"]) for p in selection["packs"]]
            == [
                (f"{name.lower()}-{pv}", slot) for name, pv, slot in sorted(roster(), key=lambda e: e[2])
            ],
            "stale batch mapping, run prepare first",
        )
        from .check_catalog import analyze

        build(
            selection,
            OUTPUT,
            workers=args.jobs,
            before_publish=lambda folder: analyze("expanded", staged=folder),
        )
    if args.action != "prepare":
        manifest = validate_output(OUTPUT)
        catalog = read(OUTPUT / "catalog/songs.json")
        require(manifest["packs"] == read(SELECT)["packs"], "stale batch output")
        print(
            f"{len(catalog)} songs / {sum(len(x['charts']) for x in catalog)} DSC / "
            f"{sum(len(x.get('alternates', {})) for x in catalog)} alternate recordings"
        )


if __name__ == "__main__":
    main()

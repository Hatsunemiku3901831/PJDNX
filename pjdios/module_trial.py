"""Combine the selected costume-dependent songs with the verified extended cover trial."""

import argparse
from concurrent.futures import ThreadPoolExecutor

from . import lab
from .check_catalog import analyze
from .common import read, require, save
from .fixed import BUILD, LAB, MOD, build, validate_output
from .module_assets import prepare as prepare_assets
from .module_ids import MODULE, PILOT, PILOT_KEYS

CHOICE = MOD / "experiments/modules.json"
DEST = BUILD / "modules/MOD"


def prepare(jobs):
    from .eden_sample import convert

    extended = lab.verify_selection()
    asset_lock = prepare_assets()
    with ThreadPoolExecutor(jobs) as pool:
        new = list(pool.map(lambda e: convert(*e, long_lyrics=e[1] == 1027), PILOT))
    songs = sorted(extended["packs"] + new, key=lambda e: e["slot"])
    save(CHOICE, dict(extended, assets=asset_lock, packs=songs))


def selection():
    base = lab.verify_selection()
    current = read(CHOICE)
    by_id = {x["id"]: x for x in current["packs"]}
    for r in base["packs"]:
        require(by_id.pop(r["id"]) == r, "changed control package")
    require(
        {(f"{r['id']}/pv-{r['id'].split('-')[-1]}", r["slot"]) for r in by_id.values()} == PILOT_KEYS,
        "wrong costume song selection",
    )
    return current


def check(out, selected):
    manifest = validate_output(out)
    require(
        manifest["purpose"] == LAB
        and manifest["assets"] == selected["assets"]
        and manifest["packs"] == selected["packs"],
        "stale Module trial",
    )
    rules = read(out / "rules/active.json")
    require(rules["offlineTestOnly"] and MODULE in rules["requires"], "missing test-only constraints")
    actual = analyze("modules", staged=out)
    control = read(MOD / "reports/extended-readback.json")
    expected = {r["key"]: r for r in control["entries"]}
    for song in actual["entries"]:
        if (song["key"], song["slot"]) not in PILOT_KEYS:
            require(song == expected.pop(song["key"]), "preexisting song changed")
    require(
        not expected and actual["gmAfter"] == control["gmAfter"] + len(PILOT), "lost an existing song"
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["all", "prepare", "build", "verify"])
    parser.add_argument("--jobs", type=int, choices=range(1, 7), default=3)
    args = parser.parse_args()
    if args.action in ("all", "prepare"):
        prepare(args.jobs)
    selected = selection()
    if args.action in ("all", "build"):
        build(selected, DEST, workers=args.jobs, before_publish=lambda out: check(out, selected))
    elif args.action == "verify":
        check(DEST, selected)
    if args.action != "prepare":
        analyze("modules")


if __name__ == "__main__":
    main()

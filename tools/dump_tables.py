"""把转制常量导出为 Swift 原始字符串。"""

import argparse
import csv
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios import common, features, score_hooks
from pjdios.common import LOCK, PROFILE, ROOT, canonical, read

OUTPUT = ROOT / f"native/modkit/Sources/PJDModKit/Tables.{common.PACKAGE}.generated.swift"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    rules = read(PROFILE / "rules.json")
    tables = {"format": "pjdios-tables/1", "active": list(features.DEFAULT.active), "mods": sorted(features.MODS)}
    for part in (rules["common"], rules[common.PACKAGE], live()):
        for key, value in part.items():
            if isinstance(value, dict):
                tables.setdefault(key, {}).update(value)
            else:
                tables[key] = value
    source = f'let tables{common.PACKAGE[1:]} = ###"""\n'.encode() + canonical(tables) + b'\n"""###\n'
    if args.check:
        return int(OUTPUT.read_bytes() != source)
    OUTPUT.write_bytes(source)


def live():
    """随版本变化或由插件和配置表提供的内容。"""
    with (common.GAME / "images.tsv").open(encoding="utf-8", newline="") as source:
        images = list(csv.DictReader(source, delimiter="\t"))
    for image in images:
        image["version"] = int(image["version"])
        image["bytes"] = int(image["bytes"])
        image["songs"] = image["songs"].split("|") if image["songs"] else []
    with (PROFILE / "eden.tsv").open(encoding="utf-8", newline="") as source:
        eden = [[int(row["slot"]), row["id"], int(row["pv"]), row["notes"], row["revision"]]
                for row in csv.DictReader(source, delimiter="\t")]
    with (PROFILE / "core-voices.tsv").open(encoding="ascii", newline="") as source:
        voices = [(int(row["pv"]), row["file"], row["sha256"]) for row in csv.DictReader(source, delimiter="\t")]
    return {
        "images": images,
        "eden": eden,
        "base": {
            **{key: getattr(common, key) for key in ("TITLE", "VERSION", "DLC", "INDEX_HASH", "LANGUAGE")},
            "PROFILE": common.digest(common.GAME / "game.tsv"), "OVERLAY": LOCK["products"]["device"],
            "OCCUPIED": [n for span in LOCK["occupied"].split(",")
                         for n in range(int(span.split("-")[0]), int(span.split("-")[-1]) + 1)],
            "voices": [[track for track in voices if track[0] in (219, 268)], voices],
        },
        "adapters": {
            **{key: getattr(features, key) for key in ("MODS", "HOOKS", "CONFIG", "PLAY")},
            "MAIN_SHA": score_hooks.MAIN_SHA,
        },
        "cover": {"SPRITES": LOCK["sprites"]},
        "features": [
            dict(id=key, provides=doc["provides"], replaces=doc["replaces"], enabled=key in features.DEFAULT.active)
            for key, doc in features.AVAILABLE.items()
        ],
    }


if __name__ == "__main__":
    sys.exit(main())

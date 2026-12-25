"""把转制常量导出为 Swift 原始字符串。"""

import argparse
import csv
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios import (adaptations, cn_art, cn_font, common, core_audio, cover, eden_preset, features, fixed, geometry,
                    import_charts, import_fields, mac_product, module_ids, module_probe, reviewed, rewind_review, score_hooks, voice_selection, xpack)
from pjdios.common import ROOT, canonical
from pjdios.songs import dsc
from pjdios.module_ids import MAPPING
from pjdios.songs.catalog import DATABASE, FIELD, LIST

OUTPUT = ROOT / f"native/modkit/Sources/PJDModKit/Tables.{common.PACKAGE}.generated.swift"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    with (common.GAME / "images.tsv").open(encoding="utf-8", newline="") as source:
        images = list(csv.DictReader(source, delimiter="\t"))
    for image in images:
        image["version"] = int(image["version"])
        image["bytes"] = int(image["bytes"])
        image["songs"] = image["songs"].split("|") if image["songs"] else []
    with (common.PROFILE / "eden.tsv").open(encoding="utf-8", newline="") as source:
        eden = [[int(row["slot"]), row["id"], int(row["pv"]), row["notes"], row["revision"]]
                for row in csv.DictReader(source, delimiter="\t")]
    tables = {
        "format": "pjdios-tables/1",
        "images": images,
        "eden": eden,
        "DATABASE": DATABASE, "FIELD": FIELD, "LIST": LIST,
        "MAPPING": MAPPING,
        "modules": {
            **{key: getattr(module_ids, key) for key in (
                "MODULE", "TRIO_LOCK", "MOVIE_COSTUME", "MOVIE_ACTORS", "HAIR", "SW", "SPR", "STRINGS", "PREVIEWS",
            )},
            "PILOT": [[*key, *value] for key, value in sorted(module_ids.PILOT.items())],
            **{key: sorted(getattr(module_ids, key)) for key in (
                "PILOT_KEYS", "NEW_FILES", "OBJECT_PATHS", "TABLE_PATHS", "PHYSICS_PATHS",
            )},
            "CHARACTERS": module_probe.CHARACTERS, "ITEMS": {"LUK": 4, "NER": 5, "MIK": 3},
        },
        "base": {
            **{key: getattr(common, key) for key in ("TITLE", "VERSION", "DLC", "INDEX_HASH", "LANGUAGE")},
            "MOTION": "ae7aa7bef0d544334d5b0fc8b6f6afda8c302db7018253d9331997f55cd39c06",
            "PROFILE": common.digest(common.GAME / "game.tsv"), "OVERLAY": common.LOCK["products"]["device"],
            "OCCUPIED": [n for span in common.LOCK["occupied"].split(",")
                         for n in range(int(span.split("-")[0]), int(span.split("-")[-1]) + 1)],
            "ARCHIVE_SHA": cn_art.ARCHIVE_SHA, "FONT_SHA": cn_font.FONT_SHA, "EXTRA": "\u200b↗█啰嚕嫲樑阇",
            "EDEN": eden_preset.packs(), "MANIFEST": eden_preset.MANIFEST,
            "voices": [[(pv, file, sha) for pv, tracks in groups.items() for file, sha in tracks]
                       for groups in (voice_selection.STRICT, voice_selection.ALL)],
        },
        "preset": {
            **{key: getattr(eden_preset, key) for key in ("MODULES", "VOICES")},
            "SOURCE": core_audio.SOURCE, "PURPOSE": core_audio.PURPOSE,
            "PRODUCTS": mac_product.PRODUCTS, "MAC_PIN": common.MAC_PIN,
            "allowed": ["name", "name_en", "name_ro", "name_en2", "vocal_chara_num",
                        "vocal_disp_name", "vocal_disp_name_en"],
            "english": [265, "Hibikase", "Resonate"],
        },
        "adapters": {
            **{key: getattr(features, key) for key in ("MODS", "HOOKS", "CONFIG", "PLAY")},
            "MAIN_SHA": score_hooks.MAIN_SHA,
        },
        "thumbnail_group": 3915, "eden_entries": 32812,
        "moviePurpose": "static cover test; original video not converted",
        "duration_policy": "ceil(max(chart ticks/100000, OGG duration)*30)/30; extends by less than one frame",
        "cover": {key: getattr(cover, key) for key in (
            "DB_SHA", "TMB_SHA", "SPRITES", "SET_CAPACITY", "WIDE_CAPACITY", "TEXTURE", "TILES_PER_PAGE",
            "JP_ATLAS", "EDAN_ATLAS", "JP_SETS", "EDAN_SETS",
        )},
        "features": [
            dict(id=key, provides=doc["provides"], replaces=doc["replaces"], enabled=key in features.DEFAULT.active)
            for key, doc in features.AVAILABLE.items()
        ],
        "active": list(features.DEFAULT.active), "mods": sorted(features.MODS),
        "fixed": {key: getattr(fixed, key) for key in (
            "ALLOWED", "CAPABILITIES", "LONG_LYRIC", "TARGET", "PACK_TARGET", "MISMATCH", "RULES", "LAB",
        )},
        "review": {
            "BY_PACK": adaptations.BY_PACK, "X_COVER": xpack.X_COVER,
            "X_REVISIONS": sorted(xpack.REVISIONS), "X_REVIEW": sorted(xpack.REVIEW),
            "POLICY": reviewed.POLICY, "CONTROLS": reviewed.CONTROLS, "REWIND": reviewed.REWIND,
            "HEADER": reviewed.HEADER, "MODE": reviewed.MODE, "GEOMETRY": geometry.GEOMETRY,
            "REVISIONS": sorted(geometry.REVISIONS), "MODULE": module_ids.MODULE,
        },
        "import": {
            "DINGZHEN": import_fields.DINGZHEN, "DOATZ": import_fields.DOATZ, "SHIKIURA": import_fields.SHIKIURA,
            "BLANKS": [[sha, pv, rows] for (sha, pv), rows in sorted(import_fields.BLANKS.items())],
            "CHARTS": [[sha, pv, chart] for (sha, pv), chart in sorted(import_fields.CHARTS.items())],
            "LOGO": "ab017bf0c41e5a27327821486159528e59a452db86c9050fa2c323bc9a4f3397",
        },
        "dsc": {
            "_ARGC": dsc._ARGC, "_HEADERS": sorted(dsc._HEADERS),
            "_BUTTONS": sorted(dsc._BUTTONS), "_MOVIE_COMMANDS": sorted(dsc._MOVIE_COMMANDS),
            "PINS": rewind_review.PINS, "NOTICE": geometry.NOTICE,
            "_URABOSS": import_charts._URABOSS, "_REVISED": import_charts._REVISED,
            "_GEOMETRY": sorted(import_charts._GEOMETRY), "_FLIGHT": sorted(import_charts._FLIGHT),
            "_DOUBLE_END": sorted(import_charts._DOUBLE_END),
        },
    }
    source = f'let tables{common.PACKAGE[1:]} = ###"""\n'.encode() + canonical(tables) + b'\n"""###\n'
    if args.check:
        return int(OUTPUT.read_bytes() != source)
    OUTPUT.write_bytes(source)


if __name__ == "__main__":
    sys.exit(main())

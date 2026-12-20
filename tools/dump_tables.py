"""把转制常量导出为 Swift 原始字符串。"""

import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios import cover, geometry, import_charts, rewind_review
from pjdios.common import ROOT, canonical
from pjdios.songs import dsc
from pjdios.module_ids import MAPPING
from pjdios.songs.catalog import DATABASE, FIELD, LIST

OUTPUT = ROOT / "native/modkit/Sources/PJDModKit/Tables.generated.swift"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    tables = {
        "format": "pjdios-tables/1",
        "DATABASE": DATABASE, "FIELD": FIELD, "LIST": LIST,
        "MAPPING": MAPPING,
        "thumbnail_group": 3915, "eden_entries": 32812,
        "duration_policy": "ceil(max(chart ticks/100000, OGG duration)*30)/30; extends by less than one frame",
        "cover": {key: getattr(cover, key) for key in (
            "DB_SHA", "TMB_SHA", "SET_CAPACITY", "WIDE_CAPACITY", "TEXTURE", "TILES_PER_PAGE",
            "JP_ATLAS", "EDAN_ATLAS", "JP_SETS", "EDAN_SETS",
        )},
        "dsc": {
            "_ARGC": dsc._ARGC, "_HEADERS": sorted(dsc._HEADERS),
            "_BUTTONS": sorted(dsc._BUTTONS), "_MOVIE_COMMANDS": sorted(dsc._MOVIE_COMMANDS),
            "PINS": rewind_review.PINS, "NOTICE": geometry.NOTICE,
            "_URABOSS": import_charts._URABOSS, "_REVISED": import_charts._REVISED,
            "_GEOMETRY": sorted(import_charts._GEOMETRY), "_FLIGHT": sorted(import_charts._FLIGHT),
            "_DOUBLE_END": sorted(import_charts._DOUBLE_END),
        },
    }
    source = b'let tablesJSON = ###"""\n' + canonical(tables) + b'\n"""###\n'
    if args.check:
        return int(OUTPUT.read_bytes() != source)
    OUTPUT.write_bytes(source)


if __name__ == "__main__":
    sys.exit(main())

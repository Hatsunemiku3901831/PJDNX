"""把转制常量导出为 Swift 原始字符串。"""

import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios.common import ROOT, canonical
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
    }
    source = b'let tablesJSON = ###"""\n' + canonical(tables) + b'\n"""###\n'
    if args.check:
        return int(OUTPUT.read_bytes() != source)
    OUTPUT.write_bytes(source)


if __name__ == "__main__":
    sys.exit(main())

import json
import struct
import sys
from pathlib import Path

folder = Path("private/vfs")
(folder / "bad-magic.img").write_bytes(b"NO_ROMFS" + struct.pack("<QQQ", 32, 24, 1) + bytes(24))
(folder / "truncated.img").write_bytes(b"DMROMFS1" + struct.pack("<QQQ", 32, 24, 1))

for variant in sys.argv[1:]:
    source = Path("private/products") / variant / "MOD/manifest.json"
    files = json.loads(source.read_bytes())["files"]
    entries = sorted((p[5:], v["bytes"]) for p, v in files.items() if p.startswith("romfs/"))
    with (folder / f"{variant}.tsv").open("w", encoding="ascii", newline="\n") as handle:
        for name, size in entries:
            handle.write(f"{size}\t{name}\n")

"""Verify each JP and AOC payload via NXNative img_find and romfs_image_read on WSL."""

import subprocess
from collections import defaultdict

from pjdios.common import (
    DLC,
    INDEX,
    INDEX_HASH,
    PRIVATE,
    TITLE,
    digest,
    read,
    require,
    save,
)

folder = PRIVATE / "vfs/full"
folder.mkdir(parents=True, exist_ok=True)
require(digest(INDEX) == INDEX_HASH, "unexpected input index")
base = PRIVATE / "nx/images"
ids = {f"dlc/{name}/romfs/": f"aoc/{int(name, 16) - int(TITLE, 16) - 4096}.img" for name in DLC}
ids["game/romfs/"] = "extract/v524288/RomFS.img"
inputs = defaultdict(list)
for item in read(INDEX)["files"]:
    for prefix, image in ids.items():
        if item["path"].startswith(prefix):
            name = "/" + item["path"][len(prefix) :]
            require(not any(ch in name for ch in "\t\r\n"), "unrepresentable path")
            inputs[image].append((name, item["bytes"], item["sha256"]))
            break
    else:
        require(item["path"].startswith("code/updated/exefs/"), "unbound input")
require(set(inputs) == set(ids.values()), "incomplete DLC image set")
report = {}
for img, files in sorted(inputs.items()):
    inventory = folder / (img.split("/")[-1] + ".tsv")
    inventory.write_text(
        "".join(f"{s}\t{size}\t{path}\n" for path, size, s in sorted(files)), encoding="utf8"
    )
    proc = subprocess.run(
        [folder / "full_test", base / img, inventory], capture_output=True, text=True, check=False
    )
    require(proc.returncode == 0, f"{img} failed {proc.stderr[-450:]}")
    count, size = map(int, proc.stdout.split())
    require(len(files) == count and sum(f[1] for f in files) == size, "native accounting mismatch")
    report[img] = dict(files=count, bytes=size, index=digest(inventory))
    print(f"{img}: {count} lookups and {size} bytes verified", flush=True)
files = sum(r["files"] for r in report.values())
size = sum(r["bytes"] for r in report.values())
require(files == 13081 and len(report) == 21, "missing mount entries")
save(
    folder / "result.json",
    dict(
        index=INDEX_HASH,
        images=report,
        files=files,
        bytes=size,
        imageReport=digest(base / "readback.json"),
    ),
)
print(f"NXNative C all-file readback: {len(report)} mounts, {files} SHA-256 matches, {size} bytes")

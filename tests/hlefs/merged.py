"""Compare all visible FS calls against the base index and a fixed MOD manifest."""

import subprocess
from collections import Counter

from pjdios.common import (
    DLC,
    INDEX,
    INDEX_HASH,
    MAC_PIN,
    PRIVATE,
    TITLE,
    VERSION,
    digest,
    inventory,
    read,
    require,
    save,
)

ROOT = PRIVATE / "vfs/hle"
PRODUCT = PRIVATE / "products/ensemble/MOD"
IMAGES = PRIVATE / "nx/images"
SLOTS = {name: int(name, 16) - int(TITLE, 16) - 4096 for name in DLC}


def main():
    original, overlay = expected_files()
    env = {
        "DM_ROMFS": str(IMAGES / "extract/v524288/RomFS.img"),
        "DM_AOC_DIR": str(IMAGES / "aoc"),
        "DM_ROMFS_OVERLAY": str(PRODUCT / "romfs"),
    }
    output = ROOT / "read.tsv"
    print(f"Walking one merged RomFS and {len(SLOTS)} AOC mounts through NXNative FS", flush=True)
    with output.open("wb") as log:
        subprocess.run([ROOT / "read_test", *map(str, SLOTS.values())], env=env, stdout=log, check=True)
    report = verify_visible(output.read_text("utf8").splitlines(), original, overlay)
    report.update(
        index=INDEX_HASH,
        manifest=digest(PRODUCT / "manifest.json"),
        nxnative=MAC_PIN,
        imageReport=digest(IMAGES / "readback.json"),
        entries=digest(output),
    )
    save(ROOT / "result.json", report)
    print(
        f"FS merged view: {report['mounts']} mounts, {report['directories']} directories, "
        f"{report['files']} files, {report['bytes']} bytes; {report['imageFiles']} image, "
        f"{report['overlayFiles']} overlay including {len(report['overrides'])} overrides"
    )


def expected_files(product=PRODUCT):
    require(digest(INDEX) == INDEX_HASH, "wrong input index")
    doc = read(product / "manifest.json")
    require(
        doc["base"] == INDEX_HASH and doc["target"] == dict(title=TITLE, version=VERSION), "wrong base"
    )
    require(doc["dlc"] == list(DLC), "wrong AOC set")
    original = {}
    for f in read(INDEX)["files"]:
        path = f["path"]
        if path.startswith("game/romfs/"):
            name = "rom:/" + path.removeprefix("game/romfs/")
        elif path.startswith("dlc/"):
            _, title, role, rel = path.split("/", 3)
            require(role == "romfs", f"unexpected AOC entry {path}")
            name = f"aoc{SLOTS[title]}:/{rel}"
        else:
            require(path.startswith("code/updated/exefs/"), f"unmapped input {path}")
            continue
        original[name] = ("image", f["bytes"], f["sha256"])
    overlay = {}
    for name, f in doc["files"].items():
        if name.startswith("romfs/"):
            overlay["rom:/" + name.removeprefix("romfs/")] = ("overlay", f["bytes"], f["sha256"])
        else:
            require(name in ("catalog/songs.json", "rules/active.json"), f"unmounted product {name}")
    require(set(overlay) == {"rom:/" + path for path in inventory(product / "romfs")}, "overlay paths")
    return original, overlay


def verify_visible(lines, original, overlay):
    expected = original | overlay
    seen = set()
    dirs = {}
    sources = Counter()
    size = 0
    for line in lines:
        source, number, sha, path = line.split("\t")
        require(path not in seen and path not in dirs, f"duplicate {path}")
        if source == "dir":
            dirs[path] = int(number)
            continue
        value = (source, int(number), sha)
        require(
            expected.get(path) == value,
            f"FS mismatch {path} read {value}, expected {expected.get(path)}",
        )
        seen.add(path)
        sources[source] += 1
        size += int(number)
    missing = expected.keys() - seen
    require(not missing, f"missing {sorted(missing)[:3]}")
    roots = {p.split("/", 1)[0] + "/" for p in expected}
    child_counts = Counter()
    for path in (seen | dirs.keys()) - roots:
        parent = path.rsplit("/", 1)[0]
        child_counts[parent + "/" if parent.endswith(":") else parent] += 1
    require(dirs.keys() >= roots and child_counts == Counter(dirs), "directory tree or count mismatch")
    return dict(
        mounts=len(roots),
        directories=len(dirs),
        files=len(seen),
        imageFiles=sources["image"],
        overlayFiles=sources["overlay"],
        bytes=size,
        overrides=sorted(original.keys() & overlay.keys()),
    )


if __name__ == "__main__":
    main()

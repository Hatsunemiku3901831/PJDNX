"""Read back Windows artifacts against the frozen JP input set and independent stage reports."""

from .common import (
    DLC,
    INDEX,
    INDEX_HASH,
    MODULES,
    NS,
    MAC_PIN,
    PRIVATE,
    PROFILE,
    ROLES,
    TITLE,
    VERSION,
    digest,
    inventory,
    read,
    require,
    save,
    validate_nx,
)
from .embed import sections
from .lyric_hooks import sites as lyric_sites
from .score_hooks import sites

NX_OUT = PRIVATE / "nx"


def verify_image(root, entry, expected):
    path = root / entry
    require(
        path.is_file()
        and path.stat().st_size == expected["bytes"]
        and digest(path) == expected["sha256"],
        f"bad image {entry}",
    )


def verify_objects(*, check_originals=True, revision=MAC_PIN):
    pinned = read(INDEX)
    files = {f["path"]: f["sha256"] for f in pinned["files"]}
    modules = read(NX_OUT / "modules.json")
    require(
        modules["nxnative"] == revision
        and modules["title"] == TITLE
        and modules["profile"] == digest(PROFILE / "game.tsv"),
        "profile changed",
    )
    for role in (*ROLES, "main.npdm"):
        expected = files["code/updated/exefs/" + role]
        if check_originals:
            require(digest(NS / "code/updated/exefs" / role) == expected, f"changed source {role}")
        require(
            expected == digest(NX_OUT / "images/extract/v524288/ExeFS" / role),
            f"bad module {role}",
        )
        if role in ROLES:
            require(modules["modules"][role]["sha256"] == expected, "stale module identity")
    normal = NX_OUT / "patched"
    for name, sha in read(normal / "pjd-output.json").items():
        require(digest(normal / name) == sha, f"bad rewrite {name}")
    hook_dir = PRIVATE / "extension/rewrite"
    records = read(PRIVATE / "extension/profile/sites.json")
    require(
        records["sites"] == [list(s) for s in sites()]
        and records["main_sha256"] == files["code/updated/exefs/main"],
        "wrong score profile",
    )
    combined = PRIVATE / "lyric-hooks/combined/rewrite"
    for folder, object_dir, report, key, observers in (
        (normal, NX_OUT / "embed", read(NX_OUT / "embed/report.json"), "sha256", []),
        (hook_dir, hook_dir, read(hook_dir / "trial.json"), "object", sites()),
        (combined, combined, read(combined / "trial.json"), "object", sites() + lyric_sites()),
    ):
        obj = object_dir / "modules.o"
        require(digest(obj) == report[key], "object fingerprint changed")
        parts = sections(obj.read_bytes())
        for name in MODULES:
            binary = folder / (name + ".patched.bin")
            require(digest(binary) == report["modules"][name]["sha256"], f"{name} fingerprint")
            raw = binary.read_bytes()
            assembled = b"".join(
                parts.pop(label)
                for label in (
                    ("__TEXT", f"__dm{name}x0"),
                    (f"__DM{name}W", "__img"),
                    ("__TEXT", f"__dm{name}x1"),
                )
            )
            require(assembled == raw + bytes(-len(raw) % 0x4000), f"{name} sections differ")
        require(not parts, "unexpected sections")
        gate_rows = [s.split("\t") for s in (folder / "main.gates.tsv").read_text("utf8").splitlines()]
        actual = sorted((int(r[3], 0), int(r[2])) for r in gate_rows if r[1] == "obs")
        require(
            actual == sorted((row[0], row[1]) for row in observers),
            "wrong observation gate map",
        )


def verify_shaders(*, revision=MAC_PIN):
    root = PRIVATE / "shader-probe/result"
    shader = read(root / "report.json")
    require(shader["nxnative"] == revision and len(shader["entries"]) == 808, "wrong shader set")
    for path, sha in shader["inputs"].items():
        require(digest(NX_OUT / "split" / path) == sha, f"stale shader split: {path}")
    for key, row in shader["entries"].items():
        for path, field in (
            ("msl/" + key + ".metal", "msl_sha256"),
            ("spirv/" + key + ".spv", "spirv_sha256"),
            ("spirv/" + key + ".res.json", "resources_sha256"),
        ):
            require(digest(root / path) == row[field], f"shader {key} changed: {field}")
    return shader["summary"]


def main():
    validate_nx()
    require(digest(INDEX) == INDEX_HASH, "content index changed")
    previous = read(NX_OUT / "verified.json")
    require(
        previous["title"] == TITLE
        and previous["version"] == VERSION
        and previous["sha256Index"] == INDEX_HASH
        and previous["dlc"] == list(DLC),
        "missing input verification",
    )
    images = NX_OUT / "images"
    image_rows = read(images / "readback.json")
    expected = {
        "extract/v524288/RomFS.img",
        *(f"aoc/{int(k, 16) - int(TITLE, 16) - 4096}.img" for k in DLC),
    }
    require(
        {n for n in inventory(images) if n.endswith(".img")} == expected == image_rows.keys(),
        "image inventory differs",
    )
    require(
        sum(r["files"] for r in image_rows.values()) + len(ROLES) + 1 == previous["files"],
        "file count mismatch",
    )
    for name, entry in image_rows.items():
        verify_image(images, name, entry)
    verify_objects()
    shader = verify_shaders()
    info = {
        "title": TITLE,
        "version": VERSION,
        "revision": MAC_PIN,
        "imageCount": len(image_rows),
        "images": digest(images / "readback.json"),
        "verifiedInputFiles": previous["files"],
        "moduleCount": len(MODULES),
        "scoreGates": len(sites()),
        "lyricGates": len(lyric_sites()),
        "shaders": shader,
    }
    save(PRIVATE / "probe/windows-results.json", info)
    print(
        f"Readback OK: {len(image_rows)} images, three 15-section objects, "
        f"{shader['spirv_validated']} SPIR-V and {shader['msl_reflected']} MSL sources."
    )


if __name__ == "__main__":
    main()

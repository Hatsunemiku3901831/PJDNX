"""Bind the measured JP rewrite, fixed catalog and native adapters to one Apple host."""

import struct

from . import binding, embed, features, mac_arm, score_hooks
from .apple import IOS
from .common import MAC_PIN, MODULES, EXEFS, ROOT, digest, read, require
from .mac_product import PRODUCTS, expected

ARM = mac_arm.ROOT
SOURCES = features.CORE


def registry_for(expansion):
    if expansion and expansion.device:
        return features.DEVICE
    return features.REGISTRIES[13 if expansion and expansion.wide else 12]


def rewrite(variant, *, expansion=None):
    if variant == "ensemble":
        return mac_arm.destination(registry_for(expansion))
    return ARM / "baseline"


def ensemble_sites(bits=12):
    return features.REGISTRIES[bits].arm(score_hooks.load_main())[0]


def check_rewrite(arm, variant):
    combined = variant == "ensemble"
    report = read(arm / "report.json")
    require(report["upstream"] == MAC_PIN and report["object"] == digest(arm / "modules.o"),
            "wrong ARM64 build")
    for role in MODULES:
        require(report["modules"][role]["sha256"] == digest(arm / f"{role}.patched.bin"),
                f"{role} differs from the Apple rewrite")
        for table in ("fixups", "gates", "cuts", "obs"):
            rel = f"{role}.{table}.tsv"
            require(digest(arm / rel) == report["tables"][rel], f"changed guest table: {rel}")
    rows = [line.split("\t") for line in (arm / "main.gates.tsv").read_text().splitlines()]
    observed = [(int(row[3], 0), int(row[2])) for row in rows if row[1] == "obs"]
    require(report["observers"] == len(observed) and bool(observed) == combined,
            "unexpected observers for host variant")
    plan, cuts = [], []
    if combined:
        bits = 13 if arm in (mac_arm.WIDE, mac_arm.TIMED_WIDE) else 12
        registry = features.DEVICE if arm == mac_arm.DEVICE else features.REGISTRIES[bits]
        plan, cuts = registry.arm(score_hooks.load_main())
        mac_arm.verify_lock(report, mac_arm.expected(registry))
    require(sorted(observed) == sorted((row[0], row[1]) for row in plan),
            "wrong score or lyric observers")
    require(report["modules"]["main"]["cuts"] == len(cuts), "wrong selection-screen build")
    return report


def measured_build():
    main = EXEFS / "main"
    require(digest(main) == score_hooks.MAIN_SHA, "unexpected JP program")
    with main.open("rb") as stream:
        header = stream.read(96)
    require(header[:4] == b"NSO0" and header[64:96].hex() == score_hooks.BUILD,
            "unexpected 32-byte main build ID")
    return header[64:96]


def object_header(blob, sections, build_id):
    """Keep only the non-section Mach-O bytes. The app supplies the section data."""
    start = 32 + struct.unpack_from("<I", blob, 20)[0]
    pos = start
    rows = []
    for (segment, section), data in sections.items():
        require(memoryview(blob)[pos:pos + len(data)] == data, "non-contiguous object layout")
        rows.append(f'    {{"{segment}", "{section}", {len(data)}}},')
        pos += len(data)
    require(len(rows) == 3 * len(MODULES) and pos < len(blob), "unexpected object layout")
    lines = ["/* Generated from the measured Apple object and the original JP NSO. */"]
    for name, data in (("nso_build", build_id), ("prefix", blob[:start]), ("suffix", blob[pos:])):
        lines.append(f"static const unsigned char pjd_{name}[] = {{")
        lines.extend("    " + ", ".join(map(str, data[i:i+24])) + "," for i in range(0, len(data), 24))
        lines.append("};")
    lines.append("static const struct { const char *segment, *section; unsigned long length; } pjd_parts[] = {")
    return "\n".join([*lines, *rows, "};", ""])


def session_sources(mod, *, ios, expansion=None):
    """Provide the same gate installation point to both NXNative Apple hosts."""
    arm = rewrite("ensemble", expansion=expansion)
    report = check_rewrite(arm, "ensemble")
    manifest = expansion.manifest if expansion else expected("ensemble")
    rows, songs, policy = binding.deployment_catalog(mod, manifest)
    if expansion:
        start = 0 if expansion.from_jp else PRODUCTS["ensemble"][1]
        require(tuple(songs[start:]) == expansion.additions, "expanded song identities changed")
    else:
        require(len(songs) == PRODUCTS["ensemble"][1], "wrong preset song count")
    files = {}
    for name in SOURCES:
        filename = name.split("/")[1]
        if name.endswith(".c"):
            filename = "hle_pjd_" + filename
        files["dm/host/" + filename] = (ROOT / "native" / name).read_text()
    registry = registry_for(expansion)
    ctx = registry.content(mod, "catalog", rows=rows, songs=songs, ios=ios, manifest=manifest,
                           policy=policy, object=report["object"], masks=None, device=bool(expansion and expansion.device))
    features.merge(files, registry.host_sources(mod, ctx), "session")
    if ctx["device"]:
        from . import apple
        features.merge(files, apple.devmods_sources(ios=ios), "devmods")
    observer = "dm/host/hle_pjd_observer.c"
    files[observer] = "#define PJD_OBSERVER_LOG 1\n" + files[observer]
    if ios:
        blob = (arm / "modules.o").read_bytes()
        files[IOS + "PJDObject.h"] = object_header(blob, embed.sections(blob), measured_build())
        files[IOS + "PJDIdentity.c"] = (ROOT / "native/apple/PJDIdentity.c").read_text()
    return files

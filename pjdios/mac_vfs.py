"""Compile and exercise the Mac NXNative read-only merged filesystem harness."""

import argparse
import hashlib
import subprocess

from .mac_product import expected
from .common import MAC_PIN, NX, PRIVATE, digest, require, save, stage, tool_env, validate_mac_nx
from tests.hlefs.merged import IMAGES, PRODUCT, SLOTS, expected_files, verify_visible


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", action="store_true", help="read the deployed Chinese ensemble app")
    args = parser.parse_args()
    validate_mac_nx()
    if args.app:
        source_root = PRIVATE / "mac/ios/ensemble/derived/Build/Products/Release-iphoneos/DmIOS.app"
        product, romfs = source_root / "MOD", source_root / "romfs.img"
        require(digest(product / "manifest.json") == expected("ensemble"), "wrong deployed manifest")
    else:
        source_root, product, romfs = IMAGES, PRODUCT, IMAGES / "extract/v524288/RomFS.img"
    original, overlay = expected_files(product)
    with stage(PRIVATE / ("mac/vfs-app" if args.app else "mac/vfs")) as out:
        excluded = {'#include "hle.h"', '#include "front.h"', '#include <mach/mach.h>',
                    '#include <sys/clonefile.h>', '#include <sys/xattr.h>'}
        source = NX / "dm/host/hle_fs.c"
        (out / "fs.inc").write_text(''.join(line for line in source.read_text().splitlines(keepends=True)
                                           if line.strip() not in excluded))
        subprocess.run(["clang", "-std=gnu11", "-O2", "-ffunction-sections", "-fdata-sections",
                        "-Wl,-dead_strip", "-pthread", "-I/opt/homebrew/opt/openssl@3/include",
                        "-I" + str(NX / "dm/host"), "-I" + str(out), "tests/hlefs/read.c",
                        "-L/opt/homebrew/opt/openssl@3/lib", "-lcrypto", "-o", str(out / "read_test")], check=True)
        env = dict(tool_env(), DM_ROMFS=str(romfs),
                   DM_AOC_DIR=str(source_root / "aoc"), DM_ROMFS_OVERLAY=str(product / "romfs"))
        with (out / "read.tsv").open("wb") as log:
            subprocess.run([out / "read_test", *map(str, SLOTS.values())], env=env, stdout=log, check=True)
        lines = (out / "read.tsv").read_text().splitlines()
        report = verify_visible(lines, original, overlay)
        if not args.app:
            # Historical 144-song listing, sorted with LF separators and no final newline.
            listing = hashlib.sha256("\n".join(sorted(lines)).encode()).hexdigest()
            require(listing == "52acfcb79842feb349ac614d821e7f3333daeb7f494b79a0002a916ec10109ac",
                    "historical visible entries differ")
            report.update(historicalSortedSha256=listing, historicalSortedEqual=True)
        report.update(nxnative=MAC_PIN, source=digest(source), manifest=digest(product / "manifest.json"),
                      imageReport=digest(IMAGES / "readback.json"), entries=digest(out / "read.tsv"))
        save(out / "result.json", report)
        print(report, flush=True)


if __name__ == "__main__":
    main()

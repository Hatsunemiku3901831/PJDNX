#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
nx=$(python3 -B -c 'from pjdios.common import validate_nx; print(validate_nx())')
host="$nx/dm/host"
out=private/vfs/hle
mkdir -p "$out"
cp "$nx/LICENSE" "$out/LICENSE-NXNative"
# Use the entire translation unit except five non-Linux host includes.
sed -E '/^#include ("hle.h"|"front.h"|<mach\/mach.h>|<sys\/clonefile.h>|<sys\/xattr.h>)$/d' "$host/hle_fs.c" > "$out/fs.inc"
clang -std=gnu11 -O2 -ffunction-sections -fdata-sections -Wl,--gc-sections -pthread \
    -I"$host" -I"$out" tests/hlefs/read.c -lcrypto -o "$out/read_test"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
nx=$(python3 -B -c 'from pjdios.common import validate_nx; print(validate_nx())')
inputs=$(python3 -B -c 'from pjdios.common import NS; print(NS)')
python3 -B -m tests.vfs.extract
cc -std=c11 -Wall -Wextra -Werror -Wno-unused-function -I"$nx/dm/host" tests/vfs/harness.c -o private/vfs/vfs_test
base=private/nx/images/extract/v524288/RomFS.img
dir=private/nx/images/aoc
for n in 1 2 3 4 5 6 7 8 9 10 11 12 13 16 17 18 19 20 23 24; do
 printf 'aoc %s ' "$n"; private/vfs/vfs_test "$dir/$n.img"
done
printf 'base '; private/vfs/vfs_test "$base"
products=(selected expanded eden extended integrated modules ensemble)
python3 tests/vfs/fixtures.py "${products[@]}"
for malformed in private/vfs/bad-magic.img private/vfs/truncated.img; do
 if private/vfs/vfs_test "$malformed" > /dev/null 2>&1; then echo "malformed image accepted" >&2; exit 1; fi
done
echo "malformed fixtures rejected"
for product in "${products[@]}"; do
  printf '%s ' "$product"
  private/vfs/vfs_test "$base" "private/products/$product/MOD/romfs" "$dir/1.img" \
    "$inputs/game/romfs" "$inputs/dlc/0100F3100DA47001/romfs" private/media/1369/movie.mp4 \
    "private/vfs/$product.tsv" "$product"
done

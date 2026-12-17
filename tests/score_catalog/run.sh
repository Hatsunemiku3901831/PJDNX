#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if (( $# == 0 )); then set -- selected; fi
for variant in "$@"; do
  case "$variant" in selected|expanded|extended|modules) ;; *) echo "usage: bash tests/score_catalog/run.sh [selected|expanded|extended|modules]..." >&2; exit 2;; esac
  test -f "private/MOD/reports/$variant-readback.json" || { echo "readback missing: $variant" >&2; exit 2; }
done
archive=private/scores/sqlite.zip
test -f "$archive" || { echo "SQLite 3.55.0 archive missing" >&2; exit 2; }
test "$(openssl dgst -sha3-256 "$archive" | awk '{print $NF}')" = d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214 || { echo "SQLite archive hash mismatch" >&2; exit 2; }
mkdir -p private/score-catalog
src=private/score-catalog
export TMPDIR="$PWD/$src"
unzip -p "$archive" sqlite-amalgamation-3550000/sqlite3.c > "$src/sqlite3.c"
unzip -p "$archive" sqlite-amalgamation-3550000/sqlite3.h > "$src/sqlite3.h"
cc -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I"$src" -Ifeatures/song-limit/native features/song-limit/native/extension.c tests/score_catalog/test.c "$src/sqlite3.c" \
    -lpthread -ldl -o "$src/check"

# Reuse one freshly compiled binary. Each scenario gets its own store and its own processes.
for variant in "$@"; do
    work=$(mktemp -d "$src/fixture.$variant.XXXXXXXX")
    PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PWD" python3 -B tests/score_catalog/fixture.py "$variant" "$work/input.tsv"
    "$src/check" "$work/input.tsv" "$work/synthetic.db"
    "$src/check" "$work/input.tsv" "$work/synthetic.db" verify
    if [ "$variant" = modules ]; then
      # Prefixes of the exact 221 native IDs and final song identities straddle the old bound.
      for total in 299 300 301; do
        head -n "$total" "$work/input.tsv" > "$work/input-$total.tsv"
        test "$(wc -l < "$work/input-$total.tsv")" -eq "$total"
        "$src/check" "$work/input-$total.tsv" "$work/edge-$total.db"
        "$src/check" "$work/input-$total.tsv" "$work/edge-$total.db" verify
      done
    fi
    echo "fixture directory: $work"
done

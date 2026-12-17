#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p private/upgrade
work=$(mktemp -d "$PWD/private/upgrade/run.XXXXXXXX")
export TMPDIR="$work" PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PWD"
src=private/scores/sqlite-amalgamation-3550000
test "$(openssl dgst -sha3-256 "$src/sqlite3.c" | awk '{print $NF}')" = 0ec0baba5c3f7d2a1b50193495f90d4336bf218d7d10ee29af0c7dedf16d3156
python3 -B tests/upgrade/fixture.py prepare "$work"
cc -std=c11 -O0 -I"$src" -c "$src/sqlite3.c" -o "$work/sqlite3.o"
cc -std=c11 -Wall -Wextra -Werror -O1 -fsanitize=address,undefined -fno-omit-frame-pointer \
    -I"$src" -Ifeatures/song-limit/native features/song-limit/native/extension.c tests/upgrade/test.c "$work/sqlite3.o" \
    -lpthread -ldl -o "$work/check"
"$work/check" "$work/new.tsv" "$work/test.db" "$work/reference.db" add
"$work/check" "$work/old.tsv" "$work/test.db" "$work/reference.db" old
"$work/check" "$work/new.tsv" "$work/test.db" "$work/reference.db" verify
python3 -B tests/upgrade/fixture.py verify "$work"
echo "Upgrade evidence: $work"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
src=private/scores/sqlite-amalgamation-3550000
test "$(openssl dgst -sha3-256 "$src/sqlite3.c" | awk '{print $NF}')" = 0ec0baba5c3f7d2a1b50193495f90d4336bf218d7d10ee29af0c7dedf16d3156
mkdir -p private/extension
work=$(mktemp -d private/extension/fixture.XXXXXXXX)
export TMPDIR="$PWD/$work"
cc -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer \
  -I"$src" -Ifeatures/song-limit/native features/song-limit/native/extension.c tests/extension/test.c \
  "$src/sqlite3.c" -lpthread -ldl -o "$work/check"
"$work/check" "$work/side.db"
rm "$work/check" "$work/side.db"
rmdir "$work"

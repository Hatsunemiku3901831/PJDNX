#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
dir=private/scores
src="$dir/sqlite-amalgamation-3550000"
mkdir -p "$dir"
if [ ! -f "$dir/sqlite.zip" ]; then
  curl -fsSL https://www.sqlite.org/2026/sqlite-amalgamation-3550000.zip -o "$dir/sqlite.zip"
fi
ziphash=$(openssl dgst -sha3-256 "$dir/sqlite.zip" | awk '{print $NF}')
[ "$ziphash" = d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214 ] || { echo "SQLite archive hash mismatch" >&2; exit 1; }
unzip -oq "$dir/sqlite.zip" -d "$dir"
hash=$(openssl dgst -sha3-256 "$src/sqlite3.c" | awk '{print $NF}')
[ "$hash" = 0ec0baba5c3f7d2a1b50193495f90d4336bf218d7d10ee29af0c7dedf16d3156 ] || { echo "SQLite source hash mismatch" >&2; exit 1; }
PJD_SCORE_TEST_DIR=$(mktemp -d "$dir/fixture.XXXXXXXX")
export PJD_SCORE_TEST_DIR
trap 'rmdir "$PJD_SCORE_TEST_DIR" 2>/dev/null || true' EXIT
cc -std=c11 -Wall -Wextra -Werror -I"$src" features/song-limit/scores/scores.c tests/scores/test.c "$src/sqlite3.c" -lpthread -ldl -o "$dir/test"
"$dir/test"
if [ "${SANITIZE:-0}" = 1 ]; then
  cc -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer -I"$src" features/song-limit/scores/scores.c tests/scores/test.c "$src/sqlite3.c" -lpthread -ldl -o "$dir/test-sanitized"
  "$dir/test-sanitized"
fi

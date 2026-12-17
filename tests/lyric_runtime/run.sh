#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p private/lyric-runtime
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PWD" python3 -B tests/lyric_runtime/prepare.py
cc -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer  -Ifeatures/long-lyrics/native features/long-lyrics/native/lyrics.c tests/lyric_runtime/test.c -o private/lyric-runtime/check
private/lyric-runtime/check private/lyric-runtime/replay.bin

PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PWD" python3 -B tests/lyric_runtime/prepare_dsc.py
cc -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer \
 -Ifeatures/long-lyrics/native features/long-lyrics/native/lyrics.c features/long-lyrics/native/observer.c tests/lyric_runtime/test_observer.c -o private/lyric-runtime/check-observer
private/lyric-runtime/check-observer private/lyric-runtime/dsc-replay.bin
if [[ "${1:-}" == product ]]; then
  PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PWD" python3 -B tests/lyric_runtime/prepare_product.py
  private/lyric-runtime/check-observer private/lyric-runtime/product.bin
fi

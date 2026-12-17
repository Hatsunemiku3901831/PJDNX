#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
lib=private/binding/lib
wheel=private/arm64/unicorn-2.1.4-cp37-abi3-manylinux_2_17_x86_64.manylinux2014_x86_64.whl
test "$(sha256sum "$wheel" | awk '{print $1}')" = 9d6e6dea140560de4ebd8446661f7ef84a357d428c14a3ef09dacd306ec8c239
mkdir -p "$lib"
unzip -oq "$wheel" 'unicorn/include/unicorn/*.h' 'unicorn/lib/libunicorn.so.2' -d "$lib"
src=private/scores/sqlite-amalgamation-3550000
test "$(openssl dgst -sha3-256 "$src/sqlite3.c" | awk '{print $NF}')" = 0ec0baba5c3f7d2a1b50193495f90d4336bf218d7d10ee29af0c7dedf16d3156
work=$(mktemp -d private/binding/run.XXXXXXXX)
export TMPDIR="$PWD/$work"
mkdir -p private/lyric-runtime
PYTHONPATH="$PWD" python3 -B tests/lyric_runtime/prepare_product.py
PYTHONPATH="$PWD" python3 -B - <<'PY'
from pathlib import Path
from pjdios.common import digest,read
root=Path("private/binding/data")
info=read(root/'session.json')
fixture=read(Path("private/lyric-runtime/product.json"))
assert info['generated']==digest(root/'bound.inc')
assert info['catalogHeader']==digest(root/'pjd_eden_catalog.h')
assert info['manifest']==fixture['manifest']==digest(Path("private/products/ensemble/MOD/manifest.json"))
assert fixture['sha256']==digest(Path("private/lyric-runtime/product.bin"))
assert info['object']==digest(Path("private/lyric-hooks/combined/rewrite/modules.o"))
PY
for language in c c++; do
    cc -x "$language" -fsyntax-only -Werror -Wall -Wextra -Ifeatures/song-limit/native -Ifeatures/long-lyrics/native \
        -Inative/eden -Iprivate/binding/data native/eden/fixed.h
done
cc -std=c11 -Wall -Wextra -Werror -O1 -I"$src" -I"$lib/unicorn/include" -Ifeatures/song-limit/native -Ifeatures/long-lyrics/native \
    -Inative/eden -Iprivate/binding/data -c tests/binding/test.c -o "$work/test.o"
cc -std=c11 -Wall -Wextra -Werror -I"$src" -Ifeatures/song-limit/native -Ifeatures/long-lyrics/native -Inative/eden \
    features/song-limit/native/extension.c features/long-lyrics/native/lyrics.c features/long-lyrics/native/observer.c native/eden/eden.c \
    "$work/test.o" "$src/sqlite3.c" "$lib/unicorn/lib/libunicorn.so.2" -lpthread -ldl -lm -o "$work/check"
export LD_LIBRARY_PATH="$PWD/$lib/unicorn/lib"
build=$(python3 -B -c 'import json; print(json.load(open("private/nx/modules.json"))["modules"]["main"]["full"])')
manifest=$(sha256sum private/products/ensemble/MOD/manifest.json | cut -d' ' -f1)
object=$(sha256sum private/lyric-hooks/combined/rewrite/modules.o | cut -d' ' -f1)
"$work/check" "$work/synthetic.db" private/lyric-runtime/product.bin write "$build" "$manifest" "$object"
"$work/check" "$work/synthetic.db" private/lyric-runtime/product.bin read "$build" "$manifest" "$object"
echo "joint test: $work"

#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
nx=$(python3 -B -c 'from pjdios.common import validate_nx; print(validate_nx())')
mkdir -p private/vfs/full
python3 -B -m tests.vfs.extract
cc -std=c11 -O2 -Wall -Wextra -Werror -Wno-unused-function -I"$nx/dm/host" \
  tests/vfs/full.c -lcrypto -o private/vfs/full/full_test
PYTHONPATH="$PWD" python3 -B tests/vfs/full.py

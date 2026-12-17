#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
bash tests/hlefs/build.sh
PYTHONPATH="$PWD" python3 -B tests/hlefs/merged.py

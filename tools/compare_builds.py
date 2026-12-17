"""Compare the actual Windows fixed outputs across two full local runs."""

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios.common import PRIVATE, digest, read, require, save

BASELINE = PRIVATE / "probe/repeat-before.json"
RESULT = PRIVATE / "probe/repeat-after.json"


def snapshot():
    names = (
        "baseline",
        "single",
        "selected",
        "expanded",
        "eden",
        "extended",
        "integrated",
        "modules",
        "ensemble",
    )
    paths = [f"products/{name}/MOD/manifest.json" for name in names]
    paths.extend(
        (
            "nx/embed/modules.o",
            "extension/rewrite/modules.o",
            "lyric-hooks/combined/rewrite/modules.o",
            "nx/images/readback.json",
            "MOD/selection.json",
            "MOD/experiments/ensemble.json",
            "MOD/reports/modules-readback.json",
            "MOD/reports/ensemble-readback.json",
            "MOD/reports/ensemble-audio.json",
            "module-test/evidence.json",
        )
    )
    return {p: digest(PRIVATE / p) for p in paths}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["before", "after"])
    args = parser.parse_args()
    now = snapshot()
    if args.action == "before":
        save(BASELINE, now)
        print("Saved", len(now), "digests before a local Windows rebuild")
    else:
        old = read(BASELINE)
        changed = sorted(k for k in old.keys() | now.keys() if now.get(k) != old.get(k))
        save(RESULT, dict(before=old, after=now, changed=changed))
        require(not changed, f"files differ: {changed}")
        print("Verified", len(now), "identical digests across consecutive builds")

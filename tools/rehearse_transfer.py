"""Expand the prepared Windows archives into a disposable local folder, then test the copy."""

import os
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

from pjdios.common import PRIVATE, digest, read, require, save
from tools.verify_transfer import verify

SOURCE = PRIVATE / "transfer"


def main():
    binding = read(SOURCE / "TRANSFER.json")
    reports = {}
    for name in ("Base", "Current"):
        file = SOURCE / name / "FILES.json"
        require(digest(file) == binding["checks"][f"{name}/FILES.json"], f"changed {name} manifest")
        reports[name] = read(file)
    size = sum(doc["bytes"] for doc in reports.values())
    require(shutil.disk_usage(PRIVATE).free > size, "not enough room for the local extraction check")
    with tempfile.TemporaryDirectory(dir=PRIVATE, prefix=".transfer-test-") as work:
        scratch = Path(work)
        for name, doc in reports.items():
            for filename, members in doc["archives"].items():
                print(f"Expanding {filename}", flush=True)
                with zipfile.ZipFile(SOURCE / name / filename) as archive:
                    for path in members:
                        require(
                            (scratch / path).resolve().is_relative_to(scratch), "invalid member path"
                        )
                        archive.extract(path, scratch)
        verify(SOURCE, scratch)
        root = scratch / "PJDIOS"
        # Never satisfy a dependency from an existing development checkout.
        env = {k: v for k, v in os.environ.items() if not k.startswith("PJD_")}
        env.update(PJD_MODS=str(scratch / "absent-steam"))
        subprocess.run(
            [sys.executable, "-E", "-B", "-S", "-X", "utf8", "-m", "pjdios.copied_check"],
            cwd=root,
            env=env,
            check=True,
        )
        require(
            digest(root / "private/products/ensemble/MOD/manifest.json") == binding["manifest"],
            "extracted product differs",
        )
        # Only use the included scripts and pages, with the host's installed Node and browser.
        for test in ("report.cjs", "listen.cjs"):
            subprocess.run(["node", str(root / "tests" / test)], cwd=root, env=env, check=True)
        files = sum(doc["files"] for doc in reports.values())
    save(
        PRIVATE / "probe/transfer-extraction.json",
        dict(
            bytes=size,
            files=files,
            summary=digest(SOURCE / "TRANSFER.json"),
            manifest=binding["manifest"],
            browser="passed",
        ),
    )
    print(f"PASS disposable copy: {files:,} files / {size:,} bytes, offline index and listening page")


if __name__ == "__main__":
    main()

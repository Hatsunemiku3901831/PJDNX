"""Run the unmodified pinned survey in the local Ubuntu WSL (CPython 3.14, x86_64)."""

import argparse
import hashlib
import io
import json
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root))
from pjdios.common import NX, PRIVATE, TITLE, require, stage, validate_nx

wheels = {
    "capstone/5.0.9": "273fd8d747d2e35c88f91450be51a603ecfaafb00d96d9f315dcb8689c86193e",
    "lz4/4.4.5": "0bba042ec5a61fa77c7e380351a61cb768277801240249841defd2ff0a10742f",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--bootstrap", action="store_true", help="fetch two pinned Linux wheels from PyPI"
    )
    args = parser.parse_args()
    validate_nx()
    require((NX / "scripts/build_ipa_from_nsp.py").is_file(),
            "Historical WSL survey is not part of the Apple runtime. Use python -B -m pjdios.nx verify.")
    wsl = ["wsl.exe", "-d", "Ubuntu", "--"]
    subprocess.run(
        [
            *wsl,
            "python3",
            "-B",
            "-c",
            "import sys,platform;assert sys.version_info[:2]==(3,14) and platform.machine()=='x86_64'",
        ],
        check=True,
    )
    lib = PRIVATE / "nx/wsl"
    if args.bootstrap:
        with stage(lib) as dest:
            for project, sha in wheels.items():
                with urllib.request.urlopen(f"https://pypi.org/pypi/{project}/json", timeout=30) as req:
                    metadata = json.load(req)
                (url,) = [f["url"] for f in metadata["urls"] if f["digests"]["sha256"] == sha]
                require(url.startswith("https://files.pythonhosted.org/"), "unrecognized wheel host")
                with urllib.request.urlopen(url, timeout=60) as req:
                    package = req.read()
                require(hashlib.sha256(package).hexdigest() == sha, "wheel hash mismatch")
                with zipfile.ZipFile(io.BytesIO(package)) as z:
                    z.extractall(dest)
    require(lib.is_dir(), "first run needs --bootstrap")

    def linux(path):
        return subprocess.check_output([*wsl, "wslpath", "-a", path.as_posix()], text=True).strip()

    subprocess.run(
        [
            *wsl,
            "env",
            "-u",
            "DM_GAMES_DIR",
            "PYTHONDONTWRITEBYTECODE=1",
            "PYTHONPATH=" + linux(lib),
            "DM_PREWARM_UPLOAD_URL=",
            "python3",
            "-B",
            linux(NX / "scripts/build_ipa_from_nsp.py"),
            "--survey-only",
            "--provisional",
            "--expect-title-id",
            TITLE,
            linux(PRIVATE / "nx/images"),
        ],
        check=True,
    )


if __name__ == "__main__":
    main()

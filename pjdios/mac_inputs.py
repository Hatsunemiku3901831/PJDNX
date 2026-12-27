"""Shared JP 1.0.8 inputs for NXNative on Apple Silicon and iOS."""

import shutil
import subprocess

from .common import NX, TITLE


def clone(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["/bin/cp", "-cpR", source, target], check=True)


def export_nx(src):
    """Keep generated headers, build objects and local game data out of the runtime."""
    shutil.copytree(NX, src, dirs_exist_ok=True, ignore=shutil.ignore_patterns("__pycache__", ".DS_Store"))
    (src / "dm/games" / TITLE).mkdir()

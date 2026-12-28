#!/usr/bin/env python3
"""检查、编译、重签或打包 Mac 应用。"""
import argparse
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios import mac_app


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for name in ("check", "compile", "zip"):
        commands.add_parser(name)
    commands.add_parser("sign").add_argument("--identity", required=True)
    args = parser.parse_args()
    if args.action == "compile":
        mac_app.compile_app()
        mac_app.compile_manager()
    elif args.action == "check":
        mac_app.check()
    elif args.action == "sign":
        mac_app.sign(args.identity)
    else:
        mac_app.zip_app()


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))

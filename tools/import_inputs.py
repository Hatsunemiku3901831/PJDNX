#!/usr/bin/env python3
"""从只读的 JP 1.0.8 明文、20 个 DLC 和三份自备件生成本机定位文件与索引。"""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pjdios.inputs import import_inputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("romfs", "exefs", "atlas", "control"):
        parser.add_argument("--" + key, required=True, type=Path)
    parser.add_argument("--dlc", required=True, type=Path, nargs="+")
    import_inputs(**vars(parser.parse_args()))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError) as error:
        raise SystemExit(f"导入已停止，未替换上次导入。{error}\n见 docs/cards/workspace.md") from error

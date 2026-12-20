"""核对转制迁移表与两端实际发现的用例。"""

from collections import Counter
import csv
from pathlib import Path
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
PACKAGE = ROOT / "native/modkit"


def main():
    with (PACKAGE / "PARITY.tsv").open(encoding="utf-8", newline="") as source:
        rows = list(csv.DictReader(source, delimiter="\t"))
    groups = Counter(row["group"] for row in rows)
    issues = list(problems(rows, groups))
    if issues:
        print(*issues, sep="\n")
        return 1
    print("PASS", " ".join(f"{key}={groups[key]}" for key in "ABCN"))


def test_ids(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from test_ids(item)
        else:
            yield item.id()


def problems(rows, groups):
    if sum(groups[k] for k in "ABC") != 215:
        yield "A、B、C 组合计应为 215 条"
    found = set(test_ids(unittest.defaultTestLoader.discover(str(ROOT / "tests"))))
    swift = set(subprocess.check_output(
        ["swift", "test", "list", "--package-path", PACKAGE, "--disable-sandbox"], text=True
    ).splitlines())
    seen = set()
    for row in rows:
        name, state, target = row["python"], row["state"], row["swift"]
        if name in seen:
            yield f"重复用例 {name}"
        seen.add(name)
        if state != ("keep" if name in found else "gone"):
            yield f"用例状态不符 {name} {state}"
        if target != "-":
            for test in target.split(","):
                if test not in swift:
                    yield f"未发现 Swift 用例 {name} → {test}"
        elif row["group"] == "A" and state == "gone":
            yield f"缺少 Swift 对应项 {name}"
    for name in sorted(found - seen):
        yield f"未登记 Python 用例 {name}"


if __name__ == "__main__":
    sys.exit(main())

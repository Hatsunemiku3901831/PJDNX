"""Workspace invariants shared by the offline and Apple stages."""

from functools import cache
import gzip
import hashlib
import json
import os
import shutil
import stat
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PRIVATE = ROOT / "private"
MACOS = sys.platform == "darwin"
INPUTS = PRIVATE / "inputs"
# Historical probes alone still accept the old tree.
NS = INPUTS / "NSPJDRE"
NX = ROOT / "native/runtime"
MAC_PIN = "703b16ba735652f06755226043f0536a67afbe63"
PIN = "77c6b875b1cc80837d0b0037dfac2903ef96f58a"  # Historical Windows reports only.
TITLE = "0100F3100DA46000"
PACKAGES = {"v524288": "1.0.8", "v589824": "1.0.9"}
PACKAGE = os.environ.get("PJD_PACKAGE", "v589824")
if PACKAGE not in PACKAGES:
    raise SystemExit(f"PJD_PACKAGE={PACKAGE}，可选 {'、'.join(f'{k}（{v}）' for k, v in PACKAGES.items())}")
VERSION = PACKAGES[PACKAGE]
# 1.0.8 的产物留在 private/ 原位，1.0.9 的全部在 private/v589824/。
WORK = PRIVATE if PACKAGE == "v524288" else PRIVATE / PACKAGE
JP = WORK / ("jp" + VERSION.replace(".", ""))
BUNDLE_PREFIX = f"local.pjdios.{JP.name}"
LOCATOR = JP / "inputs.json"
INDEX = JP / "pjd-content.index.json"
LANGUAGE = "zh-Hans"
PROFILE = ROOT / "profiles" / TITLE  # 两版共用
GAME = ROOT / "profiles" / PACKAGE / TITLE  # 这一版的
MODULES = ("main", "subsdk0", "subsdk1", "subsdk2", "sdk")
ROLES = ("rtld", *MODULES)
DEFAULT_MODS = INPUTS / "mods"
STEAM = Path(os.environ.get("PJD_MODS", DEFAULT_MODS)).resolve()


def require(condition, error):
    if not condition:
        raise ValueError(error)


def digest(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def farc_gzip(raw):
    # The Eden manifest pins the Windows gzip OS byte. Python 3.12 inherits it from zlib.
    data = gzip.compress(raw, compresslevel=9, mtime=0)
    return data[:9] + b"\x0a" + data[10:]


def canonical(obj):
    return json.dumps(
        obj, sort_keys=True, ensure_ascii=False, allow_nan=False, separators=(",", ":")
    ).encode()


def save(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        f.write(canonical(obj) + b"\n")
    try:
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def read(path):
    def unique(pairs):
        result = {}
        for k, v in pairs:
            require(k not in result, f"{path.name}: duplicate JSON key {k}")
            result[k] = v
        return result

    return json.loads(
        path.read_text("utf-8"),
        object_pairs_hook=unique,
        parse_constant=lambda x: require(False, f"invalid JSON: {x}"),
    )


LOCK = read(GAME / "content-lock.json")
INDEX_HASH = LOCK["index"]
DLC = tuple(sorted(key.split("/")[1] for key in LOCK["mounts"] if key.startswith("dlc/")))
PREFIXES = ("code/updated/exefs", "game/romfs", *(f"dlc/{key}/romfs" for key in DLC))


def load_mounts():
    if not LOCATOR.exists():
        return {}
    paths = read(LOCATOR)
    require(isinstance(paths, dict) and paths.keys() == set(PREFIXES) and
            all(isinstance(v, str) and Path(v).is_absolute() for v in paths.values()),
            f"无效定位文件 {LOCATOR}，请重新运行 tools/import_inputs.py")
    return {k: Path(v) for k, v in paths.items()}


MOUNTS = load_mounts()
EXEFS = MOUNTS.get("code/updated/exefs", JP / "missing-exefs")
ROMFS = MOUNTS.get("game/romfs", JP / "missing-romfs")
AOC = {key: MOUNTS[f"dlc/{key}/romfs"] for key in DLC} if MOUNTS else {}


def source(rel):
    parts = Path(rel).parts
    count = 2 if parts[0] == "game" else 3
    prefix = "/".join(parts[:count])
    require(prefix in MOUNTS and ".." not in parts, f"未挂载 {rel}，请运行 tools/import_inputs.py")
    return MOUNTS[prefix].joinpath(*parts[count:])


def hook_rows(kind, feature):
    """这一版 main 的改写行。cut：偏移、原字节、新字节、说明。observe：偏移、门和事件、指令字、说明。"""
    rows = (line.split("\t") for line in (GAME / "hooks.tsv").read_text("utf-8").splitlines())
    return [(int(offset, 16), int(a) if kind == "observe" else a, b, reason)
            for k, key, offset, a, b, reason in rows if (k, key) == (kind, feature)]


def check_plain(path):
    s = path.lstat()
    require(
        (stat.S_ISDIR(s.st_mode) or stat.S_ISREG(s.st_mode))
        and not (getattr(s, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT),
        f"symlink, junction or special file: {path}",
    )


def inventory(root):
    check_plain(root)
    require(root.is_dir(), f"directory expected: {root}")

    def raise_error(e):
        raise e

    for d, dirs, files in os.walk(root, onerror=raise_error):
        for name in dirs + files:
            check_plain(Path(d) / name)
        for name in files:
            yield (Path(d) / name).relative_to(root).as_posix()


@contextmanager
def stage(dest):
    """Refuse redirected parents and publish with a same-volume recoverable rename."""
    dest = Path(dest).absolute()
    require(
        dest != PRIVATE and dest.is_relative_to(PRIVATE) and ".." not in dest.parts,
        "output outside private",
    )
    parent = PRIVATE.parent
    for segment in dest.parent.relative_to(parent).parts:
        parent /= segment
        parent.mkdir(exist_ok=True)
        check_plain(parent)
    if dest.exists():
        check_plain(dest)
        require(dest.is_dir(), f"not a directory: {dest}")
    with tempfile.TemporaryDirectory(prefix=".work-", dir=dest.parent) as td:
        base = Path(td)
        # If even rollback fails, keep the last good version out of temp cleanup.
        out, old = base / "new", base.with_suffix(".previous")
        require(not old.exists(), f"recovery path occupied: {old}")
        out.mkdir()
        yield out
        if dest.exists():
            dest.rename(old)
        try:
            out.rename(dest)
        except BaseException:
            if old.exists():
                old.rename(dest)
            raise
        if old.exists():
            shutil.rmtree(old)


@cache
def validate_nx():
    """Check the checked-in subset, including the two native translator tools."""
    origin = read(NX / "ORIGIN.json")
    require(origin["commit"] == MAC_PIN, "unexpected runtime origin")
    expected = {row["path"] for row in origin["files"]} | {"ORIGIN.json"}
    actual = {name for name in inventory(NX) if "__pycache__" not in name and not name.endswith(".DS_Store")}
    require(actual == expected, f"unexpected or missing runtime files: {sorted(actual ^ expected)[:8]}")
    for row in origin["files"]:
        path = NX / row["path"]
        require(digest(path) == row.get("local_sha256", row["sha256"]), f"runtime digest changed: {path}")
        if MACOS and row["mode"] == "100755":
            require(os.access(path, os.X_OK), f"missing executable bit: {path}")
    return NX


validate_mac_nx = validate_nx


@cache
def runtime_id():
    """Identify the checked runtime and the adapters compiled alongside it."""
    validate_nx()
    files = [NX / "ORIGIN.json", GAME / "game.tsv", GAME / "hooks.tsv", PROFILE / "keyboard.tsv",
             PROFILE / "features.json"]
    files.extend(p for p in (ROOT / "features").rglob("*") if p.suffix in (".c", ".h", ".inc", ".json", ".py"))
    for folder in ("apple", "eden"):
        files.extend(p for p in (ROOT / "native" / folder).iterdir() if p.is_file() and not p.name.startswith("."))
    return hashlib.sha256(canonical({p.relative_to(ROOT).as_posix(): digest(p) for p in files})).hexdigest()


def tool_env():
    # Keep the calling shell's signing and code/overlay options out of this build.
    env = {
        k: v
        for k, v in os.environ.items()
        if not k.upper().startswith(("DM_", "PYTHON")) and k not in ("GAME", "J")
    }
    env.update(
        DM_GAME=TITLE,
        DM_GAMES_DIR=str(GAME.parent),
        DM_GAMES_FIRST="1",
        DM_REWRITE_J="1",
        DM_PREWARM_UPLOAD_URL="",
        PYTHONUTF8="1",
        PYTHONDONTWRITEBYTECODE="1",
        J="4",
    )
    return env

"""调用本机的 PJDModKit 命令行程序。"""

from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from .common import ROOT, canonical

BINARY = ROOT / "native/modkit/.build/release/pjdmod"


def call(op, request=None):
    process = subprocess.run([BINARY, op], input=canonical({} if request is None else request), capture_output=True)
    if process.returncode:
        raise ValueError(process.stderr.decode().removesuffix("\n"))
    return json.loads(process.stdout)


@contextmanager
def scratch():
    with TemporaryDirectory() as folder:
        yield Path(folder)

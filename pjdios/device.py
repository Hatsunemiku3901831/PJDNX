"""从原版输入和 Eden 预设生成随设备版分发的基础表与 MOD。"""

from . import fixed, modkit
from .common import ROOT, digest, stage


def preset(out):
    with stage(out) as work:
        result = modkit.call("device-preset", dict(inputs=fixed.merge_inputs(), out=str(work)))
    return result["manifest"]


def base(out, ledger):
    root = ROOT / "native/modkit"
    files = [root / "Package.swift"]
    for folder in ("Sources", "Vendor"):
        files.extend(p for p in (root / folder).rglob("*") if p.is_file())
    kit = fixed.fingerprint({p.relative_to(ROOT).as_posix(): digest(p) for p in files})
    with stage(out) as work:
        request = dict(inputs=fixed.merge_inputs(), out=str(work), kit=kit)
        if ledger is not None:
            request["ledger"] = str(ledger)
        modkit.call("device-base", request)

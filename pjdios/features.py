"""Discover trusted, checked-in adapters. Nothing is imported from the song inbox."""

import hashlib
import importlib.util
import inspect
import re
from pathlib import Path

from .common import PROFILE, ROOT, TITLE, VERSION, canonical, read, require
from .inputs import builds

TARGET = dict(title=TITLE, version=VERSION, builds=builds())
INTERFACES = {"cuts", "observers", "host_sources", "content", "check"}
PLAY = dict(mode="standard", judgment="unchanged", autoplay=False)


def parameters(doc, values):
    schema = doc["params"]
    require(isinstance(values, dict) and values.keys() == schema.keys(), f"{doc['id']} 参数需要 {list(schema)}")
    for key, value in values.items():
        require(any(type(value) is type(v) and value == v for v in schema[key]),
                f"{doc['id']} {key}={value}，允许值 {schema[key]}")


def discover(folder):
    result = {}
    for path in sorted(folder.iterdir()):
        if not path.is_dir() or path.name.startswith((".", "_")):
            continue
        doc = read(path / "feature.json")
        key = path.name
        require(doc["id"] == key and re.fullmatch("[a-z][a-z0-9-]*", key)
                and doc["kind"] in ("host", "function", "content")
                and all(isinstance(doc[k], str) and doc[k] for k in ("version", "name")),
                f"{path}: invalid feature identity")
        require(doc["target"] == TARGET, f"{key}: JP target/build ID mismatch")
        require(all(isinstance(doc[k], dict) for k in ("params", "env", "sources", "provides"))
                and all(isinstance(doc[k], list) and all(isinstance(v, str) for v in doc[k])
                        for k in ("requires", "conflicts", "replaces"))
                and isinstance(doc["gates"], list) and all(type(n) is int and n > 0 for n in doc["gates"])
                and all(re.fullmatch("DM_[A-Z0-9_]+", k) for k in doc["env"])
                and all(isinstance(v, list) and v for v in doc["params"].values())
                and all(isinstance(v, str) and v for v in doc["provides"].values()),
                f"{key}: invalid feature declaration")
        for src, dst in doc["sources"].items():
            require((path / src).resolve().is_relative_to(path.resolve()) and (path / src).is_file()
                    and dst.startswith("dm/") and ".." not in Path(dst).parts, f"{key}: {src} → {dst}")
        if doc["kind"] == "content":
            require(doc.get("when") in ({"spriteSetBits": 12}, {"spriteSetBits": 13}),
                    f"{key}: expected spriteSetBits 12 or 13")
        doc["folder"] = path
        result[key] = doc
    return result


def load_hooks(doc):
    path = doc["folder"] / "hooks.py"
    if not path.exists():
        return {}
    spec = importlib.util.spec_from_file_location("pjd_feature_" + doc["id"], path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    hooks = {}
    for name, fn in inspect.getmembers(module, inspect.isfunction):
        if fn.__module__ == spec.name:
            args = tuple(inspect.signature(fn).parameters.values())
            require(name in INTERFACES and len(args) == 2
                    and all(arg.kind in (arg.POSITIONAL_ONLY, arg.POSITIONAL_OR_KEYWORD) for arg in args),
                    f"{path}: unsupported hook {name}")
            hooks[name] = fn
    return hooks


def merge(dest, items, owner):
    overlap = dest.keys() & items.keys()
    require(not overlap, f"{owner}: duplicate {sorted(overlap)}")
    dest.update(items)


class Registry:
    def __init__(self, available, enabled, bits):
        self.available = available
        self.bits = bits
        self.settings = dict(enabled)
        for key, doc in available.items():
            if doc["kind"] == "content":
                require(key not in enabled, f"{key} 按内容自动启用，请从 enabled 移出")
                if doc["when"] == {"spriteSetBits": bits}:
                    self.settings[key] = {}
        unknown = self.settings.keys() - available.keys()
        require(not unknown, f"unknown features: {sorted(unknown)}")
        self.active = {key: available[key] for key in sorted(self.settings)}
        self.hooks, self.sources, self.env, self.mods, self.rules = {}, {}, {}, {}, {}
        gates = set()
        for key, doc in self.active.items():
            values = self.settings[key]
            parameters(doc, values)
            missing = set(doc["requires"]) - self.active.keys()
            conflicts = set(doc["conflicts"]) & self.active.keys()
            require(not missing, f"{key}: missing dependencies {sorted(missing)}")
            require(not conflicts, f"{key}: conflicts {sorted(conflicts)}")
            for gate in doc["gates"]:
                require(gate not in gates, f"{key}: duplicate gate {gate}")
                gates.add(gate)
            for src, dst in doc["sources"].items():
                merge(self.sources, {dst: doc["folder"] / src}, key)
            merge(self.rules, doc.get("rules", {}), key)
            merge(self.mods, {name: dict(version=v, **doc.get("options", {}), **values)
                              for name, v in doc["provides"].items()}, key)
            merge(self.env, environment(doc, values), key)
            self.hooks[key] = load_hooks(doc)

    def fingerprint(self):
        config = {key: [doc["version"], self.settings[key]] for key, doc in self.active.items()}
        return hashlib.sha256(canonical([config, self.bits])).hexdigest()

    def invoke(self, name, arg, ctx):
        for key, hooks in self.hooks.items():
            if name in hooks:
                ctx["feature"] = self.active[key]
                ctx["params"] = self.settings[key]
                yield key, hooks[name](arg, ctx)

    def content(self, mod, phase, **ctx):
        ctx.update(phase=phase, wide=self.bits == 13)
        for _ in self.invoke("content", mod, ctx):
            pass
        return ctx

    def host_sources(self, mod, ctx):
        files = {dst: path.read_text() for dst, path in self.sources.items()
                 if ctx["ios"] or not dst.startswith("dm/ios/")}
        for key, extra in self.invoke("host_sources", mod, ctx):
            merge(files, extra, key)
        return files

    def check(self, app, executable, proof):
        for _ in self.invoke("check", app, dict(executable=executable, proof=proof)):
            pass

    def arm(self, main_text):
        """The JP main role uses little-endian cut bytes and numeric OBS instruction words."""
        spans, cuts, observers = [], [], []
        used = set()
        for kind in ("cuts", "observers"):
            for key, rows in self.invoke(kind, main_text, {"role": "main"}):
                doc = self.active[key]
                for row in rows:
                    offset, a, b, reason = row
                    if kind == "cuts":
                        before = bytes.fromhex(a)
                        require(len(before) == len(bytes.fromhex(b)), f"{key}: unequal cut sizes")
                        cuts.append(row)
                    else:
                        before = int(b, 16).to_bytes(4, "little")
                        require(a not in used and (a in doc["gates"] or a & 255 in doc["gates"]),
                                f"{key}: undeclared or duplicate gate {a}")
                        used.add(a)
                        observers.append((doc.get("order", 100), row))
                    end = offset + len(before)
                    require(reason and before and offset >= 0 and offset % 4 == end % 4 == 0
                            and main_text[offset:end] == before, f"{key}: main +{offset:#x} original bytes")
                    spans.append((offset, end, key))
        spans.sort()
        for prior, current in zip(spans, spans[1:]):
            require(prior[1] <= current[0], f"main patch overlap {prior[2]} / {current[2]} +{current[0]:#x}")
        # NXNative allocates trampolines in this order. Preserve the deployed ABI.
        return [row for _, row in sorted(observers, key=lambda pair: pair[0])], cuts


def environment(doc, values):
    env = {}
    for key, value in doc["env"].items():
        if isinstance(value, dict):
            param = value.get("param")
            require(param in values and isinstance(value.get("values"), dict)
                    and str(values[param]) in value["values"], f"{doc['id']}: missing {key} parameter mapping")
            value = value["values"][str(values[param])]
        require(type(value) in (int, str), f"{doc['id']}: {key} must be a string or integer")
        env[key] = value
    return env


AVAILABLE = discover(ROOT / "features")
ENABLED = read(PROFILE / "features.json")["enabled"]
REGISTRIES = {bits: Registry(AVAILABLE, ENABLED, bits) for bits in (12, 13)}
DEFAULT = REGISTRIES[12]
MODS = DEFAULT.mods
HOOKS = dict(DEFAULT.rules, functionMods=MODS)
FRAME = MODS["High Frame Rate"]
PRESENTATION = DEFAULT.env


def presentation(frame):
    spec = AVAILABLE["high-frame-rate"]
    require(frame.get("version") == spec["version"], "unexpected frame adapter")
    values = {k: v for k, v in frame.items() if k != "version"}
    parameters(spec, values)
    return environment(spec, values)


# The v1 selection digest is persisted in existing song locks. Keep its logical
# source names independent of the new on-disk paths.
CORE = ["eden/eden.c", "eden/eden.h", "eden/fixed.h", "eden/host.h"]
CONFIG = dict(format="pjdios-features/1", target=dict(title=TITLE, version=VERSION), play=PLAY,
              hooks=HOOKS, scoreLayout="jp-108-11f4", reservedSlots=AVAILABLE["song-id"]["reservedSlots"],
              sources=["extension/extension.c", "extension/extension.h", "lyrics/lyrics.c",
                       "lyrics/lyrics.h", "lyrics/observer.c", "lyrics/observer.h", *CORE])


def dependency(name):
    require(isinstance(name, str), f"无效的 DML 依赖 {name}")
    for key, doc in AVAILABLE.items():
        for provided, version in doc["provides"].items():
            if name in (provided, f"{provided} {version}"):
                require(provided in MODS, f"DML 依赖 {name} 由未启用的插件 {key} 提供")
                return
    raise ValueError(f"未知 DML 依赖 {name}，现有插件 {', '.join(DEFAULT.active)}")


def dll_message(names, package):
    candidates = {re.sub(r"[^a-z0-9]", "", Path(n).stem.lower()) for n in [*names, package]}
    for key, doc in AVAILABLE.items():
        if any(re.sub(r"[^a-z0-9]", "", alias.lower()) in candidates for alias in doc["replaces"]):
            status = "已启用" if key in DEFAULT.active else "未启用"
            return f"{package} 含 PC 插件 {names}，由内置 {key} 替代（{status}），请移出 MODS"
    return f"{package} 含 PC 插件 {names}，没有已登记的原生替代，请移出 MODS"

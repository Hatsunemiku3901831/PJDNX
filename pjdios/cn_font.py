"""JP 1.0.8 FMH3 coverage and append-only glyph records for the fixed Apple hosts."""

from pathlib import Path

from . import fixed, modkit

FONTMAP = Path("romfs/rom_switch/rom/fontmap.farc")
FONT_SHA = "c0dfec4e9cd0a1751c48e36c36e0d5b6f00e3d0d9fddbb37b9a8d88025a92522"


def _tables(data):
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        groups = modkit.call("cn-font-tables", dict(dataPath=str(tmp / "data")))["tables"]
        return {int(i): set(chars) for i, chars in groups.items()}


def _coverage(text, tables):
    return modkit.call("cn-font-coverage", dict(
        text={str(i): "".join(sorted(chars)) for i, chars in text.items()},
        tables={str(i): "".join(sorted(chars)) for i, chars in tables.items()}))


def files(mod: Path) -> dict[str, bytes]:
    with modkit.scratch() as tmp:
        result = modkit.call("cn-font-files", dict(inputs=fixed.merge_inputs(), mod=str(mod), out=str(tmp)))
        return {name: (tmp / str(i)).read_bytes() for i, name in enumerate(result["files"])}


def apply(mod: Path) -> set[str]:
    return set(modkit.call("cn-font-apply", dict(inputs=fixed.merge_inputs(), mod=str(mod)))["files"])


def host_sources(mod: Path) -> dict[str, str]:
    from .common import ROOT

    _, cells, extra = _plan(mod)
    if not cells and not extra:
        return {}
    code = (ROOT / "features/zh-hans/native/JP108.inc").read_text()
    code = code.replace("/* PJD_FONT_CELLS */", ",\n".join("{%d,%d,%d,%d}" % p for p in cells))
    if extra:
        fallback = (ROOT / "features/zh-hans/native/Fallback.inc").read_text()
        fallback = fallback.replace("/* PJD_EXTRA */", ", ".join(hex(ord(c)) for c in extra))
        code = fallback + code.replace('    MLOG("[PJD font] weight',
                                       '    pjd_extra_glyphs(encoder, dst, weight);\n    MLOG("[PJD font] weight')
    return {"dm/gfx/nvn/PJDFont.inc": code}


def _plan(mod):
    with modkit.scratch() as tmp:
        raw = tmp / "fontmap"
        result = modkit.call("cn-font-plan", dict(inputs=fixed.merge_inputs(), mod=str(mod), out=str(raw)))
        return raw.read_bytes() if raw.exists() else None, list(map(tuple, result["cells"])), result["extra"]

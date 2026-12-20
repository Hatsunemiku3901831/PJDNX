"""JP 1.0.8 FMH3 coverage and append-only glyph records for the fixed Apple hosts."""

from pathlib import Path

from . import fixed, modkit

FONTMAP = Path("romfs/rom_switch/rom/fontmap.farc")
FONT_SHA = "c0dfec4e9cd0a1751c48e36c36e0d5b6f00e3d0d9fddbb37b9a8d88025a92522"


def files(mod: Path) -> dict[str, bytes]:
    with modkit.scratch() as tmp:
        result = modkit.call("cn-font-files", dict(inputs=fixed.merge_inputs(), mod=str(mod), out=str(tmp)))
        return {name: (tmp / str(i)).read_bytes() for i, name in enumerate(result["files"])}


def host_sources(mod: Path, *, device=False) -> dict[str, str]:
    from .common import ROOT

    _, cells, extra = _plan(mod)
    if not device and not cells and not extra:
        return {}
    code = (ROOT / "features/zh-hans/native/JP108.inc").read_text()
    code = code.replace("/* PJD_FONT_CELLS */", ",\n".join("{%d,%d,%d,%d}" % p for p in cells))
    if device or extra:
        fallback = (ROOT / "features/zh-hans/native/Fallback.inc").read_text()
        fallback = fallback.replace("/* PJD_EXTRA */", ", ".join(hex(ord(c)) for c in extra))
        anchor = '#if PJD_DEVMODS\n    MLOG("[PJD font] weight'
        code = fallback + code.replace(anchor, '    pjd_extra_glyphs(encoder, dst, weight);\n' + anchor)
    return {"dm/gfx/nvn/PJDFont.inc": code}


def _plan(mod):
    with modkit.scratch() as tmp:
        raw = tmp / "fontmap"
        result = modkit.call("cn-font-plan", dict(inputs=fixed.merge_inputs(), mod=str(mod), out=str(raw)))
        return raw.read_bytes() if raw.exists() else None, list(map(tuple, result["cells"])), result["extra"]

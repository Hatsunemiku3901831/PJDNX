from pjdios.common import ROOT


def host_sources(mod, ctx):
    folder = ROOT / "features/zh-hans/native"
    fallback = (folder / "Fallback.inc").read_text()
    code = (folder / "JP108.inc").read_text()
    anchor = '#if PJD_DEVMODS\n    MLOG("[PJD font] weight'
    code = fallback + code.replace(anchor, '    pjd_extra_glyphs(encoder, dst, weight);\n' + anchor)
    return {"dm/gfx/nvn/PJDFont.inc": code}

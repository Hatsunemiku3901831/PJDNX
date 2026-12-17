def content(mod, ctx):
    if ctx["phase"] == "overlay":
        from pjdios import cn_art, cn_font
        cn_art.apply(mod, wide=ctx["wide"], from_jp=ctx["from_jp"])
        cn_font.apply(mod)


def host_sources(mod, ctx):
    from pjdios import cn_font
    return cn_font.host_sources(mod)

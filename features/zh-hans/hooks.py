def host_sources(mod, ctx):
    from pjdios import cn_font
    return cn_font.host_sources(mod, device=ctx["device"])

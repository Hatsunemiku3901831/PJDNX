def observers(main_text, ctx):
    from pjdios import score_hooks

    score_hooks.verify_words(main_text)
    return score_hooks.sites()


def host_sources(mod, ctx):
    from pjdios.binding import catalog_header

    return {"dm/host/pjd_eden_catalog.h": catalog_header(
        ctx["manifest"], ctx["object"], ctx["policy"], ctx["songs"], chart_masks=ctx["masks"])}

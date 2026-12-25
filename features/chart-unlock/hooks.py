from pjdios.common import hook_rows, require


def observers(main_text, ctx):
    return hook_rows("observe", "chart-unlock")


def content(mod, ctx):
    if ctx["phase"] == "catalog":
        from pjdios import chart_access
        ctx["masks"] = {}, chart_access.native_masks()


def check(app, ctx):
    from pjdios import chart_access
    native = chart_access.native_masks()
    require(bytes(native.get(i, 0) for i in range(max(native) + 1)) in ctx["executable"],
            "linked EX table differs from the official charts")
    ctx["proof"]["chartAccess"] = chart_access.coverage(native)

from pjdios.common import hook_rows, require


def observers(main_text, ctx):
    return hook_rows("observe", "chart-unlock")


def content(mod, ctx):
    if ctx["phase"] == "catalog":
        from pjdios import chart_access
        extra = chart_access.extra_masks(ctx["rows"])
        native = chart_access.native_masks()
        songs = ctx["songs"]
        require(set(extra) == {key for _, key, _ in songs} and
                all(pv not in native for pv, _, _ in songs), "EX roster mismatch")
        print("EX/Extra Extreme coverage: JP", chart_access.coverage(native),
              "EDAN", chart_access.coverage(extra), flush=True)
        ctx["masks"] = extra, native


def check(app, ctx):
    from pjdios import chart_access
    ctx["proof"]["chartAccess"] = chart_access.verify_linked(app / "MOD", ctx["executable"])

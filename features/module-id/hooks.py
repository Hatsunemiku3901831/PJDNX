def content(mod, ctx):
    if ctx["phase"] == "plan":
        from pjdios.module_ids import costume_bindings
        for pid, (label, item) in ctx["pending"].items():
            if refs := costume_bindings(item.song, f"{label} PV{item.pv}"):
                ctx["bindings"][pid] = refs

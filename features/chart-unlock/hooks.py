from hashlib import sha256

from pjdios.common import require


def observers(main_text, ctx):
    require(main_text[0xC9B70:0xC9B78].hex() == "00744439c0035fd6" and
            sha256(main_text[0xC9B40:0xC9BA0]).hexdigest() ==
            "26e649563523d5e619d91d632d20f5bd690ffbc991f576b023514a0263d584e5",
            "unexpected JP chart availability getter")
    return [(0xC9B70, 18 | 16 << 8, "39447400", "jp: read chart availability for fixed edition")]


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

def check(app, ctx):
    from pjdios.common import require

    require(all(s.encode() in ctx["executable"] for s in
                ("PJDPadEditor", "EDAN.Touch.v1.wide", "EDAN.Touch.v1.tall", "编辑按键布局", "触控设置")),
            "missing EDAN editor or localized menu")

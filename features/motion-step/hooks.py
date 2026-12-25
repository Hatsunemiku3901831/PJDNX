from pjdios.common import hook_rows


def cuts(main_text, ctx):
    # 高刷已按整步补偿经过的时间，倒数、正放、倒放都只需乘一次动作倍率。
    if ctx["settings"]["high-frame-rate"]["framerate"] == 60:
        return []
    return hook_rows("cut", "motion-step")

from pjdios.common import hook_rows


def cuts(main_text, ctx):
    return hook_rows("cut", "pv-range")

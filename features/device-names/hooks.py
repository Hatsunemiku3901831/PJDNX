from pjdios.common import hook_rows


def observers(main_text, ctx):
    return hook_rows("observe", "device-names")

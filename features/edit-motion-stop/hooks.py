from pjdios.common import hook_rows


# The engine loops every edit motion it starts, whatever the motion's own flag says. F 2nd ones have to stop.
def cuts(main_text, ctx):
    return hook_rows("cut", "edit-motion-stop")

from pjdios.common import hook_rows


# JP select screen only. A one- or two-digit percentage in hundredths
# needs leading zeroes before the number, with a separate slot for the point.
def cuts(main_text, ctx):
    return hook_rows("cut", "achievement-display")

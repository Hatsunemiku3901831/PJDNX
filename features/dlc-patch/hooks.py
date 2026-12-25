from pjdios.common import hook_rows


# The game searches dlc_patch only for owners of one DLC. The imported layers live there for everyone.
def cuts(main_text, ctx):
    return hook_rows("cut", "dlc-patch")

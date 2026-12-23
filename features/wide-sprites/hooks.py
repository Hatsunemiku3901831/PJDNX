from pjdios.common import hook_rows


# Large EDAN products only. Keep the texture/cache tag in bits 28..31.
# Shift the set field down by one bit, including the reverse lookup and cache key.
def cuts(main_text, ctx):
    return hook_rows("cut", "wide-sprites")

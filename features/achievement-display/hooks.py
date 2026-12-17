from hashlib import sha256

from pjdios.common import require

# JP 1.0.8 select screen only. A one- or two-digit percentage in hundredths
# needs leading zeroes before the number, with a separate slot for the point.
DISPLAY = (
    (0x87795C, "08011a0b", "4803084b", "achievement: end at the true number of digits"),
    (0x8779D0, "e80b40f93f0308eb62000054", "3f0b00710897981a6800f836",
     "achievement: account for the decimal point and pad only negative indices"),
)


def cuts(main_text, ctx):
    require(sha256(main_text[0x877908:0x877B50]).hexdigest() ==
            "edc317574c050ae0a7f195423c1736e031835940fd45e5c62d07241f4bdc273c",
            "unexpected JP achievement formatter")
    return DISPLAY

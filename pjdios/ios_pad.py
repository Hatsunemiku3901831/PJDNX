"""Version shared by the fixed EDAN iOS host and project generator."""

from .common import VERSION

BUILD_NUMBER = VERSION.replace(".", "") + ".5"

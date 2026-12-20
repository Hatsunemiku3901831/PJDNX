"""Lossless validation and sprite decoding for classic RGBA8/DXT1/DXT5 TXP assets.

No texture re-encoding: the validated archive remains byte-for-byte unchanged.
"""

from . import modkit
from .cover import _unpack


def inspect_farc(data: bytes) -> dict:
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        return modkit.call("art-variants-inspect-farc", dict(dataPath=str(tmp / "data")))


def decode_sprite(data: bytes, name: str) -> tuple[int, int, bytes]:
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        result = modkit.call("art-variants-decode-sprite", dict(
            dataPath=str(tmp / "data"), name=name, out=str(tmp / "out")))
        return result["width"], result["height"], (tmp / "out").read_bytes()

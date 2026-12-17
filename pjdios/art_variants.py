"""Lossless validation and sprite decoding for classic RGBA8/DXT1/DXT5 TXP assets.

No texture re-encoding: the validated archive remains byte-for-byte unchanged.
"""

import hashlib
import math
import struct

from .cover import _unpack


def _need(ok, message):
    if not ok:
        raise ValueError(message)


def _u32(b, offset):
    _need(0 <= offset <= len(b) - 4, "out-of-bounds integer")
    return struct.unpack_from("<I", b, offset)[0]


def _name(b, offset):
    _need(0 <= offset < len(b), "invalid string offset")
    end = b.find(b"\0", offset)
    _need(end >= 0, "unterminated name")
    return b[offset:end].decode("ascii")


def _parse(data):
    member, b = _unpack(data)
    _need(len(b) >= 32, "short sprite set")
    magic, txp, nt, ns, rect, tn, sn, modes = struct.unpack_from("<8I", b)
    _need(magic == 0 and 0 < nt <= 255 and 0 < ns <= 65535, "unsupported sprite header")
    _need(
        txp + 12 + 4 * nt <= len(b) and b[txp : txp + 4] == b"TXP\x03" and _u32(b, txp + 4) == nt,
        "bad TXP directory",
    )
    _need(
        rect + 40 * ns <= len(b)
        and modes + 8 * ns <= len(b)
        and tn + 4 * nt <= len(b)
        and sn + 4 * ns <= len(b),
        "sprite table out of bounds",
    )
    offsets = [_u32(b, txp + 12 + 4 * i) for i in range(nt)]
    _need(offsets == sorted(set(offsets)) and offsets[0] >= 12 + nt * 4, "invalid texture offsets")
    textures = []
    for i, offset in enumerate(offsets):
        start = txp + offset
        end = txp + offsets[i + 1] if i + 1 < nt else len(b)
        _need(start + 12 <= end <= len(b), "texture out of bounds")
        sig, count, flags = struct.unpack_from("<III", b, start)
        _need(
            sig in (0x04505854, 0x05505854) and 0 < count <= 32 and start + 12 + 4 * count <= end,
            "unsupported texture header",
        )
        level_offsets = [_u32(b, start + 12 + 4 * j) for j in range(count)]
        _need(
            level_offsets == sorted(set(level_offsets)) and level_offsets[0] >= 12 + 4 * count,
            "invalid mip offsets",
        )
        levels = []
        for j, rel in enumerate(level_offsets):
            pos = start + rel
            limit = start + level_offsets[j + 1] if j + 1 < count else end
            _need(pos + 24 <= limit, "truncated mip")
            magic, w, h, fmt, mip, size = struct.unpack_from("<6I", b, pos)
            _need(
                magic == 0x02505854 and fmt in (2, 6, 9) and 0 < w <= 16384 and 0 < h <= 16384,
                "unsupported mip format",
            )
            # Some X Pack logos are raw RGBA8, despite a BC5COMP texture name.
            expected = (
                w * h * 4 if fmt == 2 else ((w + 3) // 4) * ((h + 3) // 4) * (8 if fmt == 6 else 16)
            )
            _need(size == expected and pos + 24 + size <= limit, "invalid mip size")
            if levels:
                prev = levels[-1]
                _need(
                    (w, h) == (max(1, prev["width"] // 2), max(1, prev["height"] // 2))
                    and fmt == prev["format"],
                    "inconsistent mip chain",
                )
            pixels = b[pos + 24 : pos + 24 + size]
            levels.append(
                {
                    "width": w,
                    "height": h,
                    "format": fmt,
                    "mip_field": mip,
                    "bytes": size,
                    "sha256": hashlib.sha256(pixels).hexdigest(),
                    "data_offset": pos + 24,
                }
            )
        textures.append({"name": _name(b, _u32(b, tn + 4 * i)), "flags": flags, "levels": levels})
    sprites = []
    for i in range(ns):
        name = _name(b, _u32(b, sn + 4 * i))
        tex, unused, u0, v0, u1, v1, x, y, w, h = struct.unpack_from("<II8f", b, rect + 40 * i)
        _need(
            tex < nt
            and all(math.isfinite(v) for v in (u0, v0, u1, v1, x, y, w, h))
            and all(v.is_integer() for v in (x, y, w, h)),
            "invalid sprite",
        )
        tw = textures[tex]["levels"][0]["width"]
        th = textures[tex]["levels"][0]["height"]
        _need(
            x >= 0 and y >= 0 and w > 0 and h > 0 and x + w <= tw and y + h <= th,
            "sprite outside texture",
        )
        uv_matches = all(
            abs(a - c) < 1e-5
            for a, c in zip((u0, v0, u1, v1), (x / tw, y / th, (x + w) / tw, (y + h) / th))
        )
        sprites.append(
            {
                "name": name,
                "texture": tex,
                "rect": [int(x), int(y), int(w), int(h)],
                "uv": [u0, v0, u1, v1],
                "uv_matches_rect": uv_matches,
                "mode_hex": b[modes + 8 * i : modes + 8 * i + 8].hex(),
            }
        )
    _need(len({s["name"] for s in sprites}) == len(sprites), "duplicate sprite names")
    return member, b, textures, sprites


def inspect_farc(data: bytes) -> dict:
    member, b, textures, sprites = _parse(data)
    return {
        "archive_sha256": hashlib.sha256(data).hexdigest(),
        "member": member,
        "member_sha256": hashlib.sha256(b).hexdigest(),
        "textures": textures,
        "sprites": sprites,
        "archive_unchanged": True,
    }


def decode_sprite(data: bytes, name: str) -> tuple[int, int, bytes]:
    """Return top-down RGBA pixels; format 6 is opaque DXT1; alpha DXT1 is rejected."""
    import texture2ddecoder
    from PIL import Image

    _, b, textures, sprites = _parse(data)
    found = [s for s in sprites if s["name"] == name]
    _need(len(found) == 1, "sprite not found or ambiguous")
    sprite = found[0]
    _need(sprite["uv_matches_rect"], "sprite UV disagrees with rectangle; manual review required")
    level = textures[sprite["texture"]]["levels"][0]
    w, h, fmt = level["width"], level["height"], level["format"]
    blob = b[level["data_offset"] : level["data_offset"] + level["bytes"]]
    if fmt == 2:
        image = Image.frombytes("RGBA", (w, h), blob)
    else:
        decode = texture2ddecoder.decode_bc1 if fmt == 6 else texture2ddecoder.decode_bc3
        image = Image.frombytes("RGBA", (w, h), decode(blob, w, h), "raw", "BGRA")
    image = image.transpose(Image.Transpose.FLIP_TOP_BOTTOM)
    if fmt == 6:
        image.putalpha(255)
    x, y, sw, sh = sprite["rect"]
    image = image.crop((x, y, x + sw, y + sh))
    return sw, sh, image.tobytes()

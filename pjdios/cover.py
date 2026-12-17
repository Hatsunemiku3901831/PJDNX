"""Experimental offline sprite database and shared thumbnail merge."""

import hashlib
import struct
import zlib
from pathlib import Path

from .common import JP, farc_gzip, require

DB_SHA = "5f6c93dc6746e92dae70365e82523c95da4e8f52513ff0e7dd4c6c2f5e67a4a3"
TMB_SHA = "696f5bb3a5d0d919bb866bfb98e5acd794900f0f890cdcda4cbc313cff58c73f"
# Bits 16..27 of each reference hold the set index. Bit 28 selects a texture.
SET_CAPACITY = 1 << 12
WIDE_CAPACITY = 1 << 13
TEXTURE = 1 << 28
TILES_PER_PAGE = 225
JP_ATLAS = (4, 258)
EDAN_ATLAS = (5, 402)
JP_SETS = 3926
EDAN_SETS = 4074


def wide_sprites(additional, *, from_jp=False):
    return (JP_SETS if from_jp else EDAN_SETS) + additional > SET_CAPACITY


def _wide_rows(rows):
    """Move the group down one bit without changing the high cache/type tag."""
    converted = []
    for number, name, info in rows:
        local = info & 0xffff
        require(local < 0x8000, f"{name} 的组内序号 {local} 超出扩展格式容量")
        group = (info >> 16) & 0xfff
        converted.append((number, name, (info & TEXTURE) | group << 15 | local))
    return converted


def _hash(b):
    return hashlib.sha256(b).hexdigest()


def _str(b, o):
    require(0 <= o < len(b), "string offset outside DB")
    end = b.find(b"\0", o)
    require(end >= 0, "unterminated string")
    return b[o:end].decode("ascii")


def _db(b, *, wide=False):
    require(len(b) >= 16, "short sprite DB")
    ns, so, n, io = struct.unpack_from("<4I", b)
    capacity = WIDE_CAPACITY if wide else SET_CAPACITY
    require(
        0 < ns <= capacity and n <= 1000000 and so + ns * 16 <= len(b) and io + n * 12 <= len(b),
        "invalid DB tables",
    )
    sets = []
    for i in range(ns):
        id, no, fo, idx = struct.unpack_from("<4I", b, so + 16 * i)
        require(idx == i, "unsupported set index")
        sets.append((id, _str(b, no), _str(b, fo), idx))
    rows = []
    for i in range(n):
        id, no, info = struct.unpack_from("<3I", b, io + 12 * i)
        index = (info >> (15 if wide else 16)) & (capacity - 1)
        require(index < ns and not (info & 0xE0000000), "invalid sprite set reference")
        rows.append((id, _str(b, no), info))
    require(len({x[0] for x in sets}) == len(sets), "duplicate set ID")
    require(len({x[1] for x in sets}) == len(sets), "duplicate set name")
    require(len({x[0] for x in rows}) == len(rows), "duplicate sprite ID")
    require(len({x[1] for x in rows}) == len(rows), "duplicate sprite name")
    return sets, rows


def _serialize(sets, rows):
    so = 16
    io = so + 16 * len(sets)
    end = io + 12 * len(rows)
    b = bytearray(end)
    pool = {}

    def string(s):
        if s not in pool:
            pool[s] = len(b)
            b.extend(s.encode("ascii") + b"\0")
        return pool[s]

    struct.pack_into("<4I", b, 0, len(sets), so, len(rows), io)
    for i, (id, n, f, index) in enumerate(sets):
        struct.pack_into("<4I", b, so + i * 16, id, string(n), string(f), index)
    for i, (id, n, info) in enumerate(rows):
        struct.pack_into("<3I", b, io + i * 12, id, string(n), info)
    return bytes(b)


def _unpack(b):
    require(len(b) >= 24 and b[:4] == b"FArC", "expected plain FArC")
    size, alignment = struct.unpack_from(">II", b, 4)
    end = b.find(b"\0", 12)
    require(end >= 12 and end + 13 == size + 8 <= len(b), "unsupported FArC directory")
    off, packed, plain = struct.unpack_from(">III", b, end + 1)
    require(off >= end + 13 and off + packed <= len(b), "bad FArC member bounds")
    require(0 < plain <= 128 * 1024 * 1024, "unsupported FArC member")
    stream = zlib.decompressobj(31)
    try:
        raw = stream.decompress(b[off : off + packed], plain + 1)
    except zlib.error as error:
        raise ValueError("invalid FArC gzip stream") from error
    require(
        stream.eof and not stream.unused_data and not stream.unconsumed_tail,
        "incomplete or extra FArC member",
    )
    require(len(raw) == plain, "FArC size mismatch")
    return b[12:end].decode("ascii"), raw


def _pack(name, raw):
    member = name.encode("ascii") + b"\0"
    compressed = farc_gzip(raw)
    offset = 12 + len(member) + 12
    return (
        b"FArC"
        + struct.pack(">II", offset - 8, 1)
        + member
        + struct.pack(">III", offset, len(compressed), len(raw))
        + compressed
    )


def _sprite_names(archive):
    from .art_variants import inspect_farc

    info = inspect_farc(archive)
    textures = [r["name"] for r in info["textures"]]
    sprites = [r["name"] for r in info["sprites"]]
    if textures in (["Texture #0", "Texture #1"], ["", "Texture #1"], ["", ""]):
        require([t["levels"][0]["format"] for t in info["textures"]] == [9, 9]
                and [s["texture"] for s in info["sprites"]] == [0, 0, 1],
                "unexpected PC cover texture order")
        # Give both PC texture slots unique database names even when the labels are empty.
        textures = ["MERGE_D5COMP_0", "MERGE_D5COMP_1"]
    elif textures == ["MERGE_BC5COMP_0", "MERGE_D5COMP_0"]:
        require(
            [t["levels"][0]["format"] for t in info["textures"]] == [2, 6]
            and [s["texture"] for s in info["sprites"]] == [1, 1, 0],
            "unexpected X cover texture order",
        )
    else:
        require(
            textures == ["MERGE_D5COMP_0", "MERGE_D5COMP_1"] and len(sprites) == 3,
            "unsupported cover layout",
        )
    suffix = sprites[0].removeprefix("SONG_BG")
    require(
        len(suffix) in (3, 4) and suffix.isdecimal() and sprites == ["SONG_" + k + suffix for k in ("BG", "JK", "LOGO")],
        "unsupported cover sprite order",
    )
    return textures, sprites


def _atlas(b):
    require(len(b) >= 32, "short atlas")
    magic, txp, nt, ns, rect, tn, sn, mode = struct.unpack_from("<8I", b)
    require(
        magic == 0
        and 0 < nt <= 255
        and ns <= 65535
        and rect + ns * 40 <= len(b)
        and tn + nt * 4 <= len(b)
        and sn + ns * 4 <= len(b)
        and mode + ns * 8 <= len(b),
        "invalid atlas tables",
    )
    require(
        b[txp : txp + 4] == b"TXP\x03"
        and txp + 12 + nt * 4 <= len(b)
        and struct.unpack_from("<I", b, txp + 4)[0] == nt,
        "invalid atlas TXP",
    )
    offsets = [struct.unpack_from("<I", b, txp + 12 + i * 4)[0] for i in range(nt)]
    require(
        offsets == sorted(set(offsets)) and offsets[0] >= 12 + 4 * nt, "invalid atlas texture offsets"
    )
    blocks = []
    for i, off in enumerate(offsets):
        start = txp + off
        end = txp + offsets[i + 1] if i + 1 < nt else len(b)
        require(start + 16 <= end <= len(b), "invalid texture block")
        require(struct.unpack_from("<I", b, start)[0] in (0x04505854, 0x05505854), "unsupported texture")
        levels = struct.unpack_from("<I", b, start + 4)[0]
        require(0 < levels <= 32 and start + 12 + levels * 4 <= end, "invalid mip table")
        for j in range(levels):
            lev = start + struct.unpack_from("<I", b, start + 12 + 4 * j)[0]
            require(lev + 24 <= end, "bad mip offset")
            sig, w, h, fmt, _, size = struct.unpack_from("<6I", b, lev)
            require(
                sig == 0x02505854 and fmt in (2, 9) and w > 0 and h > 0 and lev + 24 + size <= end,
                "unsupported mip",
            )
        blocks.append(b[start:end])

    def strings(off, n):
        return [_str(b, struct.unpack_from("<I", b, off + 4 * i)[0]) for i in range(n)]

    return {
        "b": b,
        "nt": nt,
        "ns": ns,
        "rect": rect,
        "tn": tn,
        "sn": sn,
        "mode": mode,
        "txp": txp,
        "blocks": blocks,
        "textures": strings(tn, nt),
        "sprites": strings(sn, ns),
    }


def _crop_dxt5(block, rect):
    import math

    magic, levels, info, leveloff = struct.unpack_from("<4I", block)
    require(magic in (0x04505854, 0x05505854) and levels >= 1, "invalid source texture")
    sig, tw, th, fmt, res, size = struct.unpack_from("<6I", block, leveloff)
    step = 4 if fmt == 9 else 1
    require(
        sig == 0x02505854 and fmt in (2, 9) and tw % 4 == 0 and th % 4 == 0
        and size == tw * th * 4 // step, "unsupported thumbnail source",
    )
    tex, unknown, u0, v0, u1, v1, x, y, w, h = struct.unpack("<II8f", rect)
    require(
        all(math.isfinite(z) and z.is_integer() for z in (x, y, w, h)), "noninteger thumbnail bounds"
    )
    x, y, w, h = map(int, (x, y, w, h))
    require(
        x >= 2 and y >= 2 and w > 0 and h > 0 and x + w + 2 <= tw and y + h + 2 <= th,
        "missing thumbnail padding",
    )
    left = ((x - 2) // 4) * 4
    right = ((x + w + 2 + 3) // 4) * 4
    top = ((y - 2) // 4) * 4
    bottom = ((y + h + 2 + 3) // 4) * 4
    require(
        right <= tw and bottom <= th and left % 4 == 0 and (th - bottom) % 4 == 0, "invalid block crop"
    )
    nw, nh = right - left, bottom - top
    src = block[leveloff + 24 : leveloff + 24 + size]
    require(len(src) == size, "truncated thumbnail texture")
    result = bytearray()
    # One BC3 block row and one RGBA scanline each use four bytes per column.
    for row in range((th - bottom) // step, (th - top) // step):
        begin = (row * tw + left) * 4
        result.extend(src[begin : begin + nw * 4])
    require(len(result) == nw * nh * 4 // step, "invalid cropped thumbnail")
    header = struct.pack("<4I", 0x04505854, 1, 0x01010101, 16) + struct.pack(
        "<6I", 0x02505854, nw, nh, fmt, res, len(result)
    )
    nx, ny = x - left, y - top
    transformed = struct.pack(
        "<II8f", tex, unknown, nx / nw, ny / nh, (nx + w) / nw, (ny + h) / nh, nx, ny, w, h
    )
    return header + result, transformed


def _sheet(tiles, texture):
    """Each page uses one format. Keep the original blocks or RGBA pixels."""
    require(0 < len(tiles) <= TILES_PER_PAGE, "shared atlas capacity")
    width, height = next(
        (w, h)
        for w, h in ((512, 128), (512, 256), (512, 512), (2048, 1024))
        if (w // 132) * (h // 68) >= len(tiles)
    )
    fmt = struct.unpack_from("<I", tiles[0][0], 28)[0]
    step = 4 if fmt == 9 else 1
    pixels = bytearray(width * height * 4 // step)
    rectangles = []
    for i, (block, rect) in enumerate(tiles):
        _, unknown, _, _, _, _, x, y, w, h = struct.unpack("<II8f", rect)
        tw, th = struct.unpack_from("<II", block, 20)
        require(
            (tw, th, x, y, w, h) == (132, 68, 2, 2, 128, 64) and len(block) == 40 + tw * th * 4 // step,
            "unexpected thumbnail size or padding",
        )
        left, top = i % (width // tw) * tw, i // (width // tw) * th
        # BC3 rows are bottom-up. Coordinates in the sprite table start at top left.
        for j in range(th // step):
            off = ((height - top - th) // step + j) * width * 4 + left * 4
            start = 40 + j * tw * 4
            pixels[off : off + tw * 4] = block[start : start + tw * 4]
        x += left
        y += top
        rectangles.append(
            struct.pack(
                "<II8f",
                texture,
                unknown,
                x / width,
                y / height,
                (x + w) / width,
                (y + h) / height,
                x,
                y,
                w,
                h,
            )
        )
    return struct.pack(
        "<10I", 0x04505854, 1, 0x01010101, 16, 0x02505854, width, height, fmt, 0, len(pixels)
    ) + pixels, rectangles


def _merge_thumbnail(base, additions, expected_shape=JP_ATLAS):
    jp = _atlas(base)
    require(
        (jp["nt"], jp["ns"]) == expected_shape
        and jp["textures"] == [f"MERGE_D5COMP_{i}" for i in range(jp["nt"])],
        f"spr_sel_pvtmb.bin 母版图集不符，应为 {expected_shape[0]} 页、{expected_shape[1]} 张小图",
    )
    # Retain original name offsets, not a second unreachable copy of the texture payload.
    out = bytearray(base[: jp["txp"]])
    tiles = []
    new_mode = []
    new_names = []
    blocks = jp["blocks"][:]
    tables = {}
    for source, target, data in additions:
        if id(data) not in tables:
            tables[id(data)] = _atlas(data)
        pc = tables[id(data)]
        key = f"{source:03d}"
        require(pc["sprites"].count(key) == 1, "source thumbnail missing or ambiguous")
        idx = pc["sprites"].index(key)
        rect = bytearray(data[pc["rect"] + 40 * idx : pc["rect"] + 40 * (idx + 1)])
        tex = struct.unpack_from("<I", rect)[0]
        require(tex < pc["nt"], "thumbnail texture index invalid")
        require(
            f"{target:03d}" not in jp["sprites"] and f"{target:03d}" not in new_names,
            "target thumbnail exists",
        )
        tiles.append(_crop_dxt5(pc["blocks"][tex], bytes(rect)))
        new_mode.append(data[pc["mode"] + 8 * idx : pc["mode"] + 8 * (idx + 1)])
        new_names.append(f"{target:03d}")
    formats = {}
    for i, (block, _) in enumerate(tiles):
        formats.setdefault(struct.unpack_from("<I", block, 28)[0], []).append(i)
    new_rect = [None] * len(tiles)
    for indices in formats.values():
        for start in range(0, len(indices), TILES_PER_PAGE):
            ids = indices[start:start + TILES_PER_PAGE]
            page, rects = _sheet([tiles[i] for i in ids], len(blocks))
            blocks.append(page)
            for idx, rectangle in zip(ids, rects, strict=True):
                new_rect[idx] = rectangle

    def align():
        while len(out) % 4:
            out.append(0)

    def add(b):
        align()
        pos = len(out)
        out.extend(b)
        return pos

    nameoffs = [add(n.encode() + b"\0") for n in new_names]
    texoffs = [add(f"MERGE_D5COMP_{i}".encode() + b"\0") for i in range(jp["nt"], len(blocks))]
    rect = add(base[jp["rect"] : jp["rect"] + 40 * jp["ns"]] + b"".join(new_rect))
    mode = add(base[jp["mode"] : jp["mode"] + 8 * jp["ns"]] + b"".join(new_mode))
    names = add(
        base[jp["sn"] : jp["sn"] + 4 * jp["ns"]] + b"".join(struct.pack("<I", x) for x in nameoffs)
    )
    textures = add(
        base[jp["tn"] : jp["tn"] + 4 * jp["nt"]] + b"".join(struct.pack("<I", x) for x in texoffs)
    )
    align()
    txp = len(out)
    out.extend(b"TXP\x03" + struct.pack("<II", len(blocks), 0x01010100 | len(blocks)))
    table = len(out)
    out.extend(b"\0" * (4 * len(blocks)))
    for i, block in enumerate(blocks):
        align()
        struct.pack_into("<I", out, table + 4 * i, len(out) - txp)
        out.extend(block)
    struct.pack_into(
        "<8I", out, 0, 0, txp, len(blocks), jp["ns"] + len(additions), rect, textures, names, mode
    )
    result = bytes(out)
    rebuilt = _atlas(result)
    require(rebuilt["blocks"][: jp["nt"]] == jp["blocks"], "JP texture blocks changed")
    require(
        result[rect : rect + 40 * jp["ns"]] == base[jp["rect"] : jp["rect"] + 40 * jp["ns"]]
        and result[mode : mode + 8 * jp["ns"]] == base[jp["mode"] : jp["mode"] + 8 * jp["ns"]]
        and rebuilt["sprites"][: jp["ns"]] == jp["sprites"],
        "JP thumbnail attributes changed",
    )
    require(
        rebuilt["blocks"][jp["nt"] :] == blocks[jp["nt"] :]
        and rebuilt["sprites"][jp["ns"] :] == new_names,
        "new thumbnail data differs",
    )
    return result, jp["nt"], jp["ns"]


def jp_atlas():
    raw = (JP / "spr_sel_pvtmb.bin").read_bytes()
    require(_hash(raw) == TMB_SHA, "JP decoded shared atlas hash differs")
    return raw


def merge_art(romfs: Path, art: list[tuple[int, int, bytes, bytes]], *, wide=False, sprite_db=None) -> dict[str, bytes]:
    raw = (Path(romfs) / "rom_switch/rom/2d/spr_db.bin").read_bytes()
    require(_hash(raw) == DB_SHA, "JP sprite DB hash differs")
    thumb = jp_atlas()
    return _append_art(*_db(raw if sprite_db is None else sprite_db), thumb, art, JP_ATLAS, wide=wide)


def art_limits(romfs: Path, *, from_jp=False) -> tuple[set[int], int]:
    """Return reserved PV numbers and total room in the compatible EDAN reader."""
    sets, rows = _db((romfs / "rom_switch/rom/2d/spr_db.bin").read_bytes())
    require(len(sets) == (JP_SETS if from_jp else EDAN_SETS), "基础精灵组数有变化")
    reserved = set()
    for records, prefix in ((sets, "SPR_SEL_PV"), (rows, "SPR_SEL_PVTMB_")):
        for record in records:
            name = record[1]
            label = name[len(prefix):]
            if name.startswith(prefix) and label.isdecimal():
                reserved.add(int(label))
    return reserved, WIDE_CAPACITY - len(sets)


def extend_art(romfs: Path, art: list[tuple[int, int, bytes, bytes]]) -> dict[str, bytes]:
    """Append covers and thumbnail pages to the verified 144-song JP ensemble."""
    root = romfs / "rom_switch/rom/2d"
    sets, rows = _db((root / "spr_db.bin").read_bytes())
    require((len(sets), len(rows)) == (EDAN_SETS, 32812), "spr_db.bin 与 EDAN 144 首衣装母版布局不符")
    member, thumb = _unpack((root / "spr_sel_pvtmb.farc").read_bytes())
    require(member == "spr_sel_pvtmb.bin", f"EDAN 母版小图成员名不符：{member}")
    return _append_art(sets, rows, thumb, art, EDAN_ATLAS, wide=wide_sprites(len(art)))


def check_extension(romfs, slots, *, wide, from_jp=False, previews=0):
    """Decode the final table exactly as the paired JP reader does."""
    root = romfs / "rom_switch/rom/2d"
    sets, rows = _db((root / "spr_db.bin").read_bytes(), wide=wide)
    atlas = _atlas(_unpack((root / "spr_sel_pvtmb.farc").read_bytes())[1])
    pages, old_count = JP_ATLAS if from_jp else EDAN_ATLAS
    base_sets = JP_SETS + previews if from_jp else EDAN_SETS
    page_count = atlas["nt"]
    require(len(sets) == base_sets + len(slots) and (page_count > pages if slots else page_count == pages)
            and atlas["sprites"][old_count:] == [f"{n:03d}" for n in slots],
            "扩展封面组、曲号或缩略图页数不符")
    shift = 15 if wide else 16
    mask = (1 << shift) - 1
    refs = {name: (info >> 28, (info & (TEXTURE - 1)) >> shift, info & mask)
            for _, name, info in rows}
    require(len(set(refs.values())) == len(rows), "扩展表内存在重叠索引")
    for page in range(pages, page_count):
        require(refs[f"SPRTEX_SEL_PVTMB_MERGE_D5COMP_{page}"] == (1, 3915, page),
                f"缩略图第 {page+1} 页纹理引用不符")
    for i, slot in enumerate(slots):
        group = base_sets + i
        label = f"{slot:03d}"
        name = "SPR_SEL_PV" + label
        require(sets[group][1] == name and
                all(refs[f"{name}_SONG_{kind}{label}"] == (0, group, j)
                    for j, kind in enumerate(("BG", "JK", "LOGO"))), f"PV{label} 封面指向错误")
        thumb = old_count + i
        page = struct.unpack_from("<I", atlas["b"], atlas["rect"] + 40 * thumb)[0]
        require(refs[f"SPR_SEL_PVTMB_{label}"] == (0, 3915, thumb)
                and pages <= page < page_count, f"PV{label} 缩略图页号错误")
    return dict(groups=len(sets), entries=len(rows), pages=page_count, thumbnails=atlas["ns"])


def _append_art(sets, rows, thumb, art, expected_shape, *, wide=False):
    shift = 15 if wide else 16
    capacity = WIDE_CAPACITY if wide else SET_CAPACITY
    available = capacity - len(sets)
    require(art, "未指定新增封面")
    require(
        len(art) <= available,
        f"spr_db.bin 的组索引最多容纳 {capacity} 组，已用 {len(sets)} 组，"
        f"还可新增 {available} 首，本批需要 {len(art)} 首",
    )
    if wide:
        rows = _wide_rows(rows)
    oldsets = sets[:]
    oldrows = rows[:]
    require(len(sets) > 3915 and sets[3915][1] == "SPR_SEL_PVTMB", "shared atlas index differs")
    setid = max(x[0] for x in sets) + 1
    rowid = max(x[0] for x in rows) + 1
    output = {}
    seen = set()
    thumbs = []
    shared = {}
    for source, target, archive, source_thumb in art:
        require(
            isinstance(source, int)
            and isinstance(target, int)
            and 0 <= source <= 9999
            and 0 <= target <= 9999
            and target not in seen,
            "invalid or duplicate PV",
        )
        seen.add(target)
        label = f"{target:03d}"
        src = f"{source:03d}"
        name, payload = _unpack(archive)
        thumb_hash = _hash(source_thumb)
        if thumb_hash not in shared:
            shared[thumb_hash] = _unpack(source_thumb)
        tname, tdata = shared[thumb_hash]
        require(tname == "spr_sel_pvtmb.bin", "unexpected PC thumbnail member")
        thumbs.append((source, target, tdata))
        require(name == f"spr_sel_pv{src}.bin", "source archive member mismatch")
        textures, sprites = _sprite_names(archive)
        setname = f"SPR_SEL_PV{label}"
        filename = f"spr_sel_pv{label}.bin"
        require(all(s[1] != setname and s[2] != filename for s in sets), "target sprite set exists")
        index = len(sets)
        sets.append((setid, setname, filename, index))
        setid += 1
        for i, n in enumerate(textures):
            rows.append((rowid, f"SPRTEX_SEL_PV{label}_{n}", TEXTURE | (index << shift) | i))
            rowid += 1
        for i, n in enumerate(sprites):
            kind = n[5:].rstrip("0123456789")
            rows.append((rowid, f"SPR_SEL_PV{label}_SONG_{kind}{label}", (index << shift) | i))
            rowid += 1
        output[f"rom_switch/rom/2d/spr_sel_pv{label}.farc"] = _pack(filename, payload)
    atlas, oldtextures, oldsprites = _merge_thumbnail(thumb, thumbs, expected_shape)
    for page in range(oldtextures, struct.unpack_from("<I", atlas, 8)[0]):
        rows.append((rowid, f"SPRTEX_SEL_PVTMB_MERGE_D5COMP_{page}", TEXTURE | (3915 << shift) | page))
        rowid += 1
    for i, (_, target, _) in enumerate(thumbs):
        label = f"{target:03d}"
        rows.append((rowid, f"SPR_SEL_PVTMB_{label}", (3915 << shift) | (oldsprites + i)))
        rowid += 1
    output["rom_switch/rom/2d/spr_sel_pvtmb.farc"] = _pack("spr_sel_pvtmb.bin", atlas)
    encoded = _serialize(sets, rows)
    reread = _db(encoded, wide=wide)
    if wide:
        require(len({r[2] for r in reread[1]}) == len(rows), "扩展精灵和纹理索引重复")
    require(
        reread[0][: len(oldsets)] == oldsets and reread[1][: len(oldrows)] == oldrows,
        "original records changed",
    )
    require(reread == (sets, rows), "sprite DB roundtrip differs")
    output["rom_switch/rom/2d/spr_db.bin"] = encoded
    return output

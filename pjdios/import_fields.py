"""Reviewed DML metadata repairs for the static-cover importer."""

from .common import digest, require
from .eden import checked_file
from .songs.catalog import _parse, extract_song

DINGZHEN = "b9ad793e6f4b81bea7b8f09588c1d26e135311c9d309dc1828a8e806d04dd18a"
DOATZ = "b5bcb7c13741d148432950664a8bd036f4abccafd10b5cd333d0f1c0d4d20789"
SHIKIURA = "6a503b892d0fd4a89d1ccc9e7011630d3eef00aae83202f4eea6ea375036701d"
BLANKS = {(DINGZHEN, 7867): (63,), (DINGZHEN, 7870): (49,), (DOATZ, 3310): (62, 63, 64, 65)}
# The missing lyric references and absence of AET cues are properties of these charts.
CHARTS = {
    (DINGZHEN, 7867): "d23905c995bbf93cdc026db9d082492b129a69783254ec35173c393ea08e171a",
    (DINGZHEN, 7870): "0174e3eb724c3f40d05ea1babdb7d29a9e6965af14a7d5f9d75edd86d6ba12fa",
    (DOATZ, 3310): "dadd3d4c89cf7f7a5de460a6560f0711137658b326bda6261c70809db11973ae",
    (DOATZ, 3355): "ef97701f89daa71e52c7a5e1ffa4b62c11b6fdd1895f262ea18e52e9fceae498",
}


def import_song(item, resolve, bindings):
    """Return canonical PV data, fields, physical source files and the repair ledger."""
    data, names, changes = _reviewed_fields(item)
    part, refs = extract_song(data, item.pv, item.pv, source=item.pid, bindings=bindings)
    song = _parse(part, item.pid)[0][item.pv]
    files = {dst: resolve(item.roots, names.get(dst, src)) for src, dst in refs.items()
             if dst != song["movie_file_name"]}
    identity = (item.source_hash, item.pv)
    if identity in CHARTS:
        chart = files[song["difficulty.extreme.0.script_file_name"]]
        require(digest(chart) == CHARTS[identity], f"{item.pid}: 歌词或场景对应的谱面版本已变更")
    if identity == (DOATZ, 3339):
        track = song["another_song.1.song_file_name"]
        if track.endswith("_shikiura.ogg"):
            require(digest(files[track]) == SHIKIURA, f"{item.pid}: 未核验的式浦。另唱文件")
    art = "rom/2D" if item.source_hash == DOATZ else "rom/2d"
    files["cover"] = resolve(item.roots, f"{art}/spr_sel_pv{item.pv:03d}.farc")
    files["thumbs"] = resolve(item.roots, f"{art}/spr_sel_pvtmb.farc")
    return part, song, files, changes


def _reviewed_fields(item):
    # Use the original rows, retaining repeated identical fields and their line endings.
    data, changes, names = item.fragment, [], {}
    identity = (item.source_hash, item.pv)
    prefix = f"pv_{item.pv:03d}."

    def change(key, value, reason, *, new_key=None):
        nonlocal data
        original = item.song.get(key)
        target = new_key or key
        row = b"" if value is None else f"{prefix}{target}={value}\r\n".encode()
        if original is None:
            data += row
        else:
            before = f"{prefix}{key}={original}\r\n".encode()
            require(data.count(before) == 1, f"{item.pid}: 字段与记录不符 {key}")
            data = data.replace(before, row)
        changes.append(dict(key=key, before=original, target=target, after=value, reason=reason))

    if identity == (DINGZHEN, 7867):
        lyric, motion = item.song["lyric_en.062"].split(prefix + "motion.01=")
        change("lyric_en.062", lyric, "拆开误连的英文歌词和动作声明")
        change("motion.01", motion, "还原同一行中的原动作声明")
    elif identity == (DOATZ, 3339):
        key = "another_song.1.song_file_name"
        if not any(checked_file(root, item.song[key]).is_file() for root in item.roots):
            change(key, "rom/sound/song/pv_3339_shikiura.ogg", "式浦。Self Cover 与包内 OGG 标题对应")
    elif identity == (DOATZ, 3355):
        change("disp2d.set_name", None, "无对应 AET 及谱面调用，静态封面模式不加载该场景")
    elif identity == (DOATZ, 3360):
        key = "another_song.1.song_file_name"
        source = item.song[key]
        names[source.lower()] = source
        change(key, source.lower(), "保留原件大小写读取，导出统一小写路径")
    elif identity == (DOATZ, 3365):
        # Only edition 1 exists. The table index is independent of its edition.
        for key, value in item.song.items():
            if key.startswith("difficulty.extreme.1."):
                change(key, value, "唯一的 Extra Extreme 移至首个表项，保留版次 1",
                       new_key=key.replace("extreme.1.", "extreme.0."))
        change("difficulty.extreme.length", "1", "仅有一份完整谱面声明")
    elif identity == (DOATZ, 3384):
        change("movie_file_name", "rom/movie/pv_3384.mp4", "静态背景使用本曲封面，原声明指向 PV3284")
    for index in BLANKS.get(identity, ()):
        change(f"lyric.{index:03d}", "\u200b", "谱面引用缺失歌词，按授权使用透明零宽字形留白")
    return data, names, changes

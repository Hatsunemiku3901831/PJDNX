"""Lossless base copies and strict normal-mode video-song additions."""

import re
from pathlib import Path

from ..module_ids import MAPPING
from .pvlist import append_list, list_ids, unpack_list

DATABASE = "rom_switch/rom/pv_db.txt"
FIELD = "rom_switch/rom/pv_field.txt"
LIST = "rom_ps4/rom/gm_pv_list_tbl.farc"
_RECORD = re.compile(rb"pv_([0-9]+)\.([A-Za-z0-9_.]+)=([^\0\r\n]*)(\r?\n)?")
_DIFF = r"(easy|normal|hard|extreme)"
_SCRIPT = re.compile(rf"difficulty\.{_DIFF}\.(0|[1-9][0-9]*)\.script_file_name")
_ALTERNATE = re.compile(r"another_song\.([1-9][0-9]*)\.song_file_name")
_PV_PATH = re.compile(r"pv_?(\d+)", re.I)
_SAFE_KEYS = re.compile(
    r"bpm|date|hidden_timing|high_speed_rate|sudden_timing|movie_surface|movie_pv_type"
    r"|chainslide_(?:failure|first|sub|success)_name|(?:slide|slidertouch|se)_name"
    r"|song_name(?:_(?:en2?|cn|ro|reading|reading_en|reading_ro|uwu))?|lyric(?:_(?:ro|en|cn))?\.[0-9]+"
    r"|another_song\.(?:length|\d+\.(?:name(?:_en2?|_ro|_cn)?|vocal_disp_name(?:_en2?|_ro)?|vocal_chara_num))"
    r"|songinfo(?:_en)?\.(?:[a-z_]+|ex_info\.\d+\.(?:key|val))"
    r"|sabi\.(?:play_time|start_time)|performer\.(?:num|[0-9]+\.(?:chara|pv_costume|type))"
    r"|difficulty\.attribute\.(?:original|slide)"
    rf"|difficulty\.{_DIFF}\.(?:length|(?:0|[1-9][0-9]*)\.(?:edition|level|level_sort_index|script_format|version|attribute\.(?:extra|original|slide)))"
)


def _number(value: int) -> str:
    if type(value) is not int or not 0 < value <= 0x7FFFFFFF:
        raise ValueError(f"invalid PV id {value!r}")
    return f"pv_{value:03d}"


def _parse(data: bytes, source: str, *, only=None):
    records = {}
    lines = []
    data = data.removeprefix(b"\xef\xbb\xbf")
    for n, row in enumerate(data.splitlines(keepends=True), 1):
        if not row.strip() or row.startswith(b"#"):
            continue
        if only is not None:
            prefix = re.match(rb"pv_([0-9]+)\.", row)
            if prefix and int(prefix[1]) != only:
                continue
        match = _RECORD.fullmatch(row)
        if not match:
            raise ValueError(f"{source}:{n}: malformed PV record")
        number = int(match[1])
        if match[1] != _number(number)[3:].encode():
            raise ValueError(f"{source}:{n}: noncanonical PV id {number}")
        key, value = match[2].decode(), match[3].decode("utf-8")
        song = records.setdefault(number, {})
        if key in song and song[key] != value:
            raise ValueError(f"{source}:{n}: conflicting pv_{number:03d}.{key}")
        song[key] = value
        lines.append((number, key, value, match[4] or b"", n))
    if not records:
        raise ValueError(f"{source}: empty PV fragment or missing PV {only}")
    return records, lines


def _resource(key, path, old, new, where):
    if key == "song_file_name":
        folder, suffix = "sound/song", r"\.ogg"
    elif _ALTERNATE.fullmatch(key):
        folder, suffix = "sound/song", r"_[a-z0-9_]+\.ogg"
    elif key == "movie_file_name":
        folder, suffix = "movie", r"(?:_[0-9]+)?\.(?:usm|mp4)"
    elif script := _SCRIPT.fullmatch(key):
        folder, suffix = "script", rf"_{script[1]}(?:_[a-z0-9]+)?\.dsc"
    else:
        if key == "pvbranch_success_se_name" and path == "pvchange04":
            # JP sound/pvchange.farc, property.txt entry 4.
            return None
        if re.fullmatch(r"performer\.[0-2]\.size", key) and path == "PLAY_CHARA":
            # Existing JP performer scale selector, independent of costume IDs.
            return None
        if re.fullmatch(r"motion(?:[2-6]P)?\.[0-9]+", key):
            if path not in {"CMN_POSE_DEFAULT_T", "CMN_MRA00_13_01"}:
                raise ValueError(f"{where}: unresolved motion {path}")
        elif key == "difficulty.encore.length" and path == "0":
            return None
        elif re.fullmatch(r"performer\.[0-5]\.costume", key):
            # Validate the character and its resolved JP costume together in _validate.
            return None
        elif key == "mdata.flag" and path in ("0", "1"):
            # +0x4bc0b0 reads a boolean, also set on JP base PV265/267.
            # Keep it verbatim. This never grants, creates or relabels an AOC mount.
            return None
        elif (
            key == "pre_play_script"
            and path == "1"
            and (old, new) in {("pv_827", "pv_827"), ("pv_827", "pv_849"), ("pv_849", "pv_849")}
        ):
            # The JP parser reads the presence of this key. Keep the PV827 flag.
            return None
        elif key.startswith("lyric") and _SAFE_KEYS.fullmatch(key):
            # Text values such as 'from/...' and literal line breaks are never paths.
            return None
        elif not _SAFE_KEYS.fullmatch(key) or "rom/" in path.lower() or "\\" in path:
            raise ValueError(f"{where}: unsupported field or dependency {key}={path}")
        return None
    prefix = f"rom/{folder}/{old}"
    if not re.fullmatch(re.escape(prefix) + suffix, path):
        raise ValueError(f"{where}: unresolved {key}={path}")
    return (
        f"rom/{folder}/{new}"
        + path[len(prefix) :].removesuffix(".usm")
        + (".mp4" if path.endswith(".usm") else "")
    )


def disabled_script(song, key):
    match = _SCRIPT.fullmatch(key)
    return bool(match and song.get(f"difficulty.{match[1]}.length") == "0")


def alternate_files(song):
    return [
        song[f"another_song.{i}.song_file_name"]
        for i in range(1, int(song.get("another_song.length", "0")))
    ]


def _validate(song, where):
    for k, v in song.items():
        if re.fullmatch(r"performer\.[0-5]\.costume", k):
            prefix = k.removesuffix("costume")
            actor = MAPPING.get(song.get(prefix + "chara"))
            if not actor or song.get(prefix + "pv_costume") != v or v != str(actor[1]):
                raise ValueError(f"{where}: unbound costume")
    for key in ("song_name", "song_file_name", "movie_file_name"):
        if not song.get(key, "").strip():
            raise ValueError(f"{where}: missing {key}")
    if song.get("movie_pv_type", "ONLY") != "ONLY" or song.get("movie_surface", "FRONT") != "FRONT":
        raise ValueError(f"{where}: unsupported movie type or surface")
    if any(k.startswith("another_song.") for k in song):
        length = song.get("another_song.length", "")
        if not re.fullmatch(r"[1-9][0-9]?", length):
            raise ValueError(f"{where}: invalid alternate count")
        active = {
            k.split(".")[1] for k in song if k.startswith("another_song.") and k != "another_song.length"
        }
        if active != {str(i) for i in range(int(length))}:
            raise ValueError(f"{where}: alternate index gap")
        for i in range(int(length)):
            prefix = f"another_song.{i}."
            if not song.get(prefix + "name") or (i and not song.get(prefix + "song_file_name")):
                raise ValueError(f"{where}: missing title or audio for alternate {i}")
        if len(set(alternate_files(song))) != int(length) - 1:
            raise ValueError(f"{where}: duplicate alternate audio")
    scripts = set()
    for difficulty in ("easy", "normal", "hard", "extreme"):
        prefix = f"difficulty.{difficulty}."
        size = song.get(prefix + "length", "0")
        if not re.fullmatch(r"[0-9]+", size) or int(size) > len(song):
            raise ValueError(f"{where}: invalid {prefix}length")
        indices = {
            int(k.split(".")[2]) for k in song if k.startswith(prefix) and not k.endswith(".length")
        }
        # The JP parser checks the first format before consulting length, but
        # creates no difficulty objects at length zero. Keep that metadata intact.
        if indices:
            version = song.get(prefix + "0.script_format", "")
            if not re.fullmatch(r"0x[0-9a-fA-F]{8}", version) or int(version, 16) > 0x16030121:
                raise ValueError(f"{where}: invalid {prefix}0.script_format")
        if size == "0" and indices == {0} and prefix + "length" in song:
            continue
        if indices != set(range(int(size))):
            raise ValueError(f"{where}: {prefix}length differs from chart indices")
        editions = set()
        for i in sorted(indices):
            stem = f"{prefix}{i}."
            for field, pattern in (
                ("edition", "[0-9]+"),
                ("version", "[0-9]+"),
                ("level", "PV_LV_(?:0[0-9]_[05]|10_0)"),
                ("script_format", "0x[0-9a-fA-F]{8}"),
                ("script_file_name", ".+"),
            ):
                if not re.fullmatch(pattern, song.get(stem + field, "")):
                    raise ValueError(f"{where}: invalid or missing {stem}{field}")
            edition = int(song[stem + "edition"])
            path = song[stem + "script_file_name"]
            if edition in editions or path in scripts:
                raise ValueError(f"{where}: duplicate edition or chart {stem}")
            editions.add(edition)
            scripts.add(path)
    if not scripts:
        raise ValueError(f"{where}: missing normal-mode charts")


def extract_song(
    data: bytes, original_id: int, runtime_id: int, *, source: str = "<pv_db>", bindings=None
) -> tuple[bytes, dict[str, str]]:
    """Return one fragment and logical source -> target names, without reading assets."""
    old, new = _number(original_id), _number(runtime_id)
    songs, rows = _parse(data, source, only=original_id)
    result = bytearray()
    refs = {}
    for _, key, value, eol, n in rows:
        if bindings and key in bindings:
            value = str(bindings[key]["costume"])
            songs[original_id][key] = value
        dest = _resource(key, value, old, new, f"{source}:{n} {old}.{key}")
        if dest is not None:
            if not disabled_script(songs[original_id], key):
                refs[value] = dest
            value = dest
        result.extend(f"{new}.{key}={value}".encode() + eol)
    _validate(songs[original_id], f"{source}:{old}")
    return bytes(result), refs


def reserved_ids(romfs: Path, dlc: Path) -> set[int]:
    """Conservatively reserve all visible records, legacy slots and named assets.

    The caller verifies title identity and completeness of the separate DLC mounts.
    """
    romfs = Path(romfs)
    mounts = tuple(dlc.values()) if isinstance(dlc, dict) else (Path(dlc),)
    if not all(p.is_dir() for p in mounts) or not (romfs / DATABASE).is_file() or not (romfs / FIELD).is_file():
        raise ValueError(f"missing JP database, field table or DLC root: {romfs}, {dlc}")
    reserved = list_ids(unpack_list((romfs / LIST).read_bytes()))
    for root in (romfs, *mounts):
        for path in root.rglob("*"):
            reserved.update(int(n) for n in _PV_PATH.findall(path.name))
            if path.name.lower().endswith(("pv_db.txt", "pv_db_switch.txt", "pv_field.txt")):
                raw = path.read_bytes().removeprefix(b"\xef\xbb\xbf")
                reserved.update(int(n) for n in re.findall(rb"(?m)^pv_([0-9]+)\.", raw))
    return reserved


def _extend(base, additions):
    """Interleave by byte key. Never sort, deduplicate or normalize original rows."""
    pending = []
    for data in additions:
        comments = bytearray()
        for line in data.removeprefix(b"\xef\xbb\xbf").splitlines(keepends=True):
            if not line.strip() or line.startswith(b"#"):
                comments.extend(line)
                continue
            pending.append((line.partition(b"=")[0], bytes(comments) + line))
            comments.clear()
        if comments:
            key, last = pending[-1]
            pending[-1] = key, last + comments
    pending.sort(key=lambda row: row[0])
    pending.reverse()  # pop from the end while retaining equal-key source order
    result = bytearray()
    eol = b"\r\n" if b"\r\n" in base else b"\n"

    def emit(data):
        if result and not result.endswith((b"\n", b"\r")):
            result.extend(eol)
        result.extend(data)

    for row in base.splitlines(keepends=True):
        if pending and row.startswith(b"pv_"):
            key = row.partition(b"=")[0]
            while pending and pending[-1][0] < key:
                emit(pending.pop()[1])
        emit(row)
    while pending:
        emit(pending.pop()[1])
    return bytes(result)


def merge_catalog(
    romfs: Path, dlc: Path, db_parts, field_parts=(), *, include_list=False
) -> dict[str, bytes]:
    """Build complete RomFS overrides in memory, leaving the base and DLC untouched."""
    romfs = Path(romfs)
    db_parts, field_parts = tuple(db_parts), tuple(field_parts)
    if not db_parts and not field_parts:
        return {}
    occupied = reserved_ids(romfs, dlc)
    songs, fields = {}, set()
    for index, data in enumerate(db_parts):
        source = f"db_parts[{index}]"
        records, rows = _parse(data, source)
        for number, song in records.items():
            if number > 999:
                raise ValueError(f"{source}: outside JP normal-mode enumeration {_number(number)}")
            if number in occupied or number in songs:
                raise ValueError(f"{source}: reserved or duplicate {_number(number)}")
            _validate(song, f"{source}:{_number(number)}")
            songs[number] = song
        for number, key, value, _, n in rows:
            pv = _number(number)
            dest = _resource(key, value, pv, pv, f"{source}:{n} {pv}.{key}")
            if dest is not None and dest != value:
                raise ValueError(f"{source}:{n}: unconverted {value}")
    for index, data in enumerate(field_parts):
        source = f"field_parts[{index}]"
        records, _ = _parse(data, source)
        for number, entry in records.items():
            if number not in songs or number in fields:
                raise ValueError(f"{source}: missing or duplicate song {_number(number)}")
            if entry != {"field.length": "0"}:
                raise ValueError(f"{source}: {_number(number)} unresolved stage or field dependencies")
            fields.add(number)
    result = {DATABASE: _extend((romfs / DATABASE).read_bytes(), db_parts)}
    if fields:
        result[FIELD] = _extend((romfs / FIELD).read_bytes(), field_parts)
    if include_list:
        result[LIST] = append_list((romfs / LIST).read_bytes(), songs)
    return result

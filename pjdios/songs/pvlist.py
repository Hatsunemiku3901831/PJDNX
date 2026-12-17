"""Experimental, opt-in merge of JP's single-member legacy FArC."""

import re
import struct
import zlib

from ..common import farc_gzip

_MAGIC = b"FArC" + struct.pack(">II", 31, 1) + b"gm_pv_list.bin\0"
_OFFSET = len(_MAGIC) + 12
_MAX_SIZE = 16 * 1024 * 1024
_LENGTH = b"pv_list.data_list.length="


def unpack_list(data: bytes) -> bytes:
    if not data.startswith(_MAGIC) or len(data) < _OFFSET:
        raise ValueError("gm_pv_list_tbl.farc: expected single aligned-1 FArC member gm_pv_list.bin")
    offset, size, original = struct.unpack_from(">III", data, len(_MAGIC))
    if offset != _OFFSET or offset + size != len(data) or not 0 < original <= _MAX_SIZE:
        raise ValueError("gm_pv_list_tbl.farc: inconsistent offset or size")
    stream = zlib.decompressobj(16 + zlib.MAX_WBITS)
    try:
        raw = stream.decompress(data[offset:], original + 1)
    except zlib.error as exc:
        raise ValueError(f"gm_pv_list.bin: {exc}") from exc
    if len(raw) != original or not stream.eof or stream.unused_data or stream.unconsumed_tail:
        raise ValueError("gm_pv_list.bin: truncated, oversize or trailing gzip data")
    return raw


def _pack(raw: bytes) -> bytes:
    body = farc_gzip(raw)
    result = _MAGIC + struct.pack(">III", _OFFSET, len(body), len(raw)) + body
    if unpack_list(result) != raw:
        raise ValueError("gm_pv_list.bin: repack mismatch")
    return result


def list_ids(raw: bytes) -> set[int]:
    raw.decode("utf-8")
    indices, ids, lengths = set(), set(), []
    slots = set()
    for n, row in enumerate(raw.splitlines(), 1):
        if not row or row.startswith(b"#"):
            continue
        if row.startswith(_LENGTH) and row[len(_LENGTH) :].isdigit():
            lengths.append(int(row[len(_LENGTH) :]))
            continue
        match = re.fullmatch(rb"pv_list\.(0|[1-9]\d*)\.([^=]+)=(.*)", row)
        if not match:
            raise ValueError(f"gm_pv_list.bin:{n}: unknown record")
        slot = int(match[1])
        slots.add(slot)
        if match[2] == b"id":
            if not match[3].isdigit() or slot in indices or int(match[3]) in ids:
                raise ValueError(f"gm_pv_list.bin:{n}: invalid/duplicate id or slot {slot}")
            indices.add(slot)
            ids.add(int(match[3]))
    if lengths != [len(ids)] or slots != indices or indices != set(range(len(ids))):
        raise ValueError("gm_pv_list.bin: missing, extra or non-contiguous entries")
    return ids


def _entry(slot, number, song):
    # Mirror legacy date fields for diagnostics only. Their effect on Switch
    # selection, including the 'ignore' flag, is not established.
    record = {"id": str(number), "name": song["song_name"], "ignore": "0"}
    for key, year in (("st", 2029), ("ed", 2000)):
        for part, value in (("day", 1), ("month", 1), ("year", year)):
            record[f"adv_demo_{key}_{part}"] = str(value)
    for difficulty in ("easy", "normal", "hard", "extreme", "encore"):
        prefix = f"difficulty.{difficulty}."
        count = int(song.get(prefix + "length", "0"))
        record[difficulty + ".length"] = str(max(1, count))
        for index in range(max(1, count)):
            sub = f"{difficulty}.{index}."
            for key, value in (
                ("ed_day", 1),
                ("ed_month", 1),
                ("ed_year", 2029),
                ("st_day", 1),
                ("st_month", 1),
                ("st_year", 2009),
            ):
                record[sub + key] = str(value if count else -1)
            for key, field in (("edition", "edition"), ("ver", "version")):
                record[sub + key] = song[f"difficulty.{sub}{field}"] if count else "-1"
    return [f"pv_list.{slot}.{key}={value}".encode() for key, value in sorted(record.items())]


def append_list(data: bytes, songs: dict[int, dict[str, str]]) -> bytes:
    raw = unpack_list(data)
    existing = list_ids(raw)
    if existing.intersection(songs):
        raise ValueError("gm_pv_list.bin: duplicate PV")
    additions = []
    for index, (number, song) in enumerate(sorted(songs.items()), len(existing)):
        additions.extend(_entry(index, number, song))
    additions.sort(reverse=True)
    out = bytearray()
    eol = b"\r\n" if b"\r\n" in raw else b"\n"
    found_length = False
    for line in raw.splitlines(keepends=True):
        if line.startswith(b"pv_list."):
            if found_length:
                raise ValueError("gm_pv_list.bin: length must be the last record")
            while additions and additions[-1] < line:
                out.extend(additions.pop() + eol)
            if line.startswith(_LENGTH):
                found_length = True
                line = (
                    _LENGTH
                    + str(len(existing) + len(songs)).encode()
                    + line[len(line.rstrip(b"\r\n")) :]
                )
        out.extend(line)
    if additions or list_ids(bytes(out)) != existing.union(songs):
        raise ValueError("gm_pv_list.bin: merged slot verification failed")
    return _pack(bytes(out))

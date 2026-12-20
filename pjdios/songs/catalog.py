"""Lossless base copies and strict normal-mode video-song additions."""

from pathlib import Path

from .. import modkit

DATABASE = "rom_switch/rom/pv_db.txt"
FIELD = "rom_switch/rom/pv_field.txt"
LIST = "rom_ps4/rom/gm_pv_list_tbl.farc"


def _parse(data: bytes, source: str, *, only=None):
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        result = modkit.call("catalog-parse", dict(dataPath=str(tmp / "data"), source=str(source),
                                                   only=only, eolPath=str(tmp / "eol")))
        endings = (tmp / "eol").read_bytes().split(b"\0")
    records, lines = {}, []
    for (number, key, value, n), eol in zip(result["lines"], endings):
        records.setdefault(number, {})[key] = value
        lines.append((number, key, value, eol, n))
    return records, lines


def disabled_script(song, key):
    return modkit.call("catalog-disabled-script", dict(song=song, key=key))["value"]


def alternate_files(song):
    return modkit.call("catalog-alternate-files", dict(song=song))["files"]


def _validate(song, where):
    modkit.call("catalog-validate", dict(song=song, where=str(where)))


def extract_song(
    data: bytes, original_id: int, runtime_id: int, *, source: str = "<pv_db>", bindings=None
) -> tuple[bytes, dict[str, str]]:
    """Return one fragment and logical source -> target names, without reading assets."""
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        result = modkit.call("catalog-extract-song", dict(
            dataPath=str(tmp / "data"), original_id=original_id, runtime_id=runtime_id,
            source=str(source), bindings=bindings or {}, out=str(tmp / "out")))
        return (tmp / "out").read_bytes(), result["refs"]


def _mounts(romfs, dlc):
    roots = dlc.values() if isinstance(dlc, dict) else [dlc]
    return dict(romfs=str(romfs), dlc=list(map(str, roots)), display=str(dlc))


def reserved_ids(romfs: Path, dlc: Path) -> set[int]:
    return set(modkit.call("catalog-reserved-ids", _mounts(romfs, dlc))["ids"])


def _parts(tmp, name, parts):
    paths = []
    for i, data in enumerate(parts):
        path = tmp / f"{name}-{i}"
        path.write_bytes(data)
        paths.append(str(path))
    return paths


def _extend(base, additions):
    with modkit.scratch() as tmp:
        (tmp / "base").write_bytes(base)
        modkit.call("catalog-extend", dict(basePath=str(tmp / "base"), out=str(tmp / "out"),
                                           additionsPath=_parts(tmp, "part", additions)))
        return (tmp / "out").read_bytes()


def merge_catalog(
    romfs: Path, dlc: Path, db_parts, field_parts=(), *, include_list=False
) -> dict[str, bytes]:
    """Build complete RomFS overrides in memory, leaving the base and DLC untouched."""
    with modkit.scratch() as tmp:
        result = modkit.call("catalog-merge-catalog", dict(
            **_mounts(romfs, dlc), db_partsPath=_parts(tmp, "db", db_parts),
            field_partsPath=_parts(tmp, "field", field_parts), include_list=include_list, out=str(tmp)))
        return {name: (tmp / name).read_bytes() for name in result["files"]}

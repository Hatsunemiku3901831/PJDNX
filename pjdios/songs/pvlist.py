"""Experimental, opt-in merge of JP's single-member legacy FArC."""

from .. import modkit


def unpack_list(data: bytes) -> bytes:
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        modkit.call("pvlist-unpack-list", dict(dataPath=str(tmp / "data"), out=str(tmp / "out")))
        return (tmp / "out").read_bytes()


def _pack(raw: bytes) -> bytes:
    with modkit.scratch() as tmp:
        (tmp / "raw").write_bytes(raw)
        modkit.call("pvlist-pack", dict(rawPath=str(tmp / "raw"), out=str(tmp / "out")))
        return (tmp / "out").read_bytes()


def list_ids(raw: bytes) -> set[int]:
    with modkit.scratch() as tmp:
        (tmp / "raw").write_bytes(raw)
        return set(modkit.call("pvlist-list-ids", dict(rawPath=str(tmp / "raw")))["ids"])


def append_list(data: bytes, songs: dict[int, dict[str, str]]) -> bytes:
    with modkit.scratch() as tmp:
        (tmp / "data").write_bytes(data)
        modkit.call("pvlist-append-list", dict(dataPath=str(tmp / "data"), songs=songs, out=str(tmp / "out")))
        return (tmp / "out").read_bytes()

"""Identify plaintext JP mounts without moving or modifying the source trees."""

import hashlib
from concurrent.futures import ThreadPoolExecutor

from .common import (DLC, INDEX, INDEX_HASH, JP, LOCATOR, PROFILE, TITLE, VERSION,
                     canonical, check_plain, digest, inventory, read, require, save, stage)


def scan(root, pool):
    def entry(name):
        path = root / name
        return dict(bytes=path.stat().st_size, path=name, sha256=digest(path))

    rows = list(pool.map(entry, sorted(inventory(root), key=str.lower)))
    return rows, dict(files=len(rows), bytes=sum(r["bytes"] for r in rows),
                      sha256=hashlib.sha256(canonical(rows)).hexdigest())


def identify(exefs, romfs, dlc, locks):
    roots = {}
    files = []
    remaining = [f"dlc/{key}/romfs" for key in DLC]
    with ThreadPoolExecutor(6) as pool:
        for prefix, path in [("code/updated/exefs", exefs), ("game/romfs", romfs), *((None, p) for p in dlc)]:
            rows, stamp = scan(path, pool)
            physical = str(path.resolve())
            require(physical not in roots.values(), f"重复挂载目录 {path}")
            if prefix is None:
                # Two distinct DLCs (7017, 7018) have byte-identical RomFS.
                prefix = next((k for k in remaining if locks[k] == stamp), None)
                require(prefix, f"DLC 内容未知或重复 {path}，待匹配 {remaining}")
                remaining.remove(prefix)
            else:
                require(locks[prefix] == stamp, f"{prefix} 内容不符 {path}，实测 {stamp}")
            roots[prefix] = physical
            files.extend(dict(row, path=f"{prefix}/{row['path']}") for row in rows)
    require(not remaining, f"缺少 DLC {remaining}")
    return roots, files


def rebuild(exefs, romfs, dlc):
    roots, rows = identify(exefs, romfs, dlc, read(PROFILE / "content-lock.json"))
    for role, build in builds().items():
        with (exefs / role).open("rb") as stream:
            header = stream.read(80)
        require(header[:4] == b"NSO0" and header[64:80].hex() == build, f"ExeFS build ID 不符 {role}")
    rows.sort(key=lambda r: r["path"].lower())
    main = next(r["sha256"] for r in rows if r["path"] == "code/updated/exefs/main")
    raw = canonical(dict(contentBytes=sum(r["bytes"] for r in rows), dlc=DLC, files=rows,
                         formatVersion=1, gameExecutionReady=False, gameVersion=VERSION,
                         kind="nsdiva-content", mainSha256=main, titleId=TITLE,
                         note="Identity-checked input package; game execution adapter not complete"))
    require(hashlib.sha256(raw).hexdigest() == INDEX_HASH, "JP 1.0.8 索引摘要不符")
    return roots, raw


def builds():
    row = next(s for s in (PROFILE / "game.tsv").read_text().splitlines()
               if s.startswith(f"build\tv524288\t{VERSION}\t"))
    return dict((part.split("=") for part in row.split("\t")[3:]), rtld="b3a9ec8c848106ca724f7893825e387d")


def import_inputs(exefs, romfs, dlc, atlas, control):
    from . import apple, cover

    check_plain(control)
    pieces = [(atlas, "spr_sel_pvtmb.bin", cover.TMB_SHA)]
    pieces.extend((control / name, *spec) for name, spec in apple.CONTROLS.items())
    with stage(JP) as out:
        for path, name, expected in pieces:
            check_plain(path)
            data = path.read_bytes()
            require(hashlib.sha256(data).hexdigest() == expected, f"自备件摘要不符 {path}")
            (out / name).write_bytes(data)
        roots, raw = rebuild(exefs, romfs, dlc)
        save(out / LOCATOR.name, roots)
        (out / INDEX.name).write_bytes(raw)
    print(f"JP {VERSION}，{len(roots)} 个挂载，索引 SHA-256 {INDEX_HASH}")


def restore_index(mounts):
    """A locator plus the three small assets suffices on a fresh checkout."""
    if not INDEX.exists():
        roots, raw = rebuild(mounts["code/updated/exefs"], mounts["game/romfs"],
                             [mounts[f"dlc/{key}/romfs"] for key in DLC])
        require(roots == {k: str(v) for k, v in mounts.items()}, "定位文件与挂载不符，请重新导入")
        INDEX.write_bytes(raw)

"""Inspect closed, isolated Mac test saves without exporting record payloads."""

import argparse
import json
import os
import sqlite3
import struct
from pathlib import Path

from . import binding, score_backup
from .common import WORK, read

RUN = WORK / 'mac/run'
STRIDE = 0x11f4


def inspect(folder, songs, rules):
    folder = Path(folder).resolve()
    if folder.parent != RUN.resolve() or not folder.name.startswith('boot-'):
        raise ValueError('expected an isolated boot directory')
    pid = int((folder / 'pid').read_text().strip())
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        pass
    else:
        raise ValueError('boot process may still be running')
    sys = (folder / 'save/sys.dat').read_bytes()
    pl = (folder / 'save/pl.dat').read_bytes()
    if len(sys) != 0x15264c or len(pl) != 0x2fcb8:
        raise ValueError('unexpected save sizes')
    slots = {}
    for i in range(300):
        slot = sys[4 + i * STRIDE:4 + (i + 1) * STRIDE]
        pv = struct.unpack_from('<i', slot)[0]
        if pv != -1:
            if pv < 0 or pv in slots:
                raise ValueError('invalid or duplicate native slot')
            slots[pv] = slot
    path, stamp = score_backup._check_source(folder / 'JP108-user1-records.sqlite3')
    db = score_backup._open_readonly(path)
    try:
        score_backup._inspect(db)
        rows = db.execute('SELECT song,revision,rules,mode,data FROM extension_jp108').fetchall()
    finally:
        db.close()
    score_backup._confirm_source(path, stamp)
    expected = {(key, rev, rules, 0): pv for pv, key, rev in songs}
    actual = {(song, rev, rule, mode): data for song, rev, rule, mode, data in rows}
    if len(expected) != len(songs) or actual.keys() != expected.keys():
        raise ValueError('extension identities, revisions, rules or mode differ from fixed catalog')
    extra = {expected[k]: data for k, data in actual.items()}
    if slots.keys() & extra.keys():
        raise ValueError('extension IDs present in native slots')
    return slots, extra


def report(before, after=None):
    native, extra = before
    result = {'native_initialized': len(native), 'native_empty': 300 - len(native),
              'extension_initialized': len(extra), 'fixed_catalog_exact': True,
              'native_ids': sorted(native), 'extension_ids': sorted(extra)}
    if after is not None:
        result['changes'] = {}
        for label, old, new, offset in [('native', native, after[0], 564),
                                        ('extension', extra, after[1], 560)]:
            result['changes'][label] = [
                {'pv': pv, 'before_normal_raw': struct.unpack_from('<i', old[pv], offset)[0] if pv in old else None,
                 'after_normal_raw': struct.unpack_from('<i', new[pv], offset)[0] if pv in new else None}
                for pv in sorted(old.keys() | new.keys()) if old.get(pv) != new.get(pv)
            ]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('boot', type=Path)
    parser.add_argument('after', nargs='?', type=Path)
    args = parser.parse_args()
    try:
        env = read(args.boot / 'env.json')
        _, songs, rules = binding.deployment_catalog(Path(env['DM_ROMFS_OVERLAY']).parent, env['PJD_MANIFEST'])
        first = inspect(args.boot, songs, rules)
        second = inspect(args.after, songs, rules) if args.after else None
        print(json.dumps(report(first, second), ensure_ascii=False, indent=2))
    except (ValueError, OSError, sqlite3.Error) as exc:
        parser.exit(2, f'check failed: {exc if type(exc) is ValueError else "I/O or SQLite error"}\n')


if __name__ == '__main__':
    main()

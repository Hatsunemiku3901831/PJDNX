import sqlite3
import struct
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from pjdios import mac_records, score_backup


class RecordsTest(unittest.TestCase):
    def test_closed_fixture_and_changes(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            songs = [(900 + i, f'fixture/pv-{i}', f'rev-{i}') for i in range(144)]
            for name, value in [('boot-before', 0), ('boot-after', 1234)]:
                boot = root / name
                (boot / 'save').mkdir(parents=True)
                (boot / 'pid').write_text('99999999')
                data = bytearray(0x15264c)
                for i in range(300):
                    struct.pack_into('<i', data, 4 + i * mac_records.STRIDE, -1)
                struct.pack_into('<i', data, 4, 48)
                struct.pack_into('<i', data, 4 + 564, value)
                (boot / 'save/sys.dat').write_bytes(data)
                (boot / 'save/pl.dat').write_bytes(bytes(0x2fcb8))
                db = sqlite3.connect(boot / 'JP108-user1-records.sqlite3')
                db.execute(score_backup.SCHEMA)
                for pv, key, rev in songs:
                    payload = bytearray(4592)
                    if pv == 900:
                        struct.pack_into('<i', payload, 560, value)
                    db.execute('INSERT INTO extension_jp108 VALUES(?,?,?,?,?)',
                               (key, rev, 'rules', 0, bytes(payload)))
                db.commit()
                db.close()
            with patch.object(mac_records, 'RUN', root):
                before = mac_records.inspect(root / 'boot-before', songs, 'rules')
                after = mac_records.inspect(root / 'boot-after', songs, 'rules')
                result = mac_records.report(before, after)
                self.assertEqual(result['changes']['native'][0]['after_normal_raw'], 1234)
                self.assertEqual(result['changes']['extension'][0]['after_normal_raw'], 1234)
                with self.assertRaises(ValueError):
                    mac_records.inspect(root / 'boot-before', songs, 'wrong')
                (root / 'boot-before/JP108-user1-records.sqlite3-wal').touch()
                with self.assertRaises(ValueError):
                    mac_records.inspect(root / 'boot-before', songs, 'rules')


if __name__ == '__main__':
    unittest.main()

import hashlib
import io
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from pjdios.common import digest, save
from pjdios.transfer import write_zip
from tools.verify_transfer import verify, verify_group, verify_zip


class LocalTransfer(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.member = "PJDIOS/sample/例子.txt"
        self.source = self.root / self.member
        self.source.parent.mkdir(parents=True)
        self.source.write_bytes(b"fixture")
        self.archive = self.root / "data.zip"
        self.sha = hashlib.sha256(b"fixture").hexdigest()
        self.data = write_zip(self.archive, {self.member: (self.source, self.sha)})
        save(
            self.root / "FILES.json",
            dict(format="pjd-windows-transfer/1", files=1, bytes=7, archives={"data.zip": self.data}),
        )

    def test_archive_and_extracted_verification(self):
        with redirect_stdout(io.StringIO()):
            self.assertEqual(verify_group(self.root), verify_group(self.root, self.root))
        self.source.write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            verify_group(self.root, self.root)

    def test_missing_member_and_bad_digest(self):
        with self.assertRaisesRegex(ValueError, "missing"):
            verify_zip(self.archive, {})
        with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            verify_zip(self.archive, {self.member: [7, "0" * 64]})
        with self.assertRaisesRegex(ValueError, "unexpected input hash"):
            write_zip(self.root / "other.zip", {self.member: (self.source, "0" * 64)})

    def test_reject_case_alias(self):
        files = {self.member: [7, self.sha], self.member.replace("sample", "Sample"): [7, self.sha]}
        save(
            self.root / "FILES.json",
            dict(format="pjd-windows-transfer/1", files=2, bytes=14, archives={"data.zip": files}),
        )
        with self.assertRaisesRegex(ValueError, "ambiguous"):
            verify_group(self.root)

    def test_old_product_or_missing_group_is_not_a_verified_copy(self):
        product = dict(songs=1, charts=1, gm=2, manifest="a" * 64)
        binding = dict(version="fixture")
        for group in ("Base", "Current"):
            folder = self.root / group
            folder.mkdir()
            rows = write_zip(folder / "test.zip", {"PJDIOS/" + group: (self.source, self.sha)})
            save(
                folder / "FILES.json",
                dict(
                    format="pjd-windows-transfer/1",
                    files=1,
                    bytes=7,
                    binding=binding,
                    archives={"test.zip": rows},
                    product=product,
                ),
            )
        for name in ("verify.py", "README.md"):
            (self.root / name).write_bytes(b"test")
        checked = ("verify.py", "README.md", "Base/FILES.json", "Current/FILES.json")
        summary = dict(
            product=product,
            binding=binding,
            manifest=product["manifest"],
            checks={key: digest(self.root / key) for key in checked},
        )
        with redirect_stdout(io.StringIO()):
            save(self.root / "TRANSFER.json", summary)
            verify(self.root)
            save(self.root / "TRANSFER.json", dict(summary, product=dict(product, songs=2)))
            with self.assertRaisesRegex(ValueError, "wrong product summary"):
                verify(self.root)
            del summary["checks"]["Base/FILES.json"]
            save(self.root / "TRANSFER.json", summary)
            with self.assertRaisesRegex(ValueError, "incomplete"):
                verify(self.root)

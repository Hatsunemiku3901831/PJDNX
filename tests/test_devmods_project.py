import unittest

from pjdios import apple
from pjdios.common import NX, ROOT

PROJECT = NX / "dm/ios/project.yml"
PACKAGE = ROOT / "native/modkit"
BASE = ROOT / "stage/dm/pjd/DeviceBase"
CHANGES = {
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS: "${PJD_SWIFT_FLAGS}"':
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS: "${PJD_SWIFT_FLAGS} PJD_DEVMODS"',
    "OTHER_CFLAGS: $(inherited) -mcpu=apple-m1":
        "OTHER_CFLAGS: $(inherited) -mcpu=apple-m1 -DPJD_DEVMODS=1",
    "targets:\n  DmIOS:":
        f"packages:\n  PJDModKit:\n    path: {PACKAGE}\ntargets:\n  DmIOS:",
    "      - sdk: libsqlite3.tbd":
        "      - sdk: libsqlite3.tbd\n      - package: PJDModKit",
    "      - path: Gen/main/main.c":
        f"      - path: {BASE}\n        type: folder\n        buildPhase: resources\n      - path: Gen/main/main.c",
    "      properties:":
        '      properties:\n        BGTaskSchedulerPermittedIdentifiers: ["$(PRODUCT_BUNDLE_IDENTIFIER).modimport"]',
    "        LSSupportsOpeningDocumentsInPlace: true":
        """        LSSupportsOpeningDocumentsInPlace: true
        CFBundleDocumentTypes:
          - CFBundleTypeName: MOD 压缩包
            CFBundleTypeRole: Viewer
            LSHandlerRank: Alternate
            LSItemContentTypes: [public.zip-archive, org.7-zip.7-zip-archive, com.rarlab.rar-archive]
        UTImportedTypeDeclarations:
          - UTTypeIdentifier: com.rarlab.rar-archive
            UTTypeDescription: RAR 压缩包
            UTTypeConformsTo: [public.data, public.archive]
            UTTypeTagSpecification:
              public.filename-extension: [rar]
              public.mime-type: [application/vnd.rar]""",
}


class DevmodsProjectTests(unittest.TestCase):
    def test_only_five_changes(self):
        source = PROJECT.read_text()
        text = apple.devmods_project(source, package=PACKAGE, base=BASE)
        for old, new in CHANGES.items():
            self.assertIn(new, text)
            text = text.replace(new, old, 1)
        self.assertEqual(text, source)

    def test_missing_source(self):
        source = PROJECT.read_text()
        for old in CHANGES:
            with self.subTest(old=old), self.assertRaises(ValueError):
                apple.devmods_project(source.replace(old, ""), package=PACKAGE, base=BASE)

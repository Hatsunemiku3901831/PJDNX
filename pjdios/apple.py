"""Stage JP host inputs. The legacy portable kit is separate from current iOS builds."""

from .common import GAME, ROOT, TITLE, inventory, require

IOS = "dm/ios/Sources/"


def once(src, a, b):
    require(src.count(a) == 1, f"unexpected upstream source: {a}")
    return src.replace(a, b)


def devmods_sources(*, ios):
    root = ROOT / "native/apple/devmods"
    folders = {"host": "dm/host/", "nvn": "dm/gfx/nvn/"}
    if ios:
        folders["ios"] = IOS
    return {dest + name: (root / folder / name).read_text()
            for folder, dest in folders.items() for name in sorted(inventory(root / folder))}


def devmods_project(text, *, package):
    text = once(text, 'SWIFT_ACTIVE_COMPILATION_CONDITIONS: "${PJD_SWIFT_FLAGS}"',
                'SWIFT_ACTIVE_COMPILATION_CONDITIONS: "${PJD_SWIFT_FLAGS} PJD_DEVMODS"')
    flags = "OTHER_CFLAGS: $(inherited) -mcpu=apple-m1"
    text = once(text, flags, flags + " -DPJD_DEVMODS=1")
    targets = "targets:\n  DmIOS:"
    text = once(text, targets, f"packages:\n  PJDModKit:\n    path: {package}\n" + targets)
    sqlite = "      - sdk: libsqlite3.tbd"
    text = once(text, sqlite, sqlite + "\n      - package: PJDModKit")
    properties = "      properties:"
    text = once(text, properties, properties +
                '\n        BGTaskSchedulerPermittedIdentifiers: ["$(PRODUCT_BUNDLE_IDENTIFIER).modimport"]')
    in_place = "        LSSupportsOpeningDocumentsInPlace: true"
    return once(text, in_place, in_place + """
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
              public.mime-type: [application/vnd.rar]""")


def host_changes():
    """Only per-workspace inputs. Fixed host adaptations live in native/runtime."""
    files = {IOS + "PJDA1.m": (ROOT / "native/apple/PJDA1.m").read_text()}
    files["dm/games/" + TITLE + "/game.tsv"] = (GAME / "game.tsv").read_text("utf-8")
    files["dm/games/" + TITLE + "/pso_manifest.tsv"] = "# No device prewarm recording yet.\n"
    return files

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PJDModKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PJDModKit", targets: ["PJDModKit"]),
        .library(name: "PJDManage", targets: ["PJDManage"]),
        .executable(name: "pjdmod", targets: ["pjdmod"]),
    ],
    targets: [
        .target(name: "TOMLDecoder", path: "Vendor/TOMLDecoder", exclude: ["LICENSE.md"]),
        .target(name: "CVorbis", path: "Vendor/stb_vorbis", sources: ["Vorbis.c"]),
        .target(name: "CLzma", path: "Vendor/CLzma", exclude: ["COPYING", "COPYING.0BSD"], publicHeadersPath: "api",
                cSettings: [.define("HAVE_CONFIG_H"), .headerSearchPath("."), .headerSearchPath("base"),
                            .headerSearchPath("common"), .headerSearchPath("check"), .headerSearchPath("delta"),
                            .headerSearchPath("lz"), .headerSearchPath("lzma"), .headerSearchPath("rangecoder"),
                            .headerSearchPath("simple")]),
        .target(name: "CArchive", dependencies: ["CLzma"], path: "Vendor/CArchive", exclude: ["COPYING", "NOTICES"],
                cSettings: [.define("HAVE_CONFIG_H")], linkerSettings: [.linkedLibrary("z"), .linkedLibrary("bz2"),
                                                                      .linkedLibrary("iconv")]),
        .target(name: "CThumbnail"),
        .target(name: "PJDModKit", dependencies: ["TOMLDecoder", "CVorbis", "CArchive", "CThumbnail"],
                linkerSettings: [.linkedLibrary("z")]),
        .target(name: "PJDManage", dependencies: ["PJDModKit"]),
        .executableTarget(name: "pjdmod", dependencies: ["PJDModKit"]),
        .testTarget(name: "PJDManageTests", dependencies: ["PJDManage", "PJDModKit"]),
        .testTarget(name: "PJDModKitTests", dependencies: ["PJDModKit"]),
    ],
    swiftLanguageModes: [.v5]
)

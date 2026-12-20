// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PJDModKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PJDModKit", targets: ["PJDModKit"]),
        .executable(name: "pjdmod", targets: ["pjdmod"]),
    ],
    targets: [
        .target(name: "TOMLDecoder", path: "Vendor/TOMLDecoder", exclude: ["LICENSE.md"]),
        .target(name: "PJDModKit", dependencies: ["TOMLDecoder"], linkerSettings: [.linkedLibrary("z")]),
        .executableTarget(name: "pjdmod", dependencies: ["PJDModKit"]),
        .testTarget(name: "PJDModKitTests", dependencies: ["PJDModKit"]),
    ],
    swiftLanguageModes: [.v5]
)

// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "UpTo",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [],
    targets: [
        .target(
            name: "CZstd",
            path: "Vendor/CZstd",
            exclude: ["LICENSE", "README.md"],
            publicHeadersPath: ".",
            cSettings: [.define("ZSTD_DISABLE_ASM"), .define("ZSTD_LEGACY_SUPPORT", to: "0")]
        ),
        .executableTarget(
            name: "UpTo",
            dependencies: ["CZstd"],
            path: "UpTo",
            exclude: ["Resources"],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "UpToTests",
            dependencies: ["UpTo"],
            path: "Tests/UpToTests"
        ),
    ]
)

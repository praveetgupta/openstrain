// swift-tools-version: 6.0
import PackageDescription

// Layout (same for every OpenStrain package):
//   Sources/    library code        Resources/  bundled files (only where declared below)
//   Tests/      unit tests          Tests/Fixtures/  JSON fixtures (only where declared below)
let package = Package(
    name: "Storage",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "Storage", targets: ["Storage"])
    ],
    dependencies: [
        .package(path: "../CoreModels"),
        // Pinned exactly: resolved-version files are not committed, so the manifest is the lock.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(
            name: "Storage",
            dependencies: [
                .product(name: "CoreModels", package: "CoreModels"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: ".",
            exclude: ["Tests"],
            sources: ["Sources"]
        ),
        .testTarget(
            name: "StorageTests",
            dependencies: ["Storage"],
            path: "Tests"
        )
    ],
    swiftLanguageModes: [.v6]
)

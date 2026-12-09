// swift-tools-version: 6.0
import PackageDescription

// Layout (same for every OpenStrain package):
//   Sources/    library code        Resources/  bundled files (only where declared below)
//   Tests/      unit tests          Tests/Fixtures/  JSON fixtures (only where declared below)
let package = Package(
    name: "SyncEngine",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "SyncEngine", targets: ["SyncEngine"])
    ],
    dependencies: [
        .package(path: "../CoreModels"),
        .package(path: "../Storage"),
        .package(path: "../Adapters"),
        .package(path: "../Scoring"),
    ],
    targets: [
        .target(
            name: "SyncEngine",
            dependencies: [
                .product(name: "CoreModels", package: "CoreModels"),
                .product(name: "Storage", package: "Storage"),
                .product(name: "Adapters", package: "Adapters"),
                .product(name: "Scoring", package: "Scoring"),
            ],
            path: ".",
            exclude: ["Tests"],
            sources: ["Sources"]
        ),
        .testTarget(
            name: "SyncEngineTests",
            dependencies: ["SyncEngine"],
            path: "Tests"
        )
    ],
    swiftLanguageModes: [.v6]
)

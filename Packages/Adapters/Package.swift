// swift-tools-version: 6.0
import PackageDescription

// Layout (same for every OpenStrain package):
//   Sources/    library code        Resources/  bundled files (only where declared below)
//   Tests/      unit tests          Tests/Fixtures/  JSON fixtures (only where declared below)
let package = Package(
    name: "Adapters",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "Adapters", targets: ["Adapters"])
    ],
    dependencies: [
        .package(path: "../CoreModels"),
    ],
    targets: [
        .target(
            name: "Adapters",
            dependencies: [
                .product(name: "CoreModels", package: "CoreModels"),
            ],
            path: ".",
            exclude: ["Tests"],
            sources: ["Sources"]
        ),
        .testTarget(
            name: "AdaptersTests",
            dependencies: ["Adapters"],
            path: "Tests",
            resources: [.copy("Fixtures")]
        )
    ],
    swiftLanguageModes: [.v6]
)

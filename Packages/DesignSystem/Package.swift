// swift-tools-version: 6.0
import PackageDescription

// Layout (same for every OpenStrain package):
//   Sources/    library code        Resources/  bundled files (only where declared below)
//   Tests/      unit tests          Tests/Fixtures/  JSON fixtures (only where declared below)
let package = Package(
    name: "DesignSystem",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "DesignSystem", targets: ["DesignSystem"])
    ],
    dependencies: [
        .package(path: "../CoreModels"),
    ],
    targets: [
        .target(
            name: "DesignSystem",
            dependencies: [
                .product(name: "CoreModels", package: "CoreModels"),
            ],
            path: ".",
            exclude: ["Tests", "BodyMap"],
            sources: ["Sources"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "DesignSystemTests",
            dependencies: ["DesignSystem"],
            path: "Tests"
        )
    ],
    swiftLanguageModes: [.v6]
)

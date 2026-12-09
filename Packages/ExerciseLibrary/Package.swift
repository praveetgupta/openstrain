// swift-tools-version: 6.0
import PackageDescription

// Lane B owns this whole package, manifest included (docs/LANES.md).
// Standard SwiftPM layout: Sources/ExerciseLibrary, Tests/ExerciseLibraryTests.
// Tools/ (conversion script) and Vendor/ (pinned free-exercise-db snapshot) are not part of any target.
let package = Package(
    name: "ExerciseLibrary",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "ExerciseLibrary", targets: ["ExerciseLibrary"])
    ],
    dependencies: [
        .package(path: "../CoreModels")
    ],
    targets: [
        .target(
            name: "ExerciseLibrary",
            dependencies: [
                .product(name: "CoreModels", package: "CoreModels")
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "ExerciseLibraryTests",
            dependencies: ["ExerciseLibrary"],
            resources: [.copy("Fixtures")]
        )
    ],
    swiftLanguageModes: [.v6]
)

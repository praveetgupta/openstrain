// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WhoopBLE",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "WhoopProtocol", targets: ["WhoopProtocol"]),
        .library(name: "WhoopBLE", targets: ["WhoopBLE"]),
    ],
    dependencies: [.package(path: "../CoreModels"), .package(path: "../Storage")],
    targets: [
        .target(name: "WhoopProtocol"),
        .target(name: "WhoopBLE", dependencies: ["WhoopProtocol", "CoreModels", "Storage"]),
        .testTarget(name: "WhoopBLETests", dependencies: ["WhoopProtocol"], path: "Tests"),
    ]
)

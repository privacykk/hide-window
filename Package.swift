// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HideWindow",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "HideWindowCore", targets: ["HideWindowCore"])
    ],
    targets: [
        .target(name: "HideWindowCore"),
        .testTarget(name: "HideWindowCoreTests", dependencies: ["HideWindowCore"]),
    ]
)
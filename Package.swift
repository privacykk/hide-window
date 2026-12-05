// swift-tools-version: 6.0
import PackageDescription

// 注意：SwiftPM 只能表达主版本（`.v13`），没有 `.v13_5`。
// 产品最低系统版本是 **macOS 13.5**，由 App target 的
// `MACOSX_DEPLOYMENT_TARGET = 13.5` 保证；这里写 `.v13` 只是下限保护。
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

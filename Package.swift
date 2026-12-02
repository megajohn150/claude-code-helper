// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClaudeCodeHelper",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core"),
        .executableTarget(name: "ClaudeCodeHelper", dependencies: ["Core"]),
        .testTarget(name: "CoreTests", dependencies: ["Core"]),
    ]
)

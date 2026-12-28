// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PRFeed",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PRFeedCore"),
        .executableTarget(name: "PRFeed", dependencies: ["PRFeedCore"]),
        .testTarget(name: "PRFeedCoreTests", dependencies: ["PRFeedCore"]),
    ]
)

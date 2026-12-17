// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FanControl",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FanCore"),
        .executableTarget(name: "fancontrold", dependencies: ["FanCore"]),
        .executableTarget(name: "FanBar", dependencies: ["FanCore"]),
        .testTarget(name: "FanCoreTests", dependencies: ["FanCore"]),
    ]
)

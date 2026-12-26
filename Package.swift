// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonitorKeeper",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MonitorKeeper"),
        .testTarget(name: "MonitorKeeperTests", dependencies: ["MonitorKeeper"]),
    ],
    swiftLanguageModes: [.v5]
)

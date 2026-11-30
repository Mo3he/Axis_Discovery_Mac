// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AxisDiscovery",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "AxisDiscovery",
            path: "Sources/AxisDiscovery"
        ),
        .testTarget(
            name: "AxisDiscoveryTests",
            dependencies: ["AxisDiscovery"],
            path: "Tests/AxisDiscoveryTests"
        ),
    ]
)

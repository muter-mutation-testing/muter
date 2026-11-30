// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ProjectWithOnlyTesting",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "ProjectWithOnlyTesting"),
        .testTarget(name: "ProjectWithOnlyTestingTests", dependencies: ["ProjectWithOnlyTesting"]),
    ]
)

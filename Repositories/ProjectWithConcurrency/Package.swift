// swift-tools-version:5.9

import PackageDescription

// The regression test on Linux uses this package. The regression test on macOS uses the Xcode project.
let package = Package(
    name: "ProjectWithConcurrency",
    targets: [
        .executableTarget(
            name: "ProjectWithConcurrency",
            path: "ProjectWithConcurrency"
        ),
        .testTarget(
            name: "ProjectWithConcurrencyTests",
            dependencies: ["ProjectWithConcurrency"],
            path: "ProjectWithConcurrencyTests",
            exclude: ["Info.plist"]
        ),
    ]
)

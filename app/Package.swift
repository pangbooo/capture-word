// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CaptureWord",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "CaptureWord",
            path: "Sources",
            resources: []
        ),
    ]
)

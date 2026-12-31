// swift-tools-version:5.10
import PackageDescription

// Only the part without AppKit, to run its tests with `swift test`. The app is Grid.xcodeproj.
let package = Package(
    name: "Core",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core"),
        .testTarget(name: "CoreTests", dependencies: ["Core"]),
    ]
)

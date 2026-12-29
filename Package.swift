// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "open-thread-tracker",
    platforms: [.macOS("15.0")],
    targets: [
        .target(name: "TrackerCore"),
        .executableTarget(name: "TrackerApp", dependencies: ["TrackerCore"], exclude: ["Web"]),
        .executableTarget(name: "tracker-dump", dependencies: ["TrackerCore"], path: "Sources/TrackerDump"),
        .testTarget(name: "TrackerCoreTests", dependencies: ["TrackerCore"], resources: [.copy("Fixtures")]),
    ]
)

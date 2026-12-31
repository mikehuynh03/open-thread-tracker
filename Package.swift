// swift-tools-version: 6.2
import PackageDescription

#if os(macOS)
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
#else
// macOS brings SQLite along. Elsewhere it is Swift's own package, so nothing has to be installed first.
let package = Package(
    name: "open-thread-tracker",
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-toolchain-sqlite.git", from: "1.0.7"),
    ],
    targets: [
        .target(name: "CTracker", linkerSettings: ["user32", "dwmapi"].map { .linkedLibrary($0, .when(platforms: [.windows])) }),
        .target(name: "TrackerCore", dependencies: ["CTracker", .product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite")]),
        .executableTarget(name: "tracker-host", dependencies: ["TrackerCore", "CTracker"], path: "Sources/TrackerHost"),
        .executableTarget(name: "tracker-dump", dependencies: ["TrackerCore"], path: "Sources/TrackerDump"),
        .testTarget(name: "TrackerCoreTests", dependencies: ["TrackerCore", .product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite")], resources: [.copy("Fixtures")]),
    ]
)
#endif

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
// macOS brings SQLite and SHA-256 along. Elsewhere they are Swift's own packages, so nothing has to be installed first.
let package = Package(
    name: "open-thread-tracker",
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "4.0.0"),
        .package(url: "https://github.com/swiftlang/swift-toolchain-sqlite.git", from: "1.0.7"),
    ],
    targets: [
        .target(name: "CTracker", linkerSettings: [.linkedLibrary("user32", .when(platforms: [.windows]))]),
        .target(name: "TrackerCore", dependencies: [
            "CTracker", .product(name: "Crypto", package: "swift-crypto"), .product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite"),
        ]),
        .executableTarget(name: "tracker-host", dependencies: ["TrackerCore", "CTracker"], path: "Sources/TrackerHost"),
        .executableTarget(name: "tracker-dump", dependencies: ["TrackerCore"], path: "Sources/TrackerDump"),
        .testTarget(name: "TrackerCoreTests", dependencies: ["TrackerCore", .product(name: "SwiftToolchainCSQLite", package: "swift-toolchain-sqlite")], resources: [.copy("Fixtures")]),
    ]
)
#endif

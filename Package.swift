// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MultiLockOnSystem",
    platforms: [.macOS(.v26)],
    targets: [
        // Pure Swift logic with no SwiftUI so unit tests run fast without the app bundle.
        .target(name: "MultiLockOnSystemKit"),
        .executableTarget(
            name: "MultiLockOnSystem",
            dependencies: ["MultiLockOnSystemKit"],
            // App code runs on the main actor unless explicitly marked otherwise.
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "MultiLockOnSystemKitTests",
            dependencies: ["MultiLockOnSystemKit"]
        ),
    ]
)

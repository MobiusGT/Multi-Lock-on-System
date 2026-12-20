// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MultiLockOnSystem",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "MultiLockOnSystem", targets: ["MultiLockOnSystem"]),
        .executable(name: "mls-cli", targets: ["MLSCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/MobiusGT/Psycho-Frame.git", from: "0.4.2"),
    ],
    targets: [
        // Pure Swift logic with no SwiftUI so unit tests run fast without the app bundle.
        .target(name: "MultiLockOnSystemKit"),
        .executableTarget(
            name: "MLSCLI",
            dependencies: ["MultiLockOnSystemKit"]
        ),
        .executableTarget(
            name: "MultiLockOnSystem",
            dependencies: [
                "MultiLockOnSystemKit",
                .product(name: "PsychoFrame", package: "Psycho-Frame"),
            ],
            // App code runs on the main actor unless explicitly marked otherwise.
            swiftSettings: [
                .defaultIsolation(MainActor.self),
            ]
        ),
        .testTarget(
            name: "MultiLockOnSystemKitTests",
            dependencies: ["MultiLockOnSystemKit"]
        ),
        .testTarget(
            name: "MultiLockOnSystemTests",
            dependencies: [
                "MultiLockOnSystem",
                "MultiLockOnSystemKit",
                .product(name: "PsychoFrame", package: "Psycho-Frame"),
            ]
        ),
    ]
)

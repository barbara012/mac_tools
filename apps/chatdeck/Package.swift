// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ChatDeck",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ChatDeck", targets: ["ChatDeck"])
    ],
    targets: [
        .target(
            name: "ChatDeckCore",
            path: "Sources/ChatDeckCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "ChatDeck",
            dependencies: ["ChatDeckCore"],
            path: "Sources/ChatDeck",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreServices"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "ChatDeckCoreTests",
            dependencies: ["ChatDeckCore"],
            path: "Tests/ChatDeckCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

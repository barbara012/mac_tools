// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RimeStudio",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RimeStudio", targets: ["RimeStudio"])
    ],
    targets: [
        .target(
            name: "RimeStudioCore",
            path: "Sources/RimeStudioCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "RimeStudio",
            dependencies: ["RimeStudioCore"],
            path: "Sources/RimeStudio",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "RimeStudioCoreTests",
            dependencies: ["RimeStudioCore"],
            path: "Tests/RimeStudioCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

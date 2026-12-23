// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CleanLens",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CleanLens", targets: ["CleanLens"])
    ],
    targets: [
        .executableTarget(
            name: "CleanLens",
            path: "Sources/CleanLens",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("Quartz"),
                .linkedFramework("Security"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "CleanLensTests",
            dependencies: ["CleanLens"],
            path: "Tests/CleanLensTests"
        )
    ]
)

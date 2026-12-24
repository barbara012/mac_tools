// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SnapTrans",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "SnapTransCore", targets: ["SnapTransCore"]),
        .executable(name: "SnapTrans", targets: ["SnapTrans"])
    ],
    targets: [
        .target(
            name: "SnapTransCore",
            path: "Sources/SnapTransCore",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Vision")
            ]
        ),
        .executableTarget(
            name: "SnapTrans",
            dependencies: ["SnapTransCore"],
            path: "Sources/SnapTrans",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision")
            ]
        ),
        .testTarget(
            name: "SnapTransCoreTests",
            dependencies: ["SnapTransCore"],
            path: "Tests/SnapTransCoreTests"
        )
    ]
)

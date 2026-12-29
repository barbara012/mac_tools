// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CatCursor",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CatCursor", targets: ["CatCursor"])
    ],
    targets: [
        .executableTarget(
            name: "CatCursor",
            path: "Sources/CatCursor",
            resources: [
                .copy("Resources/animals.js"),
                .copy("Resources/yarn.js"),
                .copy("Resources/Geometry.js"),
                .copy("Resources/Sounds")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "CatCursorTests",
            dependencies: ["CatCursor"],
            path: "Tests/CatCursorTests"
        )
    ]
)

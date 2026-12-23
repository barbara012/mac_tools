// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LunaCal",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LunaCal", targets: ["LunaCal"])
    ],
    targets: [
        .executableTarget(
            name: "LunaCal",
            path: "Sources/LunaCal",
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "LunaCalTests",
            dependencies: ["LunaCal"],
            path: "Tests/LunaCalTests"
        )
    ]
)

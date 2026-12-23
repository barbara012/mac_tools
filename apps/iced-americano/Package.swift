// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IcedAmericano",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "IcedAmericanoCore", targets: ["IcedAmericanoCore"]),
        .executable(name: "IcedAmericano", targets: ["IcedAmericano"])
    ],
    targets: [
        .target(
            name: "IcedAmericanoCore",
            path: "Sources/IcedAmericanoCore"
        ),
        .executableTarget(
            name: "IcedAmericano",
            dependencies: ["IcedAmericanoCore"],
            path: "Sources/IcedAmericano",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Network"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "IcedAmericanoCoreTests",
            dependencies: ["IcedAmericanoCore"],
            path: "Tests/IcedAmericanoCoreTests"
        )
    ]
)

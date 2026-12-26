// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Otto",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "OttoCore", targets: ["OttoCore"]),
        .executable(name: "Otto", targets: ["Otto"])
    ],
    targets: [
        .target(
            name: "OttoCore"
        ),
        .executableTarget(
            name: "Otto",
            dependencies: ["OttoCore"]
        ),
        .executableTarget(
            name: "OttoTests",
            dependencies: ["OttoCore"],
            path: "Tests/OttoTests"
        )
    ]
)

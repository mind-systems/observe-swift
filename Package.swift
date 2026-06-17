// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Observe",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(
            name: "Observe",
            targets: ["Observe"]
        ),
    ],
    targets: [
        .target(
            name: "Observe",
            path: "Sources/Observe"
        ),
        .testTarget(
            name: "ObserveTests",
            dependencies: ["Observe"],
            path: "Tests/ObserveTests"
        ),
    ]
)

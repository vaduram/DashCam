// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DashCamCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DashCamCore", targets: ["DashCamCore"]),
    ],
    targets: [
        .target(name: "DashCamCore"),
        .testTarget(name: "DashCamCoreTests", dependencies: ["DashCamCore"]),
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "safari3000",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "safari-probe", targets: ["SafariProbe"]),
        .library(name: "GestureCore", targets: ["GestureCore"]),
    ],
    targets: [
        .executableTarget(name: "SafariProbe", dependencies: ["GestureCore"]),
        .target(name: "GestureCore"),
        .testTarget(name: "GestureCoreTests", dependencies: ["GestureCore"]),
    ]
)

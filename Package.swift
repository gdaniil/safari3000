// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "safari3000",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "safari-probe", targets: ["SafariProbe"]),
        .library(name: "GestureCore", targets: ["GestureCore"]),
    ],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.0")],
    targets: [
        .executableTarget(name: "SafariProbe", dependencies: [
            "GestureCore", .product(name: "Sparkle", package: "Sparkle")
        ], linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .target(name: "GestureCore"),
        .testTarget(name: "GestureCoreTests", dependencies: ["GestureCore"]),
    ]
)

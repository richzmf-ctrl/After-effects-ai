// swift-tools-version: 6.0
import PackageDescription

// Platform-independent engine code. Everything here builds and is tested on
// both Linux and Apple platforms; anything touching Metal, AVFoundation or
// Vision lives in the app target instead.
let package = Package(
    name: "ZMFCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ZMFCore", targets: ["ZMFCore"]),
        .executable(name: "zmf-analyze", targets: ["zmf-analyze"]),
    ],
    targets: [
        // Frame analysis is numeric inner loops: unoptimised builds are ~50x slower.
        .target(name: "ZMFCore", swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "zmf-analyze", dependencies: ["ZMFCore"]),
        .testTarget(name: "ZMFCoreTests", dependencies: ["ZMFCore"], swiftSettings: [.unsafeFlags(["-O"], .when(platforms: [.linux]))]),
    ]
)

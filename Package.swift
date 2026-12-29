// swift-tools-version: 6.0
import PackageDescription

// The platform-independent engine. The Xcode project compiles the same folders into
// a static library (see project.yml); this manifest exists so the engine can also be
// built and tested on Linux with `swift test`. Nothing listed here may import
// Metal, AVFoundation, Vision or UIKit.
let engine = ["Core", "CompositionEngine", "TimelineEngine", "AnimationEngine", "Effects", "Transitions",
              "AudioEngine", "AIEngine", "EditDNA", "StyleWorkshop", "ProjectStorage"]

let package = Package(
    name: "ZMFCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ZMFCore", targets: ["ZMFCore"]),
        .executable(name: "zmf-analyze", targets: ["zmf-analyze"]),
    ],
    targets: [
        // Frame analysis is numeric inner loops: unoptimised builds are ~50x slower.
        .target(name: "ZMFCore", path: ".", exclude: ["App", "GraphEditor", "MetalShaders", "RenderEngine", "Resources", "Models", "Tests", "Scripts", "Documentation",
                                                        "project.yml", "README.md", "CLAUDE.md", "LICENSE", "FEATURE_STATUS.md", "THIRD_PARTY_LICENSES.md"],
                sources: engine, swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "zmf-analyze", dependencies: ["ZMFCore"], path: "Scripts/zmf-analyze"),
        .testTarget(name: "ZMFCoreTests", dependencies: ["ZMFCore"], path: "Tests/CoreTests", resources: [.copy("Fixtures")], swiftSettings: [.unsafeFlags(["-O"], .when(platforms: [.linux]))]),
    ]
)

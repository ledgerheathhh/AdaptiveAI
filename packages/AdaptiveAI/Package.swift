// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AdaptiveAI",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AdaptiveAI", targets: ["AdaptiveCore", "AdaptiveRouting", "AdaptiveVerification", "AdaptiveRuntime"]),
        .executable(name: "adaptive-demo", targets: ["AdaptiveCLI"])
    ],
    targets: [
        .target(name: "AdaptiveCore"),
        .target(name: "AdaptiveRouting", dependencies: ["AdaptiveCore"]),
        .target(name: "AdaptiveVerification", dependencies: ["AdaptiveCore"]),
        .target(name: "AdaptiveRuntime", dependencies: ["AdaptiveCore", "AdaptiveRouting", "AdaptiveVerification"]),
        .executableTarget(name: "AdaptiveCLI", dependencies: ["AdaptiveRuntime"]),
        .testTarget(name: "AdaptiveAITests", dependencies: ["AdaptiveRuntime"])
    ]
)

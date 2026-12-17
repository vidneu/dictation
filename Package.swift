// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dictation",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DictationCore", targets: ["DictationCore"]),
        .library(name: "DictationApp", targets: ["DictationApp"]),
    ],
    // FluidAudio is added in P6 (pinned version, DictationApp only,
    // condition: .when(platforms: [.macOS])).
    targets: [
        // Foundation only. Builds and tests on every platform.
        .target(name: "DictationCore", resources: [.process("Resources")]),
        // macOS shell. Every file is wrapped in #if os(macOS).
        .target(name: "DictationApp", dependencies: ["DictationCore"]),
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"]),
    ]
)

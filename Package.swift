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
        .target(name: "DictationApp", dependencies: ["DictationCore"], exclude: ["de.lproj"]),  // P6 registers de.lproj as a localized resource
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"]),
    ]
)

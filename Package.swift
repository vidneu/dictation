// swift-tools-version: 6.0
import PackageDescription

// FluidAudio only exists for the macOS app. The manifest leaves it out on other
// hosts, so the Linux build never fetches or resolves it.
#if os(macOS)
let fluidAudioPackages: [Package.Dependency] = [
    .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7"),
]
let fluidAudioProducts: [Target.Dependency] = [
    .product(name: "FluidAudio", package: "FluidAudio", condition: .when(platforms: [.macOS])),
]
#else
let fluidAudioPackages: [Package.Dependency] = []
let fluidAudioProducts: [Target.Dependency] = []
#endif

let package = Package(
    name: "Dictation",
    defaultLocalization: "de",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DictationCore", targets: ["DictationCore"]),
        .library(name: "DictationApp", targets: ["DictationApp"]),
        .executable(name: "Dictation", targets: ["Dictation"]),
    ],
    dependencies: fluidAudioPackages,
    targets: [
        // Foundation only. Builds and tests on every platform.
        .target(name: "DictationCore", resources: [.process("Resources")]),
        // macOS shell. Every Swift file is wrapped in #if os(macOS).
        // Swift 5 language mode: this code is written against Apple frameworks
        // and FluidAudio without a Mac at hand, so strict Swift 6 concurrency
        // checking would only add noise. DictationCore stays on Swift 6.
        .target(
            name: "DictationApp",
            dependencies: ["DictationCore"] + fluidAudioProducts,
            resources: [.process("de.lproj")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Thin entry point so the menu-bar app is an executable.
        .executableTarget(
            name: "Dictation",
            dependencies: ["DictationApp"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "DictationCoreTests", dependencies: ["DictationCore"]),
    ]
)

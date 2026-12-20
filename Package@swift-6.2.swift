// swift-tools-version:6.2
import PackageDescription

// Read by Swift 6.2 and later toolchains instead of Package.swift. Identical except that FluidAudio is built
// with no traits: speech recognition only, without its TTS and diarizer subsystems and its bundled text
// normalization engine (a prebuilt binary). Keep the two manifests in sync.

let package = Package(
    name: "Blinky",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Blinky", targets: ["Blinky"]),
    ],
    dependencies: [
        // On-device speech recognition (Cohere Transcribe 2.0 Nano on the Neural Engine). Apache-2.0.
        // Pinned to the commit that adds the 2.0 v5 decoder with precomputed cross-attention K/V (#1237),
        // on top of the v3 encoder / v4 decoder `x * x` re-exports (#1242) of v0.18.7.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", revision: "e2097ea7cca9e1457c927d16e3aea97053f0e3b0",
                 traits: []),
    ],
    targets: [
        // Pure logic: action language, Claude stream protocol, prompt, agent loop. No AppKit.
        .target(
            name: "BlinkyCore",
            path: "Sources/BlinkyCore"
        ),
        // The macOS app: perception (AX + ScreenCaptureKit), actuation (CGEvent), overlay, panel, voice.
        .executableTarget(
            name: "Blinky",
            dependencies: [
                "BlinkyCore",
                .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            path: "Sources/Blinky",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreML"),
            ]
        ),
        .testTarget(
            name: "BlinkyCoreTests",
            dependencies: ["BlinkyCore"],
            path: "Tests/BlinkyCoreTests",
            exclude: ["Fixtures"]
        ),
        // Pure command-bar logic in the app target (anchors, surfaces, timing).
        .testTarget(
            name: "BlinkyUITests",
            dependencies: ["Blinky"],
            path: "Tests/BlinkyUITests"
        ),
    ],
    // Same language mode as Package.swift (tools 5.9).
    swiftLanguageModes: [.v5]
)

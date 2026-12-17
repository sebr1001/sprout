// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Sprout",
    // macOS 27: CaptureInputSequenceProvider feeds the microphone straight into SpeechAnalyzer.
    platforms: [.macOS("27.0")],
    targets: [
        // Pure logic without microphone or Claude: the rolling transcript and Claude's output format.
        .target(name: "SproutCore"),
        // Typesets the formulas in answers. A copy of SwiftMath; its fonts are in Resources/MathFonts.
        .target(name: "SwiftMath", exclude: ["LICENSE"]),
        .executableTarget(name: "Sprout", dependencies: ["SproutCore", "SwiftMath"]),
        .testTarget(name: "SproutCoreTests", dependencies: ["SproutCore"]),
    ],
    swiftLanguageModes: [.v5]
)

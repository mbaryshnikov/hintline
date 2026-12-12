// swift-tools-version:5.9
import PackageDescription
import Foundation

// The natural voice (Kokoro, via speech-swift) is built in by default.
// HINTLINE_NO_KOKORO=1 builds without it (the app then reads with macOS voices);
// build_app.sh does that automatically if the library cannot be built on this Mac.
let withKokoro = ProcessInfo.processInfo.environment["HINTLINE_NO_KOKORO"] == nil
// HINTLINE_TTSAB=1 adds a small command-line A/B test of German voices (Tools/tts_ab.sh); never part of the app.
let withVoiceTest = withKokoro && ProcessInfo.processInfo.environment["HINTLINE_TTSAB"] != nil

let package = Package(
    name: "Hintline",
    platforms: [withKokoro ? .macOS("15.0") : .macOS(.v14)],
    dependencies: [.package(path: "HintCardsCore")] + (withKokoro
        // pinned to one checked version: a change upstream never gets into the app unnoticed
        ? [.package(url: "https://github.com/soniqo/speech-swift", revision: "8effd8f8cbcb6aa1b9355cc6120c2290f05eafd7")]
        : []),
    targets: [
        .executableTarget(
            name: "Hintline",
            dependencies: [.product(name: "HintCardsCore", package: "HintCardsCore")] + (withKokoro
                ? [.product(name: "KokoroTTS", package: "speech-swift"),
                   .product(name: "SupertonicTTS", package: "speech-swift")]
                : []),
            path: "Sources/Hintline"
        )
    ] + (withVoiceTest ? [
        .executableTarget(
            name: "tts-ab",
            dependencies: [
                .product(name: "KokoroTTS", package: "speech-swift"),
                .product(name: "MagpieTTSCoreML", package: "speech-swift"),
                .product(name: "SupertonicTTS", package: "speech-swift"),
                .product(name: "AudioCommon", package: "speech-swift"),
            ],
            path: "Tools/TTSAB"
        )
    ] : [])
)

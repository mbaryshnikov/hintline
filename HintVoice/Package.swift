// swift-tools-version:5.9
import PackageDescription

// The Supertonic-3 voice for Hint Cards on iPhone/iPad: reads cards that have no recording yet
// right on the device (Neural Engine, no internet after the one-time model download).
// The Supertonic code is copied from speech-swift (Apache-2.0, see ThirdParty/), so the app
// carries no other packages: no foreign build-time macros, small and fast builds.
let package = Package(
    name: "HintVoice",
    platforms: [.iOS("18.0"), .macOS("15.0")],
    products: [.library(name: "HintVoice", targets: ["HintVoice"])],
    targets: [
        .target(name: "HintVoice", path: "Sources/HintVoice"),
    ]
)

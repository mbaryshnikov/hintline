import Foundation

/// Which voice reads aloud (Settings → Voice), and the shared audio cache.
/// (A separate local TTS server through Docker was offered here once; the built-in Kokoro and
/// Supertonic replaced it. A stored "server" choice now falls back to the built-in voice.)
enum NeuralVoice {

    enum Backend: String {
        case gemini     // Google Gemini TTS, same key as the translation
        case embedded   // Kokoro / Supertonic built into the app
        case apple      // macOS voices
    }

    static var backend: Backend {
        Backend(rawValue: UserDefaults.standard.string(forKey: "ttsBackend") ?? "") ?? .embedded
    }

    private static let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline/AudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func clearCache() {
        try? FileManager.default.removeItem(at: cacheDir)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }
}

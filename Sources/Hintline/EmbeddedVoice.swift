import Foundation
import HintCardsCore
import CryptoKit
#if canImport(KokoroTTS)
import KokoroTTS
#endif
#if canImport(SupertonicTTS)
import SupertonicTTS
import CoreML
#endif

/// Voices built into the app (speech-swift, CoreML on Apple Silicon): no Docker, no server.
/// Two engines: Kokoro (one model per voice set) and Supertonic-3 (one model, ten voices, 31 languages).
/// The voice model is downloaded automatically the first time it is used and then works offline.
enum EmbeddedVoice {

    enum Engine: String, Hashable {
        case kokoro, supertonic
        var title: String { self == .kokoro ? "Kokoro" : "Supertonic" }
        var sampleRate: Int { self == .kokoro ? 24_000 : 44_100 }
    }

    struct Option: Identifiable, Hashable {
        let id: String
        let title: String
        let base: String        // "de" / "en" / …
        let modelId: String     // Hugging Face repo of the CoreML model
        let voice: String
        let language: String?   // passed to the engine for non-English text
        let sizeMB: Int
        var engine: Engine = .kokoro
    }

    static let options: [Option] = kokoroOptions + supertonicOptions

    private static let kokoroMain = "aufklarer/Kokoro-82M-CoreML"

    /// Every preset of the main Kokoro bundle (54 voices). The first letter of a name is its language
    /// (a/b English US/UK, e Spanish, f French, h Hindi, i Italian, j Japanese, p Portuguese, z Chinese),
    /// the second its gender.
    private static let kokoroVoices = [
        "af_heart", "af_alloy", "af_aoede", "af_bella", "af_jessica", "af_kore", "af_nicole", "af_nova",
        "af_river", "af_sarah", "af_sky", "am_adam", "am_echo", "am_eric", "am_fenrir", "am_liam",
        "am_michael", "am_onyx", "am_puck", "am_santa",
        "bf_emma", "bf_alice", "bf_isabella", "bf_lily", "bm_george", "bm_daniel", "bm_fable", "bm_lewis",
        "ef_dora", "em_alex", "em_santa", "ff_siwis", "hf_alpha", "hf_beta", "hm_omega", "hm_psi",
        "if_sara", "im_nicola", "jf_alpha", "jf_gongitsune", "jf_nezumi", "jf_tebukuro", "jm_kumo",
        "pf_dora", "pm_alex", "pm_santa",
        "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi", "zm_yunjian", "zm_yunxi", "zm_yunxia", "zm_yunyang",
    ]

    /// French, Portuguese and Hindi Kokoro voices are left out: their dictionaries are loaded through
    /// SwiftPM's Bundle.module, which looks for the bundle next to the .app (or in the build folder of
    /// the Mac that built it), so on any other Mac the first French word would stop the app.
    /// Supertonic reads French and Portuguese instead.
    private static let kokoroLanguage: [Character: String] = [
        "a": "en", "b": "en", "e": "es", "i": "it", "j": "ja", "z": "zh",
    ]

    private static var kokoroOptions: [Option] {
        var list = [
            Option(id: "de-martin", title: "Kokoro · " + L("voice.martin_male"), base: "de",
                   modelId: "aufklarer/Kokoro-82M-German-Martin-CoreML", voice: "dm_martin", language: "de", sizeMB: 313),
            Option(id: "de-victoria", title: "Kokoro · " + L("voice.victoria_female"), base: "de",
                   modelId: "aufklarer/Kokoro-82M-German-Victoria-CoreML", voice: "df_victoria", language: "de", sizeMB: 313),
        ]
        for v in kokoroVoices {
            let chars = Array(v)
            guard chars.count > 3, let base = kokoroLanguage[chars[0]] else { continue }
            let name = String(v.dropFirst(3)).prefix(1).uppercased() + String(v.dropFirst(4))
            var detail = chars[1] == "f" ? L("voice.female") : L("voice.male")
            if chars[0] == "a" { detail += ", " + L("voice.american") }
            if chars[0] == "b" { detail += ", " + L("voice.british") }
            // the old ids stay, so a voice chosen before is still chosen
            let id = base == "en" ? "en-" + String(v.dropFirst(3)) : "kokoro-" + v
            list.append(Option(id: id, title: "Kokoro · \(name) — \(detail)", base: base,
                               modelId: kokoroMain, voice: v, language: base == "en" ? nil : base, sizeMB: 170))
        }
        return list
    }

    private static let supertonicModel = "aufklarer/Supertonic-3-CoreML"
    /// Languages Supertonic-3 reads (its own list), limited to the app's languages.
    private static let supertonicLanguages: Set<String> = [
        "en", "ko", "ja", "ar", "bg", "cs", "da", "de", "el", "es", "et", "fi", "fr", "hi", "hr", "hu", "id",
        "it", "lt", "lv", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "tr", "uk", "vi",
    ]

    private static var supertonicOptions: [Option] {
        var list: [Option] = []
        for lang in Languages.builtIn.map(\.code) where supertonicLanguages.contains(lang) {
            for g in [("F", L("voice.female")), ("M", L("voice.male"))] {
                for n in 1...5 {
                    let voice = g.0 + String(n)
                    list.append(Option(id: "supertonic-\(lang)-\(voice)", title: "Supertonic · \(voice) — \(g.1)",
                                       base: lang, modelId: supertonicModel, voice: voice, language: lang,
                                       sizeMB: 400, engine: .supertonic))
                }
            }
        }
        return list
    }

    /// Languages that have at least one built-in voice, in the app's order.
    static var languagesWithVoices: [String] {
        Languages.builtIn.map(\.code).filter { code in options.contains { $0.base == code } }
    }

    static func options(for base: String) -> [Option] { options.filter { $0.base == base } }

    /// Voice used until the user picks one. German reads with Supertonic (chosen by ear in the A/B test).
    static let defaultVoice: [String: String] = ["de": "supertonic-de-F1"]

    static func selected(for base: String) -> Option? {
        _ = switchToSupertonicOnce
        let id = UserDefaults.standard.string(forKey: "kokoro." + base) ?? defaultVoice[base] ?? ""
        return options.first { $0.id == id } ?? options(for: base).first
    }

    /// Once: a German Kokoro voice chosen earlier gives way to the new default (Supertonic).
    /// After that the user's own choice always stays.
    private static let switchToSupertonicOnce: Void = {
        let d = UserDefaults.standard
        let flag = "voice.supertonicDefault.v1"
        guard !d.bool(forKey: flag) else { return }
        if let current = d.string(forKey: "kokoro.de"), current.hasPrefix("de-") {
            d.removeObject(forKey: "kokoro.de")
        }
        d.set(true, forKey: flag)
    }()

    /// Built with the Kokoro library, on Apple Silicon, macOS 15 or newer.
    static var isAvailable: Bool {
        #if canImport(KokoroTTS) && arch(arm64)
        if #available(macOS 15, *) { return true }
        return false
        #else
        return false
        #endif
    }

    enum Failure: LocalizedError {
        case unavailable
        case noVoice(String)
        var errorDescription: String? {
            switch self {
            case .unavailable: return L("voice.the_built_in_voice_is")
            case .noVoice(let lang): return L("voice.there_is_no_built_in", lang)
            }
        }
    }

    // MARK: Audio with cache

    private static let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline/AudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func isDownloaded(_ option: Option) -> Bool {
        UserDefaults.standard.bool(forKey: "kokoroLoaded." + option.modelId)
    }

    /// WAV audio of the text in the chosen voice for this language (cached per paragraph and voice).
    static func audio(for text: String, base: String) async throws -> Data {
        guard isAvailable else { throw Failure.unavailable }
        guard let option = selected(for: base) else { throw Failure.noVoice(base) }
        // Kokoro keeps its old cache key, so audio made before is not made again
        let keyText = option.engine == .kokoro
            ? ["kokoro", option.modelId, option.voice, text].joined(separator: "\u{1F}")
            : ["supertonic", option.modelId, option.voice, option.language ?? "", text].joined(separator: "\u{1F}")
        let key = SHA256.hash(data: Data(keyText.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = cacheDir.appendingPathComponent(key)
        if let cached = AudioCodec.cached(at: file) { return cached }

        #if canImport(KokoroTTS) && arch(arm64)
        if #available(macOS 15, *) {
            let samples: [Float]
            switch option.engine {
            case .kokoro:
                samples = try await KokoroEngine.shared.synthesize(text, option: option)
            case .supertonic:
                #if canImport(SupertonicTTS)
                samples = try await SupertonicEngine.shared.synthesize(text, option: option)
                #else
                throw Failure.unavailable
                #endif
            }
            UserDefaults.standard.set(true, forKey: "kokoroLoaded." + option.modelId)
            return AudioCodec.store(wav(samples, sampleRate: option.engine.sampleRate), at: file)
        }
        #endif
        throw Failure.unavailable
    }

    /// 16-bit mono PCM WAV from float samples.
    static func wav(_ samples: [Float], sampleRate: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        let dataSize = samples.count * 2
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataSize))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataSize))
        var pcm = [Int16](repeating: 0, count: samples.count)
        for (i, s) in samples.enumerated() { pcm[i] = Int16(max(-1, min(1, s)) * 32767) }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }
}

#if canImport(KokoroTTS) && arch(arm64)
/// Keeps loaded Kokoro models in memory (loading takes a few seconds, downloading once ~170–310 MB).
@available(macOS 15, *)
actor KokoroEngine {
    static let shared = KokoroEngine()
    private var models: [String: KokoroTTSModel] = [:]

    func synthesize(_ text: String, option: EmbeddedVoice.Option) async throws -> [Float] {
        let model: KokoroTTSModel
        if let loaded = models[option.modelId] {
            model = loaded
        } else {
            model = try await KokoroTTSModel.fromPretrained(modelId: option.modelId)
            models[option.modelId] = model
        }
        if let lang = option.language {
            return try model.synthesize(text: text, voice: option.voice, language: lang)
        }
        return try model.synthesize(text: text, voice: option.voice)
    }
}
#endif

#if canImport(SupertonicTTS) && arch(arm64)
/// Keeps the Supertonic model in memory. It runs on the Neural Engine and CPU, not the GPU:
/// on the GPU its graph aborts the whole app on some Macs (MPSGraph "shape is not static").
@available(macOS 15, *)
actor SupertonicEngine {
    static let shared = SupertonicEngine()
    private var model: SupertonicTTSModel?

    func synthesize(_ text: String, option: EmbeddedVoice.Option) async throws -> [Float] {
        let m: SupertonicTTSModel
        if let loaded = model {
            m = loaded
        } else {
            m = try await SupertonicTTSModel.fromPretrained(modelId: option.modelId, computeUnits: .cpuAndNeuralEngine)
            model = m
        }
        return try m.synthesize(text: text, voice: option.voice, language: option.language ?? "en")
    }
}
#endif

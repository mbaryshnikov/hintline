import Foundation
import HintCardsCore
import CryptoKit

/// Expressive voice from Google Gemini TTS, with the same Google AI Studio key as the translation.
/// POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent
/// → base64 PCM, 16-bit mono 24 kHz, wrapped into WAV here. Every paragraph is cached on disk,
/// so it is synthesised (and paid for / counted against limits) only once.
enum GeminiVoice {

    static let defaultModel = "gemini-2.5-flash-preview-tts"
    static let modelKey = "geminiTTS.model"
    static let voiceKey = "geminiTTS.voice"       // + ".de", ".en" …
    static let styleKey = "geminiTTS.style"       // + ".de", ".en" …

    /// Prebuilt Gemini voices (name — character as Google describes it).
    static let voices: [(name: String, hint: String)] = [
        ("Kore", L("voice.firm_female")), ("Charon", L("voice.informative_male")),
        ("Aoede", L("voice.light_female")), ("Orus", L("voice.confident_male")),
        ("Leda", L("voice.young_female")), ("Puck", L("voice.upbeat_male")),
        ("Zephyr", L("voice.bright_female")), ("Fenrir", L("voice.lively_male")),
        ("Sulafat", L("voice.warm_female")), ("Iapetus", L("voice.clear_male")),
        ("Despina", L("voice.soft_female")), ("Algieba", L("voice.smooth_male")),
        ("Achernar", L("voice.soft_female")), ("Schedar", L("voice.even_male")),
    ]

    // MARK: Limits — after a 429 Gemini is not asked again until the quota resets

    static let blockedKey = "geminiTTS.blockedUntil"

    static var blockedUntil: Date? {
        get { UserDefaults.standard.object(forKey: blockedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: blockedKey) }
    }

    static var isBlocked: Bool { (blockedUntil ?? .distantPast) > Date() }

    static func untilText() -> String {
        guard let d = blockedUntil else { return "" }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "d MMM HH:mm"
        return f.string(from: d)
    }

    static var model: String {
        let m = (UserDefaults.standard.string(forKey: modelKey) ?? "").trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? defaultModel : m
    }

    static func voice(for base: String) -> String {
        let v = UserDefaults.standard.string(forKey: voiceKey + "." + base) ?? ""
        if !v.isEmpty { return v }
        return base == "en" ? "Charon" : "Kore"
    }

    static func defaultStyle(for base: String) -> String {
        let lang = Languages.byCode(base).english
        let standard = base == "de" ? " (standard Hochdeutsch)" : base == "en" ? " (standard pronunciation)" : ""
        return "Read the following text aloud as a native \(lang) speaker\(standard) narrating an audiobook "
            + "for language learners: natural intonation, clear articulation, moderate pace. Read only the text."
    }

    static func style(for base: String) -> String {
        let s = (UserDefaults.standard.string(forKey: styleKey + "." + base) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? defaultStyle(for: base) : s
    }

    enum Failure: LocalizedError {
        case noKey, limit(String), http(Int, String), noAudio
        var errorDescription: String? {
            switch self {
            case .noKey: return L("voice.no_google_key_enter_it")
            case .limit(let m): return L("voice.gemini_tts_limit_reached", m)
            case .http(let code, let m): return L("voice.gemini_tts_replied", code, m)
            case .noAudio: return L("voice.gemini_tts_returned_no_sound")
            }
        }
    }

    private static let cacheDir: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline/AudioCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// WAV audio of the text (cached per text, model, voice and style).
    static func audio(for text: String, base: String) async throws -> Data {
        let key = GoogleKey.current() ?? ""
        guard !key.isEmpty else { throw Failure.noKey }
        if isBlocked { throw Failure.limit(L("voice.until", untilText())) }
        let voiceName = voice(for: base)
        let prompt = style(for: base)
        let id = ["gemini", model, voiceName, prompt, text].joined(separator: "\u{1F}")
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = cacheDir.appendingPathComponent(hash)
        if let cached = AudioCodec.cached(at: file) { return cached }

        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw Failure.http(0, L("voice.wrong_model_name"))
        }
        var request = URLRequest(url: url, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt + "\n\n" + text]]]],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": voiceName]]],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String }
                ?? String(data: data.prefix(300), encoding: .utf8) ?? ""
            if status == 429 {
                let raw = String(data: data, encoding: .utf8) ?? message
                let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                blockedUntil = HintTranslator.rateLimitPause(text: raw, retryAfter: header).until
                throw Failure.limit(L("voice.until", untilText()))
            }
            throw Failure.http(status, String(message.prefix(200)))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let inline = parts.compactMap({ $0["inlineData"] as? [String: Any] }).first,
              let b64 = inline["data"] as? String,
              let pcm = Data(base64Encoded: b64), !pcm.isEmpty
        else { throw Failure.noAudio }
        var rate = 24_000
        if let mime = inline["mimeType"] as? String, let r = mime.components(separatedBy: "rate=").last.flatMap({ Int($0) }) {
            rate = r
        }
        return AudioCodec.store(wavFromPCM16(pcm, sampleRate: rate), at: file)
    }

    /// WAV header around raw 16-bit little-endian mono PCM.
    static func wavFromPCM16(_ pcm: Data, sampleRate: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        d.append(pcm)
        return d
    }
}

/// Chooses the voice: Gemini first if selected; when its limit is reached, the built-in Kokoro takes over
/// automatically until the quota resets (like the model fallback for translation).
enum VoiceRouter {

    /// Audio for the text and, if a fallback was used, a short notice for the user.
    static func audio(for text: String, base: String, speed: Double) async throws -> (data: Data?, notice: String?) {
        switch NeuralVoice.backend {
        case .gemini:
            if !GeminiVoice.isBlocked {
                do {
                    return (try await GeminiVoice.audio(for: text, base: base), nil)
                } catch let error as GeminiVoice.Failure {
                    guard case .limit = error else { throw error }
                }
            }
            let notice = L("voice.gemini_tts_limit_reached_until", GeminiVoice.untilText())
            if EmbeddedVoice.isAvailable {
                return (try await EmbeddedVoice.audio(for: text, base: base), notice)
            }
            return (nil, L("voice.gemini_tts_limit_reached_until_2", GeminiVoice.untilText()))
        case .embedded:
            return (try await EmbeddedVoice.audio(for: text, base: base), nil)
        case .apple:
            return (nil, nil)
        }
    }

    /// Shows the fallback notice once per limit period.
    @MainActor
    static func announce(_ notice: String?) {
        guard let notice else { return }
        let stamp = GeminiVoice.blockedUntil ?? Date()
        if lastAnnounced == stamp { return }
        lastAnnounced = stamp
        VocabularyStore.shared.show(notice, icon: "arrow.triangle.2.circlepath")
    }

    @MainActor private static var lastAnnounced: Date?
}

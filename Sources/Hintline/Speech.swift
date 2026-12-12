import Foundation
import HintCardsCore
import AVFoundation

/// Reads text aloud with the built-in macOS voices (free, on the Mac). Better voices:
/// System Settings → Accessibility → Spoken Content → System voice → Manage Voices…
/// ("Erweitert"/"Premium" quality for German, for example).
@MainActor
final class SpeechController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    static let shared = SpeechController()

    @Published private(set) var isSpeaking = false
    /// What is being read now (to show "stop" on the right button: a paragraph or one explained phrase).
    @Published private(set) var currentText: String?
    /// The natural voice is being prepared (first time: the voice model is downloaded).
    @Published private(set) var isLoading = false
    @Published private(set) var loadingText = L("voice.preparing_the_voice")

    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var loadTask: Task<Void, Never>?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// `language` is a code like "de", "en" or "de-DE". Uses the natural local voice (Kokoro) when it is
    /// chosen in Settings and the server answers; otherwise the macOS voice.
    func speak(_ text: String, language: String) {
        stop()
        currentText = text
        let backend = NeuralVoice.backend
        if backend == .embedded || backend == .gemini {
            let base = String(language.lowercased().prefix(2))
            let factor = UserDefaults.standard.double(forKey: "speechRate")
            let speed = factor > 0 ? factor : 0.9
            if backend == .embedded, let option = EmbeddedVoice.selected(for: base), !EmbeddedVoice.isDownloaded(option) {
                loadingText = L("voice.downloading_the_voice_mb_once", option.sizeMB)
            } else {
                loadingText = backend == .gemini ? L("voice.gemini_is_preparing_the_voice") : L("voice.preparing_the_voice")
            }
            isLoading = true
            isSpeaking = true
            loadTask = Task { @MainActor [weak self] in
                do {
                    let result = try await VoiceRouter.audio(for: text, base: base, speed: speed)
                    guard let self, !Task.isCancelled else { return }
                    VoiceRouter.announce(result.notice)
                    guard let data = result.data else {
                        self.isLoading = false
                        self.isSpeaking = false
                        self.speakApple(text, language: language)
                        return
                    }
                    self.isLoading = false
                    let isWAV = data.prefix(4) == Data("RIFF".utf8)
                    let player = try AVAudioPlayer(data: data,
                                                   fileTypeHint: (isWAV ? AVFileType.wav : AVFileType.m4a).rawValue)
                    player.delegate = self
                    if backend == .embedded || backend == .gemini {
                        // No speed parameter here: play faster or slower instead.
                        player.enableRate = true
                        player.rate = Float(speed)
                    }
                    self.player = player
                    player.play()
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.isLoading = false
                    self.isSpeaking = false
                    VocabularyStore.shared.show(L("voice.natural_voice_unavailable_reading_with", error.localizedDescription),
                                                icon: "exclamationmark.triangle.fill")
                    self.speakApple(text, language: language)
                }
            }
            return
        }
        speakApple(text, language: language)
    }

    private func speakApple(_ text: String, language: String) {
        synth.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestVoice(for: language)
        let factor = UserDefaults.standard.double(forKey: "speechRate")
        let rate = AVSpeechUtteranceDefaultSpeechRate * Float(factor > 0 ? factor : 0.9)
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        synth.speak(utterance)
        isSpeaking = true
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        player?.stop()
        player = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        isLoading = false
        isSpeaking = false
        currentText = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.isSpeaking = false; self.currentText = nil }
    }

    /// The best installed voice for a language: premium → enhanced → default; the main region first.
    static func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let code = language.lowercased()
        let base = String(code.prefix(2))
        // The voice the user picked in Settings for this language.
        if let id = UserDefaults.standard.string(forKey: "voice." + base),
           let chosen = AVSpeechSynthesisVoice(identifier: id) {
            return chosen
        }
        let preferredRegion = ["de": "de-de", "en": "en-gb", "fr": "fr-fr", "es": "es-es",
                               "it": "it-it", "pt": "pt-br", "ru": "ru-ru", "nl": "nl-nl"][base]
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.lowercased().hasPrefix(base) }
        func score(_ v: AVSpeechSynthesisVoice) -> Int {
            var s = v.quality.rawValue * 10
            let lang = v.language.lowercased()
            if lang == code || lang == preferredRegion { s += 5 }
            return s
        }
        return voices.max { score($0) < score($1) } ?? AVSpeechSynthesisVoice(language: language)
    }

    /// Installed voices for a language, best quality first.
    static func voices(for base: String) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix(base.lowercased()) }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }

    static func qualityName(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return L("voice.premium")
        case .enhanced: return L("voice.enhanced")
        default: return L("voice.standard")
        }
    }

    /// Short sample in the voice's language.
    static func sample(for base: String) -> String {
        switch base {
        case "de": return "Guten Tag! So klingt diese Stimme beim Vorlesen."
        case "en": return "Hello! This is how this voice sounds when reading aloud."
        case "fr": return "Bonjour ! Voici comment cette voix lit un texte."
        case "es": return "¡Hola! Así suena esta voz al leer en voz alta."
        case "ru": return L("voice.hello_this_is_how_this")
        default: return "Hello!"
        }
    }

    func preview(_ voice: AVSpeechSynthesisVoice, base: String) {
        stop()
        let u = AVSpeechUtterance(string: Self.sample(for: base))
        u.voice = voice
        synth.speak(u)
        isSpeaking = true
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false; self.currentText = nil }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false; self.currentText = nil }
    }
}

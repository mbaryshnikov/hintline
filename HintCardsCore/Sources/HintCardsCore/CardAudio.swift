import Foundation
import AVFoundation

/// Plays the card's recorded audio (AAC from Hintline); falls back to the device voice, then the system voice.
///
/// iPhone/iPad: cards play even with the ring/silent switch on silent (the owner's choice), but the app
/// holds the audio only while a word sounds: music or a podcast is turned down for the word and comes
/// back right after, instead of being stopped when the app starts.
@MainActor
public final class CardAudio: NSObject, ObservableObject {
    public static let shared = CardAudio()
    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
        #if os(iOS)
        // a call or another app took the sound: switch on again before the next word
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sessionActive = false }
        }
        #endif
    }

    #if os(iOS)
    private static var sessionPrepared = false
    #endif

    /// Sets the kind of audio once (playback that sounds on silent and ducks other audio). This does not
    /// interrupt anything yet; the session is switched on only around each word. Does nothing on the Mac.
    public static func prepareSession() {
        #if os(iOS)
        guard !sessionPrepared else { return }
        sessionPrepared = true
        sessionQueue.async {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        }
        #endif
    }

    #if os(iOS)
    /// All switching of the audio session goes through one queue, in order: switching on for the next word
    /// can never run at the same time as switching off after the previous one (that cut words and made
    /// iOS warn about "deactivating a session with running I/O").
    private static let sessionQueue = DispatchQueue(label: "HintCards.audioSession", qos: .userInitiated)
    /// True while the session is on; read and written only on the main actor.
    private var sessionActive = false
    private var releaseWork: DispatchWorkItem?
    #endif

    /// Switches the audio session on (once, off the main thread), then plays. During a review the session
    /// stays on between cards, so the next word starts at once and is not clipped.
    /// `prepare` runs right after the session is on, off the main thread when it has to be switched on:
    /// AVAudioPlayer.prepareToPlay() switches an inactive session on by itself, on the main thread
    /// (Xcode: "AVAudioSession Hang Risk").
    private func withActiveSession(prepare: (@Sendable () -> Void)? = nil, _ play: @escaping @MainActor () -> Void) {
        #if os(iOS)
        releaseWork?.cancel()
        releaseWork = nil
        if sessionActive { prepare?(); play(); return }
        Self.prepareSession()
        sessionActive = true
        Self.sessionQueue.async {
            try? AVAudioSession.sharedInstance().setActive(true)
            prepare?()
            DispatchQueue.main.async { MainActor.assumeIsolated { play() } }
        }
        #else
        prepare?()
        play()
        #endif
    }

    /// Nothing has played for a few seconds: give the sound back to music or a podcast at full volume.
    private func releaseSession(after seconds: Double = 3) {
        #if os(iOS)
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.sessionActive, self.player?.isPlaying != true, !self.synth.isSpeaking else { return }
                self.player = nil
                self.sessionActive = false
                Self.sessionQueue.async {
                    try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
                }
            }
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        #endif
    }

    /// The review is over (or the app goes to the background): release the sound now.
    public func endSession() {
        stop()
        releaseSession(after: 0.2)
    }

    /// A voice made on the device for cards without a recording (Supertonic on iPhone, set by the app).
    /// Returns WAV data, or nil: then the system voice reads.
    public static var neuralVoice: (@Sendable (String, String) async -> Data?)?

    /// Counts plays, so an answer from the device voice that arrives late never talks over the next card.
    private var generation = 0

    public func play(file: URL?, fallbackText: String?, lang: String) {
        stop()
        let gen = generation
        if let file {
            var coordinated: Data?
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &err) { u in
                coordinated = try? Data(contentsOf: u)
            }
            if let data = coordinated, let p = try? AVAudioPlayer(data: data) {
                start(p, gen: gen)
                return
            }
            try? FileManager.default.startDownloadingUbiquitousItem(at: file)
        }
        guard let text = fallbackText, !text.isEmpty else { return }
        if let neural = Self.neuralVoice {
            Task { @MainActor in
                let data = await neural(text, lang)
                guard gen == self.generation else { return }
                if let data, let p = try? AVAudioPlayer(data: data) {
                    self.start(p, gen: gen)
                } else {
                    self.speakSystem(text, lang: lang, gen: gen)
                }
            }
            return
        }
        speakSystem(text, lang: lang, gen: gen)
    }

    private func start(_ p: AVAudioPlayer, gen: Int) {
        player = p
        p.delegate = self
        nonisolated(unsafe) let unsafePlayer = p     // prepared once, then only played on the main thread
        withActiveSession(prepare: { _ = unsafePlayer.prepareToPlay() }) { [weak self] in
            guard let self, gen == self.generation else { return }
            p.play()
        }
    }

    private func speakSystem(_ text: String, lang: String, gen: Int) {
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: lang)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        withActiveSession { [weak self] in
            guard let self, gen == self.generation else { return }
            self.synth.speak(u)
        }
    }

    public func stop() {
        generation += 1
        player?.stop()
        player = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        releaseSession()        // only after a few quiet seconds; the next card usually plays before that
    }
}

extension CardAudio: AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.releaseSession() }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.releaseSession() }
    }
}

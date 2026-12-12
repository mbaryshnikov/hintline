import Foundation
import CoreML
import CryptoKit

/// Supertonic-3 on the device. The model (~400 MB) is downloaded only when the user asks for it
/// (Settings → "Download voice", see `SupertonicDownload`); until then cards without a recording are
/// read with the system voice. Every phrase is kept in Caches.
public enum SupertonicVoice {
    /// The same keys the card settings write (HintCardsCore, CardAudio).
    public static let enabledKey = "cards.supertonic.enabled"
    public static let voiceKey = "cards.supertonic.voice"
    public static let voices = ["F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5"]

    public static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    public static var voice: String {
        let v = UserDefaults.standard.string(forKey: voiceKey) ?? "F1"
        return voices.contains(v) ? v : "F1"
    }

    /// Languages Supertonic-3 reads.
    static let languages: Set<String> = [
        "en", "ko", "ja", "ar", "bg", "cs", "da", "de", "el", "es", "et", "fi", "fr", "hi", "hr", "hu", "id",
        "it", "lt", "lv", "nl", "pl", "pt", "ro", "ru", "sk", "sl", "sv", "tr", "uk", "vi",
    ]

    /// WAV audio of the text, or nil (switched off, language not covered, model still downloading, error).
    public static func audio(text: String, lang: String) async -> Data? {
        let code = String(lang.prefix(2)).lowercased()
        guard enabled, languages.contains(code), !text.isEmpty else { return nil }
        let voice = self.voice
        let file = cacheFile(text: text, lang: code, voice: voice)
        if let data = try? Data(contentsOf: file), !data.isEmpty { return data }
        guard let samples = await SupertonicRunner.shared.synthesize(text, voice: voice, lang: code) else { return nil }
        let data = wav(samples, sampleRate: 44_100)
        try? data.write(to: file, options: .atomic)
        return data
    }

    /// True once the model is loaded (for a note in the settings).
    public static var isReady: Bool { get async { await SupertonicRunner.shared.isReady } }

    private static func cacheFile(text: String, lang: String, voice: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HintVoice", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = SHA256.hash(data: Data(["supertonic", voice, lang, text].joined(separator: "\u{1F}").utf8))
            .map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(key + ".wav")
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

/// Loads the model once, in the background. Runs on the Neural Engine and CPU, not the GPU:
/// on the GPU its graph aborts the whole app on some devices (MPSGraph "shape is not static").
actor SupertonicRunner {
    static let shared = SupertonicRunner()
    private var model: SupertonicTTSModel?
    private var loading: Task<SupertonicTTSModel?, Never>?

    var isReady: Bool { model != nil }

    /// Application Support (kept by the system, unlike Caches), left out of the device backup.
    static var modelFolder: URL {
        var dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HintVoice/Supertonic-3", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    func synthesize(_ text: String, voice: String, lang: String) async -> [Float]? {
        guard let m = model else {
            // never download here: that is the user's choice in Settings
            guard ModelDownloader.isComplete(ModelDownloader.supertonic3, in: Self.modelFolder) else { return nil }
            if loading == nil {
                // load in the background, do not wait: this phrase goes to the system voice
                let dir = Self.modelFolder
                loading = Task.detached(priority: .utility) {
                    try? await SupertonicTTSModel.fromPretrained(cacheDir: dir, computeUnits: .cpuAndNeuralEngine)
                }
                Task { await self.finishLoading() }
            }
            return nil
        }
        return try? m.synthesize(text: text, voice: voice, language: lang)
    }

    /// "Delete voice": forget the loaded model (the files are removed by `SupertonicDownload`).
    func unload() {
        model = nil
        loading = nil
    }

    private func finishLoading() async {
        guard let task = loading else { return }
        let loaded = await task.value
        model = loaded
        if loaded == nil { loading = nil }   // failed (e.g. offline): try again next time
    }
}


/// The one-time download of the voice model, shown in the card settings on iPhone/iPad.
@MainActor
public final class SupertonicDownload: ObservableObject {
    public static let shared = SupertonicDownload()

    public enum State: Equatable {
        case notDownloaded
        case downloading(Double)          // 0…1
        case ready
        case noWiFi                       // only a cellular connection: ask before using it
        case noSpace(String)              // free space needed, e.g. "600 MB"
        case failed(String)
    }

    @Published public private(set) var state: State
    private var task: Task<Void, Never>?

    /// "400 MB"
    public static var sizeText: String {
        ByteCountFormatter.string(fromByteCount: ModelDownloader.totalBytes(ModelDownloader.supertonic3), countStyle: .file)
    }

    private init() {
        state = ModelDownloader.isComplete(ModelDownloader.supertonic3, in: SupertonicRunner.modelFolder) ? .ready : .notDownloaded
    }

    /// Free space is checked first (the model plus a margin).
    public func start(allowCellular: Bool) {
        guard task == nil else { return }
        let total = ModelDownloader.totalBytes(ModelDownloader.supertonic3)
        let dir = SupertonicRunner.modelFolder
        if let free = (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage, free < total + 200_000_000 {
            state = .noSpace(ByteCountFormatter.string(fromByteCount: total + 200_000_000, countStyle: .file))
            return
        }
        state = .downloading(0)
        task = Task { [weak self] in
            do {
                try await ModelDownloader.download(ModelDownloader.supertonic3, to: dir, allowCellular: allowCellular) { bytes in
                    let p = min(1, Double(bytes) / Double(max(total, 1)))
                    Task { @MainActor in
                        if case .downloading = self?.state { self?.state = .downloading(p) }
                    }
                }
                self?.state = .ready
            } catch is CancellationError {
                self?.state = .notDownloaded
            } catch let e as URLError where e.code == .cancelled {
                self?.state = .notDownloaded
            } catch let e as URLError where !allowCellular
                        && (e.code == .notConnectedToInternet || e.networkUnavailableReason == .cellular
                            || e.networkUnavailableReason == .expensive) {
                self?.state = .noWiFi
            } catch {
                self?.state = .failed(error.localizedDescription)
            }
            self?.task = nil
        }
    }

    /// Stops the download; files already checked stay, so the next start goes on from there.
    public func cancel() {
        task?.cancel()
    }

    /// Removes the model from the device (the voice can be downloaded again later).
    public func delete() {
        cancel()
        Task {
            await SupertonicRunner.shared.unload()
            try? FileManager.default.removeItem(at: SupertonicRunner.modelFolder)
            self.state = .notDownloaded
        }
    }
}


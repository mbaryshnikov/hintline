import Foundation
import HintCardsCore
import CryptoKit

/// Disk cache of translated chunks: a page you have already read opens instantly,
/// and an interrupted page continues where it stopped.
actor TranslationCache {
    static let shared = TranslationCache()

    private let directory: URL

    /// Translations live in ~/Library/Application Support/Hintline/TranslationCache.
    init() {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline/TranslationCache", isDirectory: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        directory = support
    }

    var folder: URL { directory }

    static func key(_ parts: String...) -> String {
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func get(_ key: String) -> HintChunk? {
        let url = directory.appendingPathComponent(key + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HintChunk.self, from: data)
    }

    func put(_ key: String, _ chunk: HintChunk) {
        let url = directory.appendingPathComponent(key + ".json")
        if let data = try? JSONEncoder().encode(chunk) { try? data.write(to: url, options: .atomic) }
    }

    func clear() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func sizeDescription() -> String {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return L("cache.fragm", files.count) + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

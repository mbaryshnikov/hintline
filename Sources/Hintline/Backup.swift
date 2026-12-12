import Foundation
import HintCardsCore

/// Once a day: a copy of the word list and of the card decks in
/// ~/Library/Application Support/Hintline/Backups/<date>/ — the last 7 days are kept.
@MainActor
enum Backup {
    static let keep = 7

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline/Backups", isDirectory: true)
    }

    static func runDaily() {
        let fm = FileManager.default
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let today = folder.appendingPathComponent(f.string(from: Date()), isDirectory: true)
        guard !fm.fileExists(atPath: today.path) else { return }
        try? fm.createDirectory(at: today, withIntermediateDirectories: true)

        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline", isDirectory: true)
        for name in ["vocabulary.json", "lookups.json", "library.json"] {
            let src = support.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) { try? fm.copyItem(at: src, to: today.appendingPathComponent(name)) }
        }
        // card decks (only files present on this Mac; placeholders of iCloud are skipped)
        if let cards = CardsBridge.store.folder {
            let deckDir = today.appendingPathComponent("cards", isDirectory: true)
            try? fm.createDirectory(at: deckDir, withIntermediateDirectories: true)
            let names = (try? fm.contentsOfDirectory(atPath: cards.path)) ?? []
            for name in names where name.hasSuffix(".json") && !name.hasPrefix(".") {
                try? fm.copyItem(at: cards.appendingPathComponent(name), to: deckDir.appendingPathComponent(name))
            }
        }
        // keep the newest days only
        let days = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        for old in days.dropLast(keep) { try? fm.removeItem(at: folder.appendingPathComponent(old)) }
    }
}

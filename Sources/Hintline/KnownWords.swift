import Foundation
import HintCardsCore

/// Words that already have a card / word-list entry, for the green ✓ in the translation
/// and for skipping a model request when the reader adds a word again.
extension VocabularyStore {
    /// Lower-cased forms of all saved words: the term, with article, plural and verb forms.
    var knownForms: (words: Set<String>, phrases: [String]) {
        if let cached = KnownCache.value, KnownCache.revision == revision { return cached }
        var words = Set<String>()
        var phrases: [String] = []
        func add(_ s: String?) {
            guard let s else { return }
            for part in s.components(separatedBy: CharacterSet(charactersIn: "–—,;/")) {
                var p = part.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                for a in ["der ", "die ", "das ", "the ", "to "] where p.hasPrefix(a) { p = String(p.dropFirst(a.count)) }
                for aux in ["ist ", "hat ", "sind ", "haben "] where p.hasPrefix(aux) { p = String(p.dropFirst(aux.count)) }
                guard p.count > 2 else { continue }
                if p.contains(" ") { phrases.append(p) } else if !KnownCache.stopWords.contains(p) { words.insert(p) }
            }
        }
        for e in entries where !(e.pending ?? false) {
            add(e.term); add(e.plural); add(e.forms)
        }
        let value = (words, phrases)
        KnownCache.value = value
        KnownCache.revision = revision
        return value
    }

    /// Is this exact word or phrase already saved (any of its forms)?
    func isKnown(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let k = knownForms
        return k.words.contains(t) || k.phrases.contains(t)
    }
}

@MainActor
private enum KnownCache {
    static var value: (words: Set<String>, phrases: [String])?
    static var revision = -1
    /// Articles, pronouns and other small words: never marked as "already learned".
    static let stopWords: Set<String> = [
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "eines",
        "und", "oder", "aber", "mit", "von", "zu", "zum", "zur", "auf", "aus", "bei", "für", "in", "im", "an", "am",
        "ich", "du", "er", "sie", "es", "wir", "ihr", "sich", "mich", "dich", "uns", "euch", "nicht", "kein", "keine",
        "ist", "sind", "war", "hat", "haben", "sein", "wird", "werden", "wie", "was", "wer", "wo", "als", "auch", "noch", "so",
        "the", "a", "an", "and", "or", "but", "of", "to", "in", "on", "at", "for", "with", "is", "are", "was", "were",
        "he", "she", "it", "we", "they", "you", "his", "her", "its", "not", "this", "that", "be", "have", "has", "had",
        "el", "la", "los", "las", "un", "una", "y", "de", "que", "en", "le", "les", "et", "du", "des", "il", "elle"]
}

/// Answers of the model for ⌘D, kept on disk: the same word in the same sentence is never asked twice.
@MainActor
enum LookupCache {
    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lookups.json")
    }()

    private static var table: [String: VocabEntry] = {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([String: VocabEntry].self, from: data)) ?? [:]
    }()

    static func key(_ phrase: String, _ context: String, _ source: String, _ target: String) -> String {
        [source, target, phrase.lowercased(), context].joined(separator: "|")
    }

    static func get(_ key: String) -> VocabEntry? { table[key] }

    static func put(_ key: String, _ entry: VocabEntry) {
        table[key] = entry
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(table) { try? data.write(to: file, options: .atomic) }
    }
}

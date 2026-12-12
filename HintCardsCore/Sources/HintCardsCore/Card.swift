import Foundation

/// One flashcard. Stored in `<folder>/<lang>.json` (one file per language), e.g. iCloud Drive/Hintline/de.json.
/// Optional grammar fields are filled where they apply (German nouns: article + plural; verbs: forms…).
public struct Card: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var lang: String                 // "de", "en", …
    public var pos: String?                 // noun / verb / adjective / adverb / phrase / …
    public var term: String                 // dictionary form without article: "Haus", "gehen"
    public var article: String?             // der / die / das (German nouns)
    public var plural: String?              // "die Häuser"
    public var forms: String?               // "gehen – ging – ist gegangen", "go – went – gone"
    public var governs: String?             // "warten auf + Akk", "mit + Dat"
    public var meaning: String              // translation / meaning in the reader's language
    public var explanation: String?         // longer note (grammar, idiom, culture…)
    public var kind: String?                // word / idiom / grammar / colloquial / culture / humor
    public var priority: Int?               // 3 ★ worth learning · 2 useful · 1 rare
    public var example: String?             // sentence from the book
    public var exampleTranslation: String?
    public var book: String?
    public var page: Int?
    public var audio: String?               // "audio/<id>-term.m4a" (relative to the folder)
    public var exampleAudio: String?        // "audio/<id>-example.m4a"
    public var image: String?               // "images/<id>.jpg" — a picture for remembering (optional)
    public var created: Date
    /// Last change of the card's content (used when two devices changed the same deck).
    public var modified: Date?

    /// Field names this version knows; other fields found in the file (from a newer version) are kept as they are.
    static let knownKeys: Set<String> = ["id", "lang", "pos", "term", "article", "plural", "forms", "governs", "meaning",
        "explanation", "kind", "priority", "example", "exampleTranslation", "book", "page", "audio", "exampleAudio",
        "image", "created", "modified"]

    public init(id: String = UUID().uuidString, lang: String, pos: String? = nil, term: String,
                article: String? = nil, plural: String? = nil, forms: String? = nil, governs: String? = nil,
                meaning: String, explanation: String? = nil, kind: String? = nil, priority: Int? = nil,
                example: String? = nil, exampleTranslation: String? = nil, book: String? = nil, page: Int? = nil,
                audio: String? = nil, exampleAudio: String? = nil, image: String? = nil, created: Date = Date()) {
        self.id = id; self.lang = lang; self.pos = pos; self.term = term
        self.article = article; self.plural = plural; self.forms = forms; self.governs = governs
        self.meaning = meaning; self.explanation = explanation; self.kind = kind; self.priority = priority
        self.example = example; self.exampleTranslation = exampleTranslation; self.book = book; self.page = page
        self.audio = audio; self.exampleAudio = exampleAudio; self.image = image; self.created = created
    }

    /// "das Haus" for German nouns, otherwise the term.
    public var headword: String {
        if let a = article?.trimmingCharacters(in: .whitespaces), !a.isEmpty { return a + " " + term }
        return term
    }

    /// Longest example shown on a card; longer ones are cut to a window around the word.
    public static let maxExampleLength = 150

    /// Words of the term to look for in the example, most distinctive first ("an die Macht kommen" → "macht", "komm"…).
    var searchKeys: [String] {
        let t = term.lowercased()
        var keys = [t]
        let words = t.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 4 }
        for w in words.sorted(by: { $0.count > $1.count }) {
            keys.append(w.count > 5 ? String(w.prefix(w.count - 2)) : w)
        }
        return keys
    }

    /// The example, or a window of it around the word if it is long (whole paragraphs from older cards).
    public var shortExample: String? {
        guard let ex = example?.trimmingCharacters(in: .whitespacesAndNewlines), !ex.isEmpty else { return nil }
        guard ex.count > Self.maxExampleLength else { return ex }
        let lower = ex.lowercased()
        var center = lower.startIndex
        for key in searchKeys {
            if let r = lower.range(of: key) { center = r.lowerBound; break }
        }
        let half = Self.maxExampleLength / 2
        var start = ex.index(center, offsetBy: -half, limitedBy: ex.startIndex) ?? ex.startIndex
        var end = ex.index(center, offsetBy: half, limitedBy: ex.endIndex) ?? ex.endIndex
        // whole words only
        while start > ex.startIndex, !ex[ex.index(before: start)].isWhitespace { start = ex.index(before: start) }
        while end < ex.endIndex, !ex[end].isWhitespace { end = ex.index(after: end) }
        var cut = String(ex[start..<end]).trimmingCharacters(in: .whitespaces)
        if start > ex.startIndex { cut = "… " + cut }
        if end < ex.endIndex { cut += " …" }
        return cut
    }

    /// Translation of the example — only when the example is shown whole (a cut one would not match it).
    public var shortExampleTranslation: String? {
        guard let ex = example, ex.count <= Self.maxExampleLength else { return nil }
        return exampleTranslation
    }

    /// Example with the term replaced by a gap, for the "recall the word" side.
    public var clozeExample: String? {
        guard let ex = shortExample, !ex.isEmpty else { return nil }
        var result = ex
        let words = term.split(separator: " ").map(String.init).filter { $0.count > 3 }
            .sorted { $0.count > $1.count }
        let candidates = [term] + words
        var replaced = false
        for c in candidates where !c.isEmpty {
            // also catch inflected forms that start with the stem: "Häuser" is not caught, "gehen" → "gehend" is
            let stem = c.count > 5 ? String(c.prefix(c.count - 2)) : c
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: stem) + "\\w*"
            if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                if re.firstMatch(in: result, range: range) != nil {
                    result = re.stringByReplacingMatches(in: result, range: range, withTemplate: "_____")
                    replaced = true
                }
            }
            if replaced { break }
        }
        return result
    }
}

/// Learning state of a card (FSRS memory model).
public struct CardProgress: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case new, learning, review, relearning }
    public var state: State = .new
    public var due: Date = Date()
    public var stability: Double = 0
    public var difficulty: Double = 0
    public var reps: Int = 0
    public var lapses: Int = 0
    public var lastReview: Date?
    /// When this progress was last changed on any device (answer, undo, reset) — the newer one wins.
    public var changed: Date?
    public init() {}
}

/// One answer in the history (for statistics and future tuning of FSRS).
public struct ReviewRecord: Codable, Hashable, Sendable {
    public var card: String
    public var rating: Int          // 1 Again · 2 Hard · 3 Good · 4 Easy
    public var at: Date
    public var ms: Int              // time spent on the card
    public var device: String
}

/// Contents of `<lang>.json`.
public struct DeckFile: Codable, Sendable {
    public var format: Int = 1
    public var lang: String
    public var updated: Date = Date()
    public var cards: [Card] = []
    public var progress: [String: CardProgress] = [:]
    public var history: [ReviewRecord] = []
    /// Deleted card ids and when: so a deletion on one device is not undone by the other's older copy.
    public var deleted: [String: Date]?
    /// History records taken back with "Undo" (keys of ReviewRecord.key).
    public var undone: [String]?
    public init(lang: String) { self.lang = lang }
}


extension ReviewRecord {
    /// Identity of one answer across devices.
    var key: String { card + "|" + String(Int(at.timeIntervalSince1970 * 1000)) + "|" + device }
}

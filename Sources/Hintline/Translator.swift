import Foundation
import HintCardsCore

struct HintSegment: Codable, Hashable {
    var src: String
    var tr: String
}

struct HintNote: Codable, Hashable {
    var term: String
    var explanation: String
    /// grammar / idiom / word / colloquial / culture / humor (optional; older cache entries have none).
    var kind: String? = nil
    /// How worth memorising it is for this reader: 3 — frequent, learn it; 2 — useful; 1 — rare, just understand.
    var priority: Int? = nil
}

/// A word or construction of the paragraph worth a flashcard (the model's "vocab" list).
struct HintVocab: Codable, Hashable {
    var lemma: String                 // dictionary form without article: "ankommen", "Haus"
    var pos: String? = nil
    var article: String? = nil        // der / die / das
    var plural: String? = nil         // "die Häuser"
    var forms: String? = nil          // "ankommen – kam an – ist angekommen"
    var governs: String? = nil        // "warten auf + Akk"
    var surface: String? = nil        // as in the text: "kam … an"
    var meaning: String
    var example: String? = nil        // short exact quote from the paragraph
    var exampleTranslation: String? = nil
    var level: String? = nil          // A1 … C2
    var priority: Int? = nil

    var headword: String {
        if let a = article, !a.isEmpty { return a + " " + lemma }
        return lemma
    }
}

struct HintChunk: Codable, Hashable {
    var segments: [HintSegment]
    var notes: [HintNote]
    /// Which model actually answered and how long it took (shown under the chunk).
    var model: String?
    var seconds: Double?
    /// Words for flashcards (nil in older cached translations).
    var vocab: [HintVocab]? = nil
}

enum TranslatorError: LocalizedError {
    case badURL(String)
    case http(Int, String)
    case badOutput(String)
    case noModel
    case badModelID(String)
    case rateLimited(String, String)
    case unavailable(String, Int, String)
    /// Every model in the chain is paused by a rate limit until this time: nothing is sent.
    case allLimited(Date)
    case insecureURL(String)
    case truncated(String)
    case emptyAnswer(String, String?)
    /// No key for a service that needs one: nothing was sent.
    case noKey(String)
    /// The service refused the key (HTTP 401/403).
    case badKey(String, String)

    /// The key is missing or wrong: retrying will not help until the user changes it.
    var isKeyProblem: Bool {
        switch self {
        case .noKey, .badKey: return true
        default: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .badURL(let u): return L("translator.invalid_server_address", u)
        case .insecureURL(let u): return L("sec.insecure_url", u)
        case .http(let code, let body): return L("translator.the_server_replied", code, body)
        case .badOutput(let s): return L("translator.the_model_returned_an_answer", s)
        case .noModel: return L("translator.no_model_set_open_settings")
        case .badModelID(let m):
            return L("translator.is_a_name_not_a", m)
        case .rateLimited(let m, let msg):
            return L("translator.request_limit_of_model_reached", m, msg)
        case .allLimited(let until):
            let f = DateFormatter()
            f.dateFormat = Calendar.current.isDateInToday(until) ? "HH:mm" : "d MMM HH:mm"
            return L("translator.all_models_hit_googles_limit", f.string(from: until))
        case .unavailable(let m, let code, let msg):
            return L("translator.model_is_unavailable_now", m, code, msg)
        case .truncated(let m):
            return L("translator.the_answer_of_was_cut", m)
        case .emptyAnswer(let m, let reason):
            return L("translator.returned_an_empty_answer_finish", m, reason ?? "—")
        case .noKey(let service):
            return L("translator.no_key", service)
        case .badKey(let service, let msg):
            return L("translator.bad_key", service, msg)
        }
    }
}

/// What a backend returned for one request.
struct Completion {
    var text: String
    var finishReason: String?
    var model: String
    var logID: UUID
}

/// Builds the interlinear-reading prompt, calls the model, validates the answer.
struct HintTranslator {
    let config: TranslatorConfig

    static let promptVersion = "v2"

    /// Cache keys for a chunk: the current one first, then older ones that may still hold a translation.
    static func cacheKeys(_ text: String, source: Language, target: Language) -> (current: String, legacy: String) {
        let d = UserDefaults.standard
        let level = MyLanguages.level(for: source.code)
        let detail = d.string(forKey: Defaults.notesDetail) ?? "detailed"
        return (TranslationCache.key(promptVersion, source.code, target.code, level, detail, text),
                TranslationCache.key("v1", source.code, target.code, text))
    }

    /// What the "notes" must contain: everything a reader at the chosen level would stumble over.
    static func notesRule(number: Int, explainIn: String, sourceName: String, sourceCode: String) -> String {
        let d = UserDefaults.standard
        let level = MyLanguages.promptLevel(for: sourceCode)
        let others = MyLanguages.otherLanguagesLine(except: sourceCode)
        let detailed = (d.string(forKey: Defaults.notesDetail) ?? "detailed") == "detailed"
        let count = detailed
            ? "Be generous: usually 4–10 notes for a normal paragraph, up to 12 for a long or difficult one"
            : "Keep it short: 0–4 notes, only the hardest points"
        return """
        \(number). "notes": explanations in \(explainIn) for a reader of \(sourceName) at CEFR level \(level) \
        reading a text written for native speakers. Cover everything in this passage such a reader would likely \
        not understand or not notice: grammar beyond \(level) (e.g. subjunctive/Konjunktiv, participle phrases, \
        passive forms, unusual word order, literary tenses), rare or bookish words, idioms and set phrases, \
        proverbs and sayings, colloquial, slang or regional words, jokes, irony and wordplay, \
        cultural or historical references. Each note: "term" exactly as it appears in the text; \
        "explanation": what it means here, plus the dictionary form (article and plural for nouns, infinitive \
        for verbs) or how the construction is built; "kind": one of grammar, idiom, word, colloquial, culture, humor; \
        "priority": how worth memorising it is for THIS reader at \(level): 3 = frequent in modern everyday \
        and written language and not yet known at this level (learn it), 2 = useful, 1 = rare, bookish, \
        dated or a one-off (enough to understand here). \(others) \
        \(count). Do not repeat what the unit translations already make obvious.
        """
    }

    /// What the "vocab" list must contain: words and constructions of the passage worth a flashcard.
    static func vocabRule(number: Int, explainIn: String, sourceName: String, sourceCode: String) -> String {
        let level = MyLanguages.promptLevel(for: sourceCode)
        return """
        \(number). "vocab": up to 8 entries for the reader's flashcards — words and constructions of THIS passage \
        worth learning for a reader of \(sourceName) at CEFR level \(level): everything above \(level) that is useful \
        in modern language, and ALWAYS, even when simpler: separable-prefix verbs (also when split across the \
        sentence), strong and irregular verbs, verbs with a fixed preposition or case, reflexive verbs, nouns with \
        an unexpected gender or plural; for English, phrasal verbs and irregular forms. Skip names, numbers and \
        words such a reader surely knows. Each entry: "lemma" — dictionary form WITHOUT article (infinitive for \
        verbs, separable verbs joined, e.g. "ankommen"); "pos" — noun, verb, adjective, adverb, phrase or other; \
        "article" — der, die or das for German nouns, otherwise ""; "plural" — e.g. "die Häuser", or ""; \
        "forms" — principal parts with auxiliary, e.g. "ankommen – kam an – ist angekommen", "go – went – gone", \
        or ""; "governs" — e.g. "warten auf + Akk", "helfen + Dat", or ""; "surface" — exactly as in the text, \
        split parts joined with " … " (e.g. "kam … an"); "meaning" — in \(explainIn), fitting this context; \
        "example" — a SHORT exact quote from the passage (at most 12 words) that contains the word, split parts \
        joined with " … " if needed; "exampleTranslation" — that quote in \(explainIn); "level" — CEFR estimate \
        A1–C2; "priority" — 3, 2 or 1 as for notes.
        """
    }

    static let vocabSchema: [String: Any] = [
        "type": "object",
        "properties": ["vocab": HintTranslator.jsonSchemaVocabItems],
        "required": ["vocab"],
    ]

    static let jsonSchemaVocabItems: [String: Any] = [
        "type": "array",
        "items": [
            "type": "object",
            "properties": [
                "lemma": ["type": "string"], "pos": ["type": "string"], "article": ["type": "string"],
                "plural": ["type": "string"], "forms": ["type": "string"], "governs": ["type": "string"],
                "surface": ["type": "string"], "meaning": ["type": "string"], "example": ["type": "string"],
                "exampleTranslation": ["type": "string"], "level": ["type": "string"], "priority": ["type": "integer"],
            ],
            "required": ["lemma", "meaning", "example"],
        ],
    ]

    /// Word list for a paragraph translated earlier (before the "vocab" list existed): one short request.
    func vocabulary(for text: String, from source: Language, to target: Language) async throws -> [HintVocab] {
        guard config.hasModel else { throw TranslatorError.noModel }
        let explainIn = target.level.map { "simple " + Self.sourceName(source) + " at level " + $0 } ?? target.english
        let system = """
        You are a lexicographer preparing flashcards for a learner whose native language is \(target.english).
        \(Self.vocabRule(number: 1, explainIn: explainIn, sourceName: Self.sourceName(source), sourceCode: source.code))
        2. Output ONLY a JSON object {"vocab":[{"lemma":"...","pos":"...","article":"...","plural":"...","forms":"...","governs":"...","surface":"...","meaning":"...","example":"...","exampleTranslation":"...","level":"B2","priority":2}]}
        """
        let user = Self.userPrompt(text, source: source, target: target)
        let answer = try await complete(system: system, user: user, schema: Self.vocabSchema)
        var s = answer.text
        if let r = s.range(of: "</think>") { s = String(s[r.upperBound...]) }
        guard let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}"), start < end,
              let data = String(s[start...end]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            await logProblem(answer.logID, L("translator.word_list_could_not_be"))
            throw TranslatorError.badOutput(L("translator.word_list_could_not_be"))
        }
        return Self.parseVocab(obj)
    }

    static func parseVocab(_ obj: [String: Any]) -> [HintVocab] {
        let raw = (obj["vocab"] ?? obj["vocabulary"] ?? obj["words"]) as? [[String: Any]] ?? []
        return raw.compactMap { d in
            func f(_ k: String) -> String? {
                guard let v = (d[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
                return v
            }
            guard var lemma = f("lemma") ?? f("term") ?? f("word"), let meaning = f("meaning") ?? f("translation")
            else { return nil }
            let article = f("article")?.lowercased()
            if let a = article, lemma.lowercased().hasPrefix(a + " ") { lemma = String(lemma.dropFirst(a.count + 1)) }
            let priority = (d["priority"] as? Int) ?? (d["priority"] as? String).flatMap { Int($0) }
            return HintVocab(lemma: lemma, pos: f("pos")?.lowercased(), article: article, plural: f("plural"),
                              forms: f("forms"), governs: f("governs"), surface: f("surface"), meaning: meaning,
                              example: f("example"), exampleTranslation: f("exampleTranslation"),
                              level: f("level")?.uppercased(), priority: priority.map { min(max($0, 1), 3) })
        }
    }

    func translate(_ text: String, from source: Language, to target: Language) async throws -> HintChunk {
        guard config.hasModel else { throw TranslatorError.noModel }
        let started = Date()
        let system = Self.systemPrompt(source: source, target: target)
        var user = Self.userPrompt(text, source: source, target: target)
        var lastProblem = ""

        for attempt in 0..<2 {
            try Task.checkCancellation()
            let answer = try await complete(system: system, user: user)

            if let reason = answer.finishReason?.lowercased(), reason.contains("length") || reason.contains("max_tokens") {
                await logProblem(answer.logID, L("translator.answer_cut_by_length"))
                throw TranslatorError.truncated(answer.model)
            }
            if answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await logProblem(answer.logID, L("translator.empty_answer"))
                throw TranslatorError.emptyAnswer(answer.model, answer.finishReason)
            }
            if var chunk = Self.parse(answer.text), !chunk.segments.isEmpty {
                let cov = Self.coverage(chunk, of: text)
                if cov >= 0.8 || attempt == 1 {
                    chunk.model = answer.model
                    chunk.seconds = Date().timeIntervalSince(started)
                    return chunk
                }
                lastProblem = L("translator.only_of_the_text_came", Int(cov * 100))
            } else {
                lastProblem = L("translator.the_answer_is_not_json")
            }
            await logProblem(answer.logID, lastProblem + (attempt == 0 ? L("translator.repeating_the_request") : ""))
            user += "\n\nIMPORTANT: your previous answer was invalid or skipped parts of the passage. "
                + "Return ONLY the JSON object, and make the \"src\" fields cover the WHOLE passage word for word."
        }
        throw TranslatorError.badOutput(lastProblem)
    }

    // MARK: Dictionary lookup for the word list

    static let lookupSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "term": ["type": "string"],
            "translation": ["type": "string"],
            "note": ["type": "string"],
            "pos": ["type": "string"],
            "article": ["type": "string"],
            "plural": ["type": "string"],
            "forms": ["type": "string"],
            "governs": ["type": "string"],
        ],
        "required": ["term", "translation", "note", "pos"],
    ]

    /// Dictionary form and translation of a word or phrase the reader selected.
    func lookup(_ phrase: String, context: String, from source: Language, to target: Language) async throws -> VocabEntry {
        guard config.hasModel else { throw TranslatorError.noModel }
        let lang = source.code == "auto" ? "the language of the context" : source.english
        let explainIn = target.level.map { "simple " + lang + " at CEFR level " + $0 + " (the same language, NOT a translation)" }
            ?? target.english
        let role = target.isSimplified
            ? "a learner's dictionary for a learner of " + lang
            : "a bilingual dictionary for a learner whose native language is " + target.english
        let translationRule = target.isSimplified
            ? "a short explanation of the meaning in this context, written in " + explainIn + ", in easy words"
            : "a short translation into " + explainIn + " that fits this context"
        let system = """
        You are \(role). \
        For a word or phrase in \(lang) and the sentence it came from, return ONLY a JSON object \
        {"term":"...","translation":"...","note":"...","pos":"...","article":"...","plural":"...","forms":"...","governs":"..."} where:
        - "term": the dictionary form in the original language WITHOUT article (nouns in the nominative singular, \
        verbs in the infinitive, separable verbs joined, set phrases kept as phrases);
        - "pos": one of noun, verb, adjective, adverb, preposition, conjunction, pronoun, phrase, other;
        - "article": for German nouns der, die or das (for nouns used only in the plural: die); otherwise "";
        - "plural": for nouns the plural with article, e.g. "die Häuser" ("" if there is none or for non-German);
        - "forms": for verbs the principal parts with the auxiliary, e.g. "gehen – ging – ist gegangen" or \
        "go – went – gone"; for adjectives with irregular comparison e.g. "gut – besser – am besten"; otherwise "";
        - "governs": the case or preposition the word requires, e.g. "warten auf + Akk", "helfen + Dat", or "";
        - "translation": \(translationRule);
        - "note": at most one short line in \(explainIn) on grammar or usage, or "" if nothing is needed.
        """
        let user = "Word or phrase: \(phrase)\nContext: \(context.isEmpty ? phrase : context)"
        let answer = try await complete(system: system, user: user, schema: Self.lookupSchema)
        var s = answer.text
        if let r = s.range(of: "</think>") { s = String(s[r.upperBound...]) }
        guard let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}"), start < end,
              let data = String(s[start...end]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tr = obj["translation"] as? String, !tr.isEmpty else {
            await logProblem(answer.logID, L("translator.dictionary_answer_could_not_be"))
            throw TranslatorError.badOutput(L("translator.dictionary_answer_could_not_be"))
        }
        let term = (obj["term"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? phrase
        func field(_ k: String) -> String? {
            guard let v = (obj[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            return v
        }
        var entry = VocabEntry(term: term, translation: tr, note: obj["note"] as? String ?? "",
                               sourceLang: source.code, targetLang: target.code)
        entry.pos = field("pos")?.lowercased()
        entry.article = field("article")?.lowercased()
        entry.plural = field("plural")
        entry.forms = field("forms")
        entry.governs = field("governs")
        // the model sometimes repeats the article in the term: "das Haus" → "Haus"
        if let a = entry.article, entry.term.lowercased().hasPrefix(a + " ") {
            entry.term = String(entry.term.dropFirst(a.count + 1))
        }
        return entry
    }

    // MARK: Prompt

    /// Name of the book's language for prompts.
    static func sourceName(_ source: Language) -> String {
        source.code == "auto" ? "the language of the passage" : source.english
    }

    static func systemPrompt(source: Language, target: Language) -> String {
        if let level = target.level { return simplifiedPrompt(source: source, level: level) }
        return """
        You prepare bilingual interlinear reading texts: every short phrase of the original is followed by its translation. \
        The reader is a native speaker of \(target.english) who is learning \(sourceName(source)).

        Task: split the passage into consecutive short units of meaning (usually 2–7 words: a phrase, \
        a short clause, an idiom) and translate every unit into \(target.english).

        Rules:
        1. The "src" fields, joined in order with single spaces, must reproduce the passage exactly: \
        the same words, order and punctuation. Never skip, merge, reorder, correct or summarise anything.
        2. "tr" is the translation of that unit into \(target.english): close to the original wording, \
        but grammatical and correct in the context of the whole passage.
        3. For idioms, separable or phrasal verbs and figurative expressions, give the real meaning and then \
        the literal sense in parentheses, marked with the \(target.english) abbreviation for "literally" \
        (Russian "букв.", German "wörtl.", English "lit.").
        4. Keep names as they are. Attach lone punctuation marks to a neighbouring unit.
        \(notesRule(number: 5, explainIn: target.english, sourceName: sourceName(source), sourceCode: source.code))
        \(vocabRule(number: 6, explainIn: target.english, sourceName: sourceName(source), sourceCode: source.code))
        7. Output ONLY a JSON object of the form \
        {"segments":[{"src":"...","tr":"..."}],"notes":[{"term":"...","explanation":"...","kind":"...","priority":2}],\
        "vocab":[{"lemma":"...","pos":"...","article":"...","plural":"...","forms":"...","governs":"...","surface":"...",\
        "meaning":"...","example":"...","exampleTranslation":"...","level":"B2","priority":2}]}
        """
    }

    /// Same-language mode: explain the original in simpler words of the same language at a CEFR level,
    /// so the learner keeps thinking in that language instead of switching to the native one.
    static func simplifiedPrompt(source: Language, level: String) -> String {
        let lang = sourceName(source)
        return """
        You prepare reading texts for a learner of \(lang) at CEFR level \(level), in the interlinear reading format, \
        but WITHOUT translating into another language: every explanation is written in \(lang) itself, \
        in simple words that a \(level) learner understands (like explaining to a child).

        Task: split the passage into consecutive short units of meaning (usually 2–7 words: a phrase, \
        a short clause, an idiom) and give for each unit a simpler \(lang) version or explanation.

        Rules:
        1. The "src" fields, joined in order with single spaces, must reproduce the passage exactly: \
        the same words, order and punctuation. Never skip, merge, reorder, correct or summarise anything.
        2. "tr" is a short paraphrase of that unit in simple \(lang) at level \(level): everyday words, \
        simple grammar (for German, e.g. Perfekt instead of Präteritum, no long participle phrases), \
        the same meaning in this context. NEVER use any other language in "tr".
        3. If a unit is already easy for a \(level) learner, leave "tr" empty (""), so the text stays readable.
        4. For idioms, figurative or rare words, explain the meaning plainly, e.g. "= ..." or "bedeutet: ..." \
        in \(lang) (in English: "means: ...").
        5. Keep names as they are. Attach lone punctuation marks to a neighbouring unit.
        \(notesRule(number: 6, explainIn: "simple " + lang + " at level " + level, sourceName: lang, sourceCode: source.code))
        \(vocabRule(number: 7, explainIn: "simple " + lang + " at level " + level, sourceName: lang, sourceCode: source.code))
        8. Output ONLY a JSON object of the form \
        {"segments":[{"src":"...","tr":"..."}],"notes":[{"term":"...","explanation":"...","kind":"...","priority":2}],\
        "vocab":[{"lemma":"...","pos":"...","article":"...","plural":"...","forms":"...","governs":"...","surface":"...",\
        "meaning":"...","example":"...","exampleTranslation":"...","level":"B2","priority":2}]}
        """
    }

    static func userPrompt(_ text: String, source: Language, target: Language) -> String {
        let targetName = target.level.map { "simple " + sourceName(source) + ", CEFR level " + $0 + " (same language)" }
            ?? target.english
        return """
        Source language: \(source.english). Target: \(targetName).
        Passage:
        <<<
        \(text)
        >>>
        """
    }

    static let jsonSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "segments": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": ["src": ["type": "string"], "tr": ["type": "string"]],
                    "required": ["src", "tr"],
                ],
            ],
            "notes": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": ["term": ["type": "string"], "explanation": ["type": "string"],
                                   "kind": ["type": "string"], "priority": ["type": "integer"]],
                    "required": ["term", "explanation"],
                ],
            ],
            "vocab": HintTranslator.jsonSchemaVocabItems,
        ],
        "required": ["segments", "notes"],
    ]

    // MARK: Parsing (tolerant to slightly different key names and to extra text around the JSON)

    static func parse(_ raw: String) -> HintChunk? {
        var s = raw
        if let r = s.range(of: "</think>") { s = String(s[r.upperBound...]) }
        guard let start = s.firstIndex(of: "{"), let end = s.lastIndex(of: "}"), start < end else { return nil }
        let json = String(s[start...end])
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let rawSegments = (obj["segments"] ?? obj["units"] ?? obj["chunks"]) as? [[String: Any]] ?? []
        let segments: [HintSegment] = rawSegments.compactMap { d in
            guard let src = (d["src"] ?? d["source"] ?? d["original"]) as? String else { return nil }
            let tr = (d["tr"] ?? d["translation"] ?? d["target"]) as? String ?? ""
            return HintSegment(src: src, tr: tr)
        }
        let rawNotes = obj["notes"] as? [[String: Any]] ?? []
        let notes: [HintNote] = rawNotes.compactMap { d in
            guard let term = (d["term"] ?? d["word"]) as? String,
                  let ex = (d["explanation"] ?? d["note"] ?? d["meaning"]) as? String else { return nil }
            let priority = (d["priority"] as? Int) ?? (d["priority"] as? String).flatMap { Int($0) }
            return HintNote(term: term, explanation: ex, kind: (d["kind"] ?? d["type"]) as? String,
                             priority: priority.map { min(max($0, 1), 3) })
        }
        let vocab = parseVocab(obj)
        return HintChunk(segments: segments, notes: notes, model: nil, seconds: nil, vocab: vocab.isEmpty ? nil : vocab)
    }

    /// Share of the passage's letters that came back in "src" (detects skipped text).
    static func coverage(_ chunk: HintChunk, of text: String) -> Double {
        func letters(_ s: String) -> Int { s.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count }
        let original = letters(text)
        guard original > 0 else { return 1 }
        let got = letters(chunk.segments.map(\.src).joined())
        return Double(min(got, original)) / Double(max(got, original))
    }

    // MARK: Backends

    private func complete(system: String, user: String,
                          schema: [String: Any] = HintTranslator.jsonSchema) async throws -> Completion {
        switch config.backend {
        case .ollama:
            return try await ollama(system: system, user: user, withThinkFlag: config.disableThinking, schema: schema)
        case .openAI:
            // Tries that may go out right now come first (in your order), then the one free soonest.
            let steps = config.steps
            var waits: [(step: TranslatorConfig.Step, wait: TimeInterval)] = []
            for st in steps {
                let w = await RateLimiter.shared.waitTime(for: st.limiterKey, rpm: config.rpmLimit)
                waits.append((step: st, wait: w))
            }
            let ready = waits.filter { $0.wait <= 0 }.map(\.step)
            // a model blocked for long (e.g. its daily quota is used up) is skipped, not waited for
            let later = waits.filter { $0.wait > 0 && $0.wait <= 75 }.sorted { $0.wait < $1.wait }.map(\.step)
            // Everything paused for longer than a short per-minute wait: send nothing, report when to resume.
            if ready.isEmpty, let soonest = waits.map(\.wait).min(), soonest > 75 {
                throw TranslatorError.allLimited(Date().addingTimeInterval(soonest))
            }
            let chain = ready + later
            if chain.isEmpty, let soonest = waits.map(\.wait).min() {
                throw TranslatorError.allLimited(Date().addingTimeInterval(soonest))
            }
            var lastError: Error = TranslatorError.noModel
            for (i, step) in chain.enumerated() {
                let isLast = i == chain.count - 1
                do {
                    // With backups left, do not wait out a 429: switch to the next model at once.
                    return try await openAI(step: step, system: system, user: user,
                                            jsonMode: config.jsonMode, effort: config.reasoningEffort,
                                            waitOnRateLimit: isLast)
                } catch TranslatorError.rateLimited(let m, let msg) where !isLast {
                    lastError = TranslatorError.rateLimited(m, msg)
                    continue
                } catch TranslatorError.unavailable(let m, let code, let msg) where !isLast {
                    // overloaded (5xx) or silent for too long: let this model rest, try the next one
                    await RateLimiter.shared.block(step.limiterKey, until: Date().addingTimeInterval(code == 0 ? 180 : 60))
                    lastError = TranslatorError.unavailable(m, code, msg)
                    continue
                } catch let e as TranslatorError where e.isKeyProblem && !isLast {
                    // no key or a wrong key here: another service in the list may still have one
                    lastError = e
                    continue
                } catch TranslatorError.rateLimited {
                    // The last model is limited too: one request per model is enough, stop here.
                    break
                }
            }
            if case .unavailable? = lastError as? TranslatorError { throw lastError }
            if let e = lastError as? TranslatorError, e.isKeyProblem { throw e }
            var soonest = Double.infinity
            for st in chain {
                let w = await RateLimiter.shared.waitTime(for: st.limiterKey, rpm: config.rpmLimit)
                soonest = min(soonest, w)
            }
            throw TranslatorError.allLimited(Date().addingTimeInterval(soonest.isFinite ? max(soonest, 30) : 60))
        }
    }

    private func ollama(system: String, user: String, withThinkFlag: Bool,
                        schema: [String: Any]) async throws -> Completion {
        var body: [String: Any] = [
            "model": config.model,
            "stream": false,
            "format": schema,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "options": ["temperature": config.temperature, "num_ctx": 8192],
        ]
        if withThinkFlag { body["think"] = false }

        let r = try await post(path: "/api/chat", body: body, baseURL: config.baseURL, bearer: nil,
                               limiterKey: config.model, displayName: config.model, waitOnRateLimit: true)
        if r.status == 400, withThinkFlag, r.text.lowercased().contains("think") {
            // Older Ollama or a model without a thinking mode: repeat without the flag.
            return try await ollama(system: system, user: user, withThinkFlag: false, schema: schema)
        }
        guard r.status == 200 else { throw TranslatorError.http(r.status, String(r.text.prefix(300))) }
        let obj = try JSONSerialization.jsonObject(with: r.data) as? [String: Any]
        let message = obj?["message"] as? [String: Any]
        return Completion(text: message?["content"] as? String ?? "",
                          finishReason: obj?["done_reason"] as? String,
                          model: config.model, logID: r.logID)
    }

    /// A server on this Mac (Ollama, LM Studio) needs no key.
    static func isLocal(_ baseURL: String) -> Bool {
        guard let host = URL(string: baseURL)?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".local")
    }

    /// "Google AI Studio" for the main Google service, the user's name for the others.
    static func serviceName(_ e: TranslatorConfig.Endpoint) -> String {
        if e.baseURL.contains("generativelanguage.googleapis.com") { return "Google AI Studio" }
        if !e.name.isEmpty { return e.name }
        return URL(string: e.baseURL)?.host ?? e.baseURL
    }

    private func openAI(step: TranslatorConfig.Step, system: String, user: String,
                        jsonMode: Bool, effort requested: String, waitOnRateLimit: Bool) async throws -> Completion {
        let model = step.model
        let name = step.displayName
        // a model that once refused "reasoning_effort" is not asked with it again
        let effort = ModelQuirks.acceptsEffort(step.limiterKey) ? requested : ""
        var body: [String: Any] = [
            "model": model,
            "temperature": config.temperature,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
        ]
        if jsonMode { body["response_format"] = ["type": "json_object"] }
        if !effort.isEmpty { body["reasoning_effort"] = effort }
        if config.maxTokens > 0 { body["max_tokens"] = config.maxTokens }

        let key = step.endpoint.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // A service on the internet without a key would only answer 401: say so without sending.
        if key.isEmpty, !Self.isLocal(step.endpoint.baseURL) {
            throw TranslatorError.noKey(Self.serviceName(step.endpoint))
        }
        let r = try await post(path: "/chat/completions", body: body, baseURL: step.endpoint.baseURL,
                               bearer: key.isEmpty ? nil : key,
                               limiterKey: step.limiterKey, displayName: name, waitOnRateLimit: waitOnRateLimit)
        let lower = r.text.lowercased()

        if r.status == 400 {
            // Parameters this model does not accept: drop them one by one and try again.
            if !effort.isEmpty, lower.contains("reasoning") || lower.contains("thinking") {
                ModelQuirks.rememberNoEffort(step.limiterKey)
                await logProblem(r.logID, L("translator.the_model_does_not_accept"))
                return try await openAI(step: step, system: system, user: user,
                                        jsonMode: jsonMode, effort: "", waitOnRateLimit: waitOnRateLimit)
            }
            if jsonMode, lower.contains("response_format") || lower.contains("json") {
                await logProblem(r.logID, L("translator.the_model_does_not_accept_2"))
                return try await openAI(step: step, system: system, user: user,
                                        jsonMode: false, effort: effort, waitOnRateLimit: waitOnRateLimit)
            }
            if r.text.contains("not a valid model ID") { throw TranslatorError.badModelID(name) }
        }
        if r.status == 429 { throw TranslatorError.rateLimited(name, Self.shortMessage(r.data, r.text)) }
        if r.status == 401 || r.status == 403 {
            throw TranslatorError.badKey(Self.serviceName(step.endpoint), Self.shortMessage(r.data, r.text))
        }
        if (500...599).contains(r.status) { throw TranslatorError.unavailable(name, r.status, Self.shortMessage(r.data, r.text)) }
        guard r.status == 200 else { throw TranslatorError.http(r.status, Self.shortMessage(r.data, r.text)) }

        let obj = try JSONSerialization.jsonObject(with: r.data) as? [String: Any]
        if let err = obj?["error"] as? [String: Any] {   // OpenRouter can answer 200 with an error body
            let code = err["code"] as? Int ?? 0
            let msg = err["message"] as? String ?? r.text
            if code == 429 { throw TranslatorError.rateLimited(name, msg) }
            throw TranslatorError.http(code, msg)
        }
        let choice = (obj?["choices"] as? [[String: Any]])?.first
        let message = choice?["message"] as? [String: Any]
        return Completion(text: Self.contentText(message?["content"]),
                          finishReason: choice?["finish_reason"] as? String,
                          model: name, logID: r.logID)
    }

    /// "content" is normally a string, but some servers send a list of parts.
    static func contentText(_ content: Any?) -> String {
        if let s = content as? String { return s }
        if let parts = content as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined()
        }
        return ""
    }

    static func shortMessage(_ data: Data, _ text: String) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
            if let meta = err["metadata"] as? [String: Any], let raw = meta["raw"] as? String {
                return String((msg + ": " + raw).prefix(300))
            }
            return String(msg.prefix(300))
        }
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],   // Gemini sometimes wraps errors in a list
           let err = arr.first?["error"] as? [String: Any], let msg = err["message"] as? String {
            return String(msg.prefix(300))
        }
        return String(text.prefix(300))
    }

    // MARK: HTTP with logging and retries

    struct PostResult {
        var status: Int
        var data: Data
        var text: String
        var logID: UUID
    }

    /// How long to wait for an answer before trying the next model. A local server (Ollama on this Mac)
    /// may legitimately think for minutes, so it gets the old long limit.
    static func answerTimeout(for url: URL) -> TimeInterval {
        let host = url.host?.lowercased() ?? ""
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) ? 600 : 90
    }

    private func post(path: String, body: [String: Any], baseURL: String, bearer: String?,
                      limiterKey: String, displayName: String, waitOnRateLimit: Bool) async throws -> PostResult {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + path) else { throw TranslatorError.badURL(base) }
        let bodyData = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
        let timeout = Self.answerTimeout(for: url)
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer, !bearer.isEmpty {
            // the key goes only over https (or http to this computer)
            guard KeyPolicy.mayCarryKey(url) else { throw TranslatorError.insecureURL(base) }
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = bodyData
        let bodyText = String(decoding: bodyData, as: UTF8.self)

        // Free models are often rate-limited or overloaded (429, 5xx): wait and try again.
        let delays: [Double] = [5, 15, 30, 60]
        var attempt = 0
        while true {
            // Stay under the per-model requests-per-minute limit instead of running into 429.
            let rpm = config.backend == .openAI ? config.rpmLimit : 0
            let pause = await RateLimiter.shared.waitTime(for: limiterKey, rpm: rpm)
            if pause > 75 {
                // blocked for long meanwhile: never sleep for hours inside a request
                if waitOnRateLimit { throw TranslatorError.allLimited(Date().addingTimeInterval(pause)) }
                throw TranslatorError.rateLimited(displayName, L("translator.model_blocked_long"))
            }
            if pause > 0 {
                // each request has its own line, so one finishing does not erase another one's status
                let wait = await RequestStatus.begin(.limit(displayName), until: Date().addingTimeInterval(pause))
                defer { RequestStatus.end(wait) }
                try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000))
            }
            await RateLimiter.shared.record(limiterKey)
            let started = Date()
            var entry = LogEntry(backend: config.backend.rawValue, model: displayName,
                                 url: url.absoluteString, requestBody: bodyText)
            let result: (Data, URLResponse)
            let waiting = await RequestStatus.begin(.answer(displayName), until: started.addingTimeInterval(timeout))
            do {
                // a task of its own, so "Не ждать" in the waiting line can stop just this request
                let call = Task { try await URLSession.shared.data(for: request) }
                await RequestStatus.setCancel(waiting) { call.cancel() }
                result = try await withTaskCancellationHandler { try await call.value } onCancel: { call.cancel() }
                RequestStatus.end(waiting)
            } catch {
                RequestStatus.end(waiting)
                entry.seconds = Date().timeIntervalSince(started)
                if await RequestStatus.wasSkipped(waiting) {
                    // the reader did not want to wait: like a silent model, the next one in the queue is asked
                    let msg = L("translator.skipped_by_reader", Int(entry.seconds))
                    entry.problem = msg
                    _ = await logRequest(entry)
                    throw TranslatorError.unavailable(displayName, 0, msg)
                }
                if (error as? URLError)?.code == .timedOut {
                    // silent for too long: count it like an overloaded model, so the next one is tried
                    let msg = L("translator.no_answer_within", Int(timeout))
                    entry.problem = msg
                    _ = await logRequest(entry)
                    throw TranslatorError.unavailable(displayName, 0, msg)
                }
                entry.problem = L("translator.network_error", error.localizedDescription)
                _ = await logRequest(entry)
                throw error
            }
            let (data, response) = result
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let text = String(decoding: data, as: UTF8.self)

            entry.status = status
            entry.seconds = Date().timeIntervalSince(started)
            entry.responseBody = String(text.prefix(60_000))
            Self.fillMeta(&entry, data)
            if status != 200 { entry.problem = "HTTP \(status): " + Self.shortMessage(data, text) }
            let logID = await logRequest(entry)

            // Respect the server's own "Retry-After" hint when it gives one.
            let hinted = (http?.value(forHTTPHeaderField: "Retry-After")).flatMap(Double.init)
            if status == 429 {
                // Do not ask this model again before its pause is over: daily quota → midnight Pacific,
                // per-minute → the delay Google names (retryDelay / "retry in …s"), else a minute.
                let pause = Self.rateLimitPause(text: text, retryAfter: hinted)
                await RateLimiter.shared.block(limiterKey, until: pause.until)
                await logProblem(logID, pause.daily
                                 ? L("translator.the_models_daily_limit_is")
                                 : L("translator.per_minute_limit_pause_s", Int(pause.until.timeIntervalSinceNow.rounded())))
                return PostResult(status: status, data: data, text: text, logID: logID)
            }
            let retryable = waitOnRateLimit && (status == 408 || (500...599).contains(status))
            if !retryable || attempt >= delays.count {
                return PostResult(status: status, data: data, text: text, logID: logID)
            }
            if status != 429 {
                let wait = min(max(hinted ?? delays[attempt], 1), 120)
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
            attempt += 1
        }
    }

    /// How long a model must rest after a 429, read from Google's error body.
    static func rateLimitPause(text: String, retryAfter: Double?) -> (until: Date, daily: Bool) {
        let lower = text.lowercased()
        if lower.contains("perday") || lower.contains("per_day") || lower.contains("daily") || lower.contains("per day") {
            return (RateLimiter.nextPacificMidnight(), true)
        }
        var seconds = retryAfter
        for pattern in [#""retryDelay"\s*:\s*"([0-9.]+)s""#, #"retry in ([0-9.]+)\s*s"#] {
            if seconds == nil,
               let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let r = Range(m.range(at: 1), in: text) {
                seconds = Double(text[r])
            }
        }
        let wait = min(max((seconds ?? 60) + 2, 10), 3600)
        return (Date().addingTimeInterval(wait), false)
    }

    /// Token counts and finish reason, for the log (OpenAI-style and Ollama answers).
    private static func fillMeta(_ entry: inout LogEntry, _ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let usage = obj["usage"] as? [String: Any] {
            entry.promptTokens = usage["prompt_tokens"] as? Int
            entry.outputTokens = usage["completion_tokens"] as? Int
            let details = usage["completion_tokens_details"] as? [String: Any]
            entry.reasoningTokens = details?["reasoning_tokens"] as? Int
        }
        if let choice = (obj["choices"] as? [[String: Any]])?.first {
            entry.finishReason = choice["finish_reason"] as? String
        }
        if let prompt = obj["prompt_eval_count"] as? Int { entry.promptTokens = prompt }
        if let output = obj["eval_count"] as? Int { entry.outputTokens = output }
        if let reason = obj["done_reason"] as? String { entry.finishReason = reason }
    }

    // MARK: Connection test / model list

    static func listModels(config: TranslatorConfig) async throws -> [String] {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let path = config.backend == .ollama ? "/api/tags" : "/models"
        guard let url = URL(string: base + path) else { throw TranslatorError.badURL(base) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        if !config.apiKey.isEmpty {
            guard KeyPolicy.mayCarryKey(url) else { throw TranslatorError.insecureURL(base) }
            request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw TranslatorError.http(status, shortMessage(data, String(decoding: data, as: UTF8.self)))
        }
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let items = (obj?["models"] ?? obj?["data"]) as? [[String: Any]] ?? []
        // Ollama lists models under "name"; OpenAI-style APIs need the "id"
        // (OpenRouter's "name" is a display title such as "Google: Gemma … (free)").
        let key = config.backend == .ollama ? "name" : "id"
        let ids = items.compactMap { ($0[key] as? String)?.replacingOccurrences(of: "models/", with: "") }.sorted()
        // Free models first: they are what you usually pick on OpenRouter.
        return ids.filter { $0.hasSuffix(":free") } + ids.filter { !$0.hasSuffix(":free") }
    }
}

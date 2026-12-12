import Foundation
import HintCardsCore

/// Kinds of explanations the model writes under a paragraph and which of them
/// the button "Всё в словарь" takes (chosen in Settings → Словарь).
enum NoteKinds {
    static let all: [(id: String, title: String)] = [
        ("grammar", L("common.grammar")),
        ("idiom", L("common.idiom")),
        ("word", L("common.word")),
        ("colloquial", L("common.colloquial")),
        ("culture", L("common.culture")),
        ("humor", L("common.humour")),
    ]
    static let defaultsKey = "bulkNoteKinds"
    static let defaultSelection = "grammar,idiom,word,colloquial"

    static func title(_ kind: String?) -> String? {
        guard let k = kind?.lowercased() else { return nil }
        return all.first { $0.id == k }?.title
    }

    static var selected: Set<String> {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? defaultSelection
        return Set(raw.split(separator: ",").map { String($0) })
    }

    static func isSelected(_ id: String) -> Bool { selected.contains(id) }

    static func set(_ id: String, _ on: Bool) {
        var s = selected
        if on { s.insert(id) } else { s.remove(id) }
        UserDefaults.standard.set(all.map(\.id).filter { s.contains($0) }.joined(separator: ","), forKey: defaultsKey)
    }

    /// Lowest priority the bulk button takes: 1 — everything, 2 — useful and frequent, 3 — only "learn it".
    static let minPriorityKey = "bulkMinPriority"
    static var minPriority: Int {
        let v = UserDefaults.standard.integer(forKey: minPriorityKey)
        return v == 0 ? 2 : v
    }

    /// Notes the bulk button takes. Notes without a kind or priority (older translations) are taken.
    static func eligible(_ notes: [HintNote]) -> [HintNote] {
        let s = selected
        let minP = minPriority
        return notes.filter { note in
            if let p = note.priority, p < minP { return false }
            guard let k = note.kind?.lowercased(), all.contains(where: { $0.id == k }) else { return true }
            return s.contains(k)
        }
    }
}

extension ReaderModel {
    /// Saves explanations as cards.
    ///
    /// A word or a short phrase ("entlockte", "dessen") is looked up in the dictionary first, like ⌘D:
    /// the card gets the dictionary form ("entlocken"), a short translation, article, forms; the explanation
    /// from the paragraph goes to "Пояснение", and the form met in the book stays in the example sentence.
    /// Longer constructions keep the explanation as the meaning (there is no dictionary form to find).
    func addNotesToVocabulary(_ notes: [HintNote], page: Int? = nil) {
        let d = UserDefaults.standard
        let src = d.string(forKey: Defaults.sourceLang) ?? ""
        let tgt = d.string(forKey: Defaults.targetLang) ?? ""
        let list = notes.map { note -> VocabEntry in
            let isWord = note.term.split(whereSeparator: { $0.isWhitespace }).count <= 3
            var e = VocabEntry(term: note.term, translation: isWord ? "" : note.explanation,
                               note: isWord ? note.explanation : "", book: bookName,
                               page: (page ?? currentPage) + 1, sourceLang: src, targetLang: tgt,
                               kind: note.kind, priority: note.priority)
            let ex = example(for: note.term)
            if let ex {
                e.example = ex.text
                e.exampleTranslation = ex.translation
            }
            if isWord {
                e.pending = true                     // the dictionary lookup below fills it in
                e.context = ex?.text ?? note.term
            }
            return e
        }
        Task { @MainActor in
            await VocabularyStore.shared.addMany(list)
            VocabularyStore.shared.translatePending()
        }
    }

    /// Explanations of what is shown now: the current paragraph, or every translated chunk of the page.
    var currentNotes: (notes: [HintNote], page: Int) {
        if readingMode == .blocks {
            guard currentBlock < blocks.count, case .done(let chunk)? = blockStates[currentBlock] else { return ([], currentPage) }
            return (chunk.notes, blocks[currentBlock].firstPage)
        }
        var notes: [HintNote] = []
        for state in pages[currentPage]?.states ?? [] {
            if case .done(let chunk) = state { notes += chunk.notes }
        }
        return (notes, currentPage)
    }

    /// Menu command ⇧⌘E: the chosen kinds of explanations of the current paragraph (page) into the word list.
    func addCurrentNotesToVocabulary() {
        let current = currentNotes
        let notes = NoteKinds.eligible(current.notes)
        guard !notes.isEmpty else {
            VocabularyStore.shared.show(current.notes.isEmpty ? L("words.this_paragraph_has_no_explanations")
                                                              : L("words.no_explanations_of_the_chosen"),
                                        icon: "info.circle")
            return
        }
        addNotesToVocabulary(notes, page: current.page)
    }
}


// MARK: Example sentence for flashcards

extension ReaderModel {
    /// The sentence of the current paragraph (page) that contains `phrase`, with its interlinear translation
    /// assembled from the translated units. Falls back to the plain sentence from `context`.
    func example(for phrase: String, context: String = "") -> (text: String, translation: String?)? {
        let needle = phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard needle.count >= 2 else { return nil }
        // Keys to look for, most specific first: the whole phrase, then its longest words as stems
        // ("an die Macht kommen" is found in "kam … an die Macht" by "macht").
        var keys = [needle]
        let words = needle.split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 4 }
        for w in words.sorted(by: { $0.count > $1.count }) {
            keys.append(w.count > 5 ? String(w.prefix(w.count - 2)) : w)
        }
        let maxLength = 150

        var chunks: [HintChunk] = []
        if readingMode == .blocks, currentBlock < blocks.count, case .done(let c)? = blockStates[currentBlock] {
            chunks.append(c)
        }
        for state in pages[currentPage]?.states ?? [] {
            if case .done(let c) = state { chunks.append(c) }
        }
        for chunk in chunks {
            var sentence: [HintSegment] = []
            var sentences: [[HintSegment]] = []
            for seg in chunk.segments {
                sentence.append(seg)
                let end = seg.src.trimmingCharacters(in: CharacterSet(charactersIn: " \"'»«“”’)"))
                if let last = end.last, ".!?…".contains(last) {
                    sentences.append(sentence)
                    sentence = []
                }
            }
            if !sentence.isEmpty { sentences.append(sentence) }
            for key in keys {
                for s in sentences {
                    guard let hit = s.firstIndex(where: { $0.src.lowercased().contains(key) })
                            ?? (s.map(\.src).joined(separator: " ").lowercased().contains(key) ? s.startIndex : nil)
                    else { continue }
                    // grow a window of units around the hit while it stays short
                    var lo = hit, hi = hit
                    func length() -> Int { s[lo...hi].map(\.src.count).reduce(0, +) + (hi - lo) }
                    var grew = true
                    while grew {
                        grew = false
                        if lo > s.startIndex {
                            lo -= 1
                            if length() > maxLength { lo += 1 } else { grew = true }
                        }
                        if hi < s.index(before: s.endIndex) {
                            hi += 1
                            if length() > maxLength { hi -= 1 } else { grew = true }
                        }
                    }
                    var text = s[lo...hi].map(\.src).joined(separator: " ")
                    if lo > s.startIndex { text = "… " + text }
                    if hi < s.index(before: s.endIndex) { text += " …" }
                    return (text, s[lo...hi].map(\.tr).joined(separator: " "))
                }
            }
        }
        // untranslated page: the plain sentence from the context
        let plain = context.replacingOccurrences(of: "\n", with: " ")
        var found: String?
        plain.enumerateSubstrings(in: plain.startIndex..., options: .bySentences) { sub, _, _, stop in
            if let sub, keys.contains(where: { sub.lowercased().contains($0) }) {
                found = sub.trimmingCharacters(in: .whitespaces); stop = true
            }
        }
        guard let f = found else { return nil }
        return (f.count > maxLength ? String(f.prefix(maxLength)) + " …" : f, nil)
    }
}

extension ReaderModel {
    /// All translated units of a paragraph into the word list at once (each with its sentence as the example).
    func addSegmentsToVocabulary(_ segments: [HintSegment]) {
        let d = UserDefaults.standard
        let src = d.string(forKey: Defaults.sourceLang) ?? ""
        let tgt = d.string(forKey: Defaults.targetLang) ?? ""
        let list = segments.map { seg -> VocabEntry in
            var e = VocabEntry(term: seg.src.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?«»\"„“")),
                               translation: seg.tr, book: bookName, page: currentPage + 1,
                               sourceLang: src, targetLang: tgt)
            if let ex = example(for: e.term) {
                e.example = ex.text
                e.exampleTranslation = ex.translation
            }
            return e
        }
        Task { @MainActor in await VocabularyStore.shared.addMany(list) }
    }
}

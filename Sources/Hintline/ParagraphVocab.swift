import Foundation
import HintCardsCore

/// The paragraph's word list ("vocab" from the model) → word list and flashcards.
extension ReaderModel {

    /// Lowercased text with single spaces, for checking quotes.
    static func normalized(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The model's example only if it really is a quote from the paragraph (parts around "…" are each found).
    static func isQuote(_ example: String, in text: String) -> Bool {
        let hay = normalized(text)
        let parts = example.replacingOccurrences(of: "...", with: "…").split(separator: "…")
            .map { normalized(String($0)).trimmingCharacters(in: CharacterSet(charactersIn: " .,;:!?\"'«»„“")) }
            .filter { $0.count >= 2 }
        return !parts.isEmpty && parts.allSatisfy { hay.contains($0) }
    }

    func entry(from v: HintVocab, paragraph: String) -> VocabEntry {
        let d = UserDefaults.standard
        var e = VocabEntry(term: v.lemma, translation: v.meaning, book: bookName, page: currentPage + 1,
                           sourceLang: d.string(forKey: Defaults.sourceLang) ?? "",
                           targetLang: d.string(forKey: Defaults.targetLang) ?? "",
                           kind: v.pos == "phrase" ? "idiom" : "word", priority: v.priority)
        e.pos = v.pos
        e.article = v.article
        e.plural = v.plural
        e.forms = v.forms
        e.governs = v.governs
        if let ex = v.example, Self.isQuote(ex, in: paragraph) {
            e.example = ex
            e.exampleTranslation = v.exampleTranslation
        } else if let ex = example(for: v.surface ?? v.lemma) ?? example(for: v.lemma) {
            e.example = ex.text
            e.exampleTranslation = ex.translation
        }
        return e
    }

    func addVocabToVocabulary(_ list: [HintVocab], paragraph: String) {
        let entries = list.map { entry(from: $0, paragraph: paragraph) }
        Task { @MainActor in await VocabularyStore.shared.addMany(entries) }
    }

    /// Translated chunks visible now (current paragraph and current page).
    var visibleChunks: [HintChunk] {
        var result: [HintChunk] = []
        if readingMode == .blocks, currentBlock < blocks.count, case .done(let c)? = blockStates[currentBlock] {
            result.append(c)
        }
        for state in pages[currentPage]?.states ?? [] {
            if case .done(let c) = state { result.append(c) }
        }
        return result
    }

    /// ⌘D on a word the model already listed: no extra request.
    func vocabMatch(for selection: String) -> (HintVocab, String)? {
        let sel = Self.normalized(selection)
        guard sel.count >= 2 else { return nil }
        for chunk in visibleChunks {
            let paragraph = chunk.segments.map(\.src).joined(separator: " ")
            for v in chunk.vocab ?? [] {
                let lemma = Self.normalized(v.lemma)
                let parts = (v.surface ?? "").replacingOccurrences(of: "...", with: "…").split(separator: "…")
                    .map { Self.normalized(String($0)).trimmingCharacters(in: .whitespaces) }
                if sel == lemma || parts.contains(sel) || (sel.count >= 4 && lemma.contains(sel))
                    || Self.normalized(v.headword) == sel {
                    return (v, paragraph)
                }
            }
        }
        return nil
    }

    /// Asks the model for the word list of a paragraph translated earlier and keeps it with the translation.
    func buildVocab(for text: String) {
        let d = UserDefaults.standard
        let source = Languages.byCode(d.string(forKey: Defaults.sourceLang) ?? "de")
        let target = Languages.byCode(d.string(forKey: Defaults.targetLang) ?? "ru")
        let translator = HintTranslator(config: TranslatorConfig.current())
        VocabularyStore.shared.show(L("words.building_the_paragraphs_word_list"), busy: true)
        Task { @MainActor in
            do {
                let vocab = try await translator.vocabulary(for: text, from: source, to: target)
                guard !vocab.isEmpty else {
                    VocabularyStore.shared.show(L("words.the_model_found_no_words"), icon: "info.circle")
                    return
                }
                var updated: HintChunk?
                for (i, block) in blocks.enumerated() where block.text == text {
                    if case .done(var c)? = blockStates[i] {
                        c.vocab = vocab
                        blockStates[i] = .done(c)
                        updated = c
                    }
                }
                for (p, work) in pages {
                    for (i, chunkText) in work.chunks.enumerated() where chunkText == text && i < work.states.count {
                        if case .done(var c) = work.states[i] {
                            c.vocab = vocab
                            pages[p]?.states[i] = .done(c)
                            updated = c
                        }
                    }
                }
                if let c = updated {
                    let key = HintTranslator.cacheKeys(text, source: source, target: target).current
                    await TranslationCache.shared.put(key, c)
                }
                VocabularyStore.shared.show(L("words.word_list_ready_words_pick", vocab.count), icon: "checkmark.circle.fill")
                let paragraph = updated?.segments.map(\.src).joined(separator: " ") ?? text
                VocabPicker.show(vocab: vocab, paragraph: paragraph, model: self)
            } catch {
                VocabularyStore.shared.show(L("words.word_list_not_built", error.localizedDescription),
                                            icon: "exclamationmark.triangle.fill")
            }
        }
    }
}

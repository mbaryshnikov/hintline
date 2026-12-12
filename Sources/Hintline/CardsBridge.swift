import Foundation
import AppKit
import SwiftUI
import NaturalLanguage
import HintCardsCore

/// Connects the word list with flashcards in iCloud Drive/Hintline (de.json, en.json, audio/):
/// every word added to the word list becomes a card; its word and example are voiced once (AAC).
@MainActor
enum CardsBridge {

    static let enabledKey = "cards.enabled"          // write cards at all (default on)
    static let audioKey = "cards.audio"              // voice cards (default on)
    static let folderKey = "cards.folderPath"

    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var audioEnabled: Bool { UserDefaults.standard.object(forKey: audioKey) as? Bool ?? true }

    static var folder: URL {
        if let p = UserDefaults.standard.string(forKey: folderKey), !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
        return CardStore.defaultMacFolder()
    }

    static let store: CardStore = {
        // only "Mac" goes into the shared history, not the computer's personal name
        let s = CardStore(folder: folder, deviceName: "Mac")
        // the card editor (shared with the iPhone app) gets drawing and voicing from here
        CardStore.imageGenerator = { try await GeminiImage.generate($0) }
        CardStore.dictionaryForm = { try await CardsBridge.dictionaryForm(of: $0) }
        CardStore.onCardsEdited = { cards in if CardsBridge.audioEnabled { CardsBridge.voice(cards) } }
        // back to Hintline (e.g. after studying on the iPhone): read the decks again
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { s.reload() }
        }
        return s
    }()

    // MARK: Book names

    /// Words and cards saved by older versions carry the raw file name of the book
    /// ("_Site.com_Some_Book_-_Author"). Replace it by the title the library shows.
    static func renameBook(from raw: String, to title: String) {
        guard !raw.isEmpty, !title.isEmpty, raw != title else { return }
        let words = VocabularyStore.shared
        var changed = false
        for i in words.entries.indices where words.entries[i].book == raw {
            words.entries[i].book = title
            changed = true
        }
        if changed { words.save() }
        let cards = store.decks.values.flatMap(\.cards).filter { $0.book == raw }.map { c -> Card in
            var c = c; c.book = title; return c
        }
        if !cards.isEmpty { store.upsert(cards) }
    }

    /// The same for every book in the library, once (books not opened since the update included).
    static func renameLibraryBooksOnce() {
        let flag = "bookTitles.migrated.v1"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        for item in LibraryStore.shared.items {
            renameBook(from: URL(fileURLWithPath: item.path).deletingPathExtension().lastPathComponent, to: item.title)
        }
        UserDefaults.standard.set(true, forKey: flag)
    }

    // MARK: Word list → cards

    static func card(from e: VocabEntry) -> Card {
        func clean(_ s: String?) -> String? {
            guard let v = s?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            return v
        }
        let note = clean(e.note)
        return Card(id: e.id.uuidString, lang: language(of: e), pos: clean(e.pos), term: e.term,
                    article: clean(e.article), plural: clean(e.plural), forms: clean(e.forms), governs: clean(e.governs),
                    meaning: e.translation, explanation: note, kind: e.kind, priority: e.priority,
                    example: clean(e.example), exampleTranslation: clean(e.exampleTranslation),
                    book: clean(e.book), page: e.page > 0 ? e.page : nil, created: e.date)
    }

    /// The book's language ("de"); for "auto" it is recognised from the word or the example.
    static func language(of e: VocabEntry) -> String {
        let code = e.sourceLang.lowercased()
        if !code.isEmpty, code != "auto", !code.hasPrefix("x-"), !code.hasPrefix("simple") {
            return String(code.prefix(2))
        }
        let sample = [e.example ?? "", e.term].joined(separator: " ")
        return NLLanguageRecognizer.dominantLanguage(for: sample)?.rawValue ?? "de"
    }

    static func add(_ entries: [VocabEntry]) {
        guard enabled, !entries.isEmpty else { return }
        let cards = entries.map(card(from:))
        store.upsert(cards)
        if audioEnabled { voice(cards) }
    }

    static func remove(_ ids: Set<UUID>) {
        store.remove(ids: Set(ids.map(\.uuidString)))
    }

    /// The whole word list into cards (existing cards keep their progress).
    static func exportAll() -> Int {
        // only words that have no card yet: existing cards keep their sound, picture and edits;
        // cards deleted on purpose (here or on the iPhone) are not brought back; words without a translation wait
        let entries = VocabularyStore.shared.entries.filter {
            !($0.pending ?? false) && !$0.translation.isEmpty && !store.knowsCard($0.id.uuidString)
        }
        store.upsert(entries.map(card(from:)))
        if audioEnabled { voice(entries.map(card(from:))) }
        return entries.count
    }

    // MARK: Audio (word + example), one card after another

    private static var queue: [Card] = []
    private static var working = false

    static func voice(_ cards: [Card]) {
        queue.append(contentsOf: cards)
        guard !working else { return }
        working = true
        Task { @MainActor in
            var failed = 0
            while !queue.isEmpty {
                let card = queue.removeFirst()
                do {
                    var term: Data?
                    if card.audio == nil { term = try await synthesize(card.headword, lang: card.lang) }
                    var example: Data?
                    if card.exampleAudio == nil, let ex = card.shortExample, !ex.isEmpty {
                        // the same short window the card shows, not the whole paragraph
                        example = try await synthesize(ex, lang: card.lang)
                    }
                    let termPath = term.flatMap { write($0, name: card.id + "-term") }
                    let examplePath = example.flatMap { write($0, name: card.id + "-example") }
                    if termPath != nil || examplePath != nil {
                        store.setAudio(cardID: card.id, term: termPath, example: examplePath)
                    }
                } catch {
                    failed += 1
                    if failed == 1 {
                        VocabularyStore.shared.show(L("cards.sound_for_the_card_was", card.term, error.localizedDescription),
                                                    icon: "exclamationmark.triangle.fill")
                    }
                }
            }
            working = false
        }
    }

    /// Cards without sound get it now (e.g. after moving the old word list).
    static func voiceMissing() -> Int {
        let missing = store.decks.values.flatMap(\.cards).filter {
            $0.audio == nil || ($0.exampleAudio == nil && !($0.example ?? "").isEmpty)
        }
        voice(missing)
        return missing.count
    }

    /// Cards voiced before examples were shortened: their sound reads the whole paragraph.
    static func longExampleCards() -> [Card] {
        store.decks.values.flatMap(\.cards).filter {
            $0.exampleAudio != nil && ($0.example ?? "").count > ($0.shortExample ?? "").count
        }
    }

    /// Deletes those long recordings and voices the short examples instead.
    static func revoiceLongExamples() -> Int {
        let ids = Set(longExampleCards().map(\.id))
        guard !ids.isEmpty else { return 0 }
        store.clearExampleAudio(cardIDs: ids)
        voice(store.decks.values.flatMap(\.cards).filter { ids.contains($0.id) })
        return ids.count
    }

    /// Every card, voiced again in the voice now chosen in Settings (the old recordings are deleted).
    // MARK: Dictionary form of older cards

    /// The card with its dictionary form, looked up like ⌘D (one request to the translation model).
    /// The old meaning, if it was a whole explanation, moves to "Пояснение"; the example keeps the book's form.
    static func dictionaryForm(of card: Card) async throws -> Card {
        let d = UserDefaults.standard
        let translator = HintTranslator(config: TranslatorConfig.current())
        let fresh = try await translator.lookup(card.term, context: card.example ?? card.term,
                                                from: Languages.byCode(card.lang),
                                                to: Languages.byCode(d.string(forKey: Defaults.targetLang) ?? "ru"))
        var c = card
        func clean(_ s: String?) -> String? {
            guard let v = s?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            return v
        }
        c.term = fresh.term
        c.article = clean(fresh.article)
        c.plural = clean(fresh.plural) ?? c.plural
        c.forms = clean(fresh.forms) ?? c.forms
        c.governs = clean(fresh.governs) ?? c.governs
        c.pos = clean(fresh.pos) ?? c.pos
        let oldMeaning = card.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        if (c.explanation ?? "").isEmpty, !oldMeaning.isEmpty, oldMeaning != fresh.translation {
            c.explanation = oldMeaning
        }
        c.meaning = fresh.translation
        if c.explanation == nil { c.explanation = clean(fresh.note) }
        return c
    }

    /// Cards saved from a book by older versions: the word as in the book, no grammar at all (own cards are left alone).
    static var cardsWithoutDictionaryForm: [Card] {
        store.decks.values.flatMap(\.cards).filter { c in
            c.book != nil && c.pos == nil && (c.article ?? "").isEmpty && (c.forms ?? "").isEmpty && (c.plural ?? "").isEmpty
                && c.term.split(whereSeparator: { $0.isWhitespace }).count <= 3
        }
    }

    /// Brings those cards to the dictionary form one by one; stops at the first failure (limits, no key).
    /// The word list entry with the same id gets the new word too. Returns how many were changed.
    static func fixOldCards(progress: @escaping @MainActor (Int, Int) -> Void) async -> (done: Int, error: String?) {
        let list = cardsWithoutDictionaryForm
        var done = 0
        for card in list {
            do {
                let fixed = try await dictionaryForm(of: card)
                store.saveEdited(fixed)      // a changed word loses its old sound and is voiced again
                let words = VocabularyStore.shared
                if let i = words.entries.firstIndex(where: { $0.id.uuidString == card.id }) {
                    words.entries[i].term = fixed.term
                    words.entries[i].translation = fixed.meaning
                    words.entries[i].article = fixed.article
                    words.entries[i].plural = fixed.plural
                    words.entries[i].forms = fixed.forms
                    words.entries[i].governs = fixed.governs
                    words.entries[i].pos = fixed.pos
                    if let e = fixed.explanation { words.entries[i].note = e }
                    words.save()
                }
                done += 1
                progress(done, list.count)
            } catch {
                return (done, error.localizedDescription)
            }
        }
        return (done, nil)
    }

    static func revoiceAll() -> Int {
        let all = store.decks.values.flatMap(\.cards)
        guard !all.isEmpty else { return 0 }
        store.clearAllAudio(cardIDs: Set(all.map(\.id)))
        voice(store.decks.values.flatMap(\.cards))
        return all.count
    }

    /// Audio bytes (AAC, or WAV if compression failed) in the voice chosen in Settings; nil for macOS voices.
    static func synthesize(_ text: String, lang: String) async throws -> Data? {
        // Gemini first; at its limit the built-in Kokoro; macOS voices → no file (the iPhone reads itself)
        let result = try await VoiceRouter.audio(for: text, base: lang, speed: 1.0)
        VoiceRouter.announce(result.notice)
        return result.data
    }

    /// Writes audio into <folder>/audio/ and returns the relative path.
    static func write(_ data: Data, name: String) -> String? {
        guard let dir = store.audioFolder else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = data.prefix(4) == Data("RIFF".utf8) ? "wav" : "m4a"
        let file = dir.appendingPathComponent(CardStore.safeName(name) + "." + ext)
        do {
            try data.write(to: file, options: .atomic)
            return "audio/" + file.lastPathComponent
        } catch {
            return nil
        }
    }
}

/// The flashcard window (study on the Mac), created with AppKit like the other windows.
@MainActor
enum CardsWindow {
    private static var window: NSWindow?

    static func show() {
        CardsBridge.store.reload()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: CardsRootView(store: CardsBridge.store)))
            w.title = L("common.cards")
            w.setContentSize(NSSize(width: 620, height: 640))
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameUsingName("HintlineCardsWindow")
            w.setFrameAutosaveName("HintlineCardsWindow")
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
struct OpenCardsButton: View {
    var body: some View {
        Button {
            CardsWindow.show()
        } label: {
            Label(L("common.cards"), systemImage: "rectangle.on.rectangle.angled")
        }
        .hotKey(.cards)
        .help(L("cards.review_cards", HotKeys.shared.display(.cards)))
    }
}

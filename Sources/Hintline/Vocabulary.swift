import Foundation
import HintCardsCore
import AppKit
import UniformTypeIdentifiers
import NaturalLanguage

/// One word or phrase the reader saved.
struct VocabEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var term: String
    var translation: String
    var note: String = ""
    var book: String = ""
    var page: Int = 0
    var sourceLang: String = ""
    var targetLang: String = ""
    var date = Date()
    /// Kind of a note added from the explanations (grammar, idiom, …); nil for ordinary words.
    var kind: String? = nil
    /// 3 — frequent, worth learning; 2 — useful; 1 — rare (from the explanation).
    var priority: Int? = nil
    /// Grammar for the flashcard: part of speech, German article and plural, verb forms, government.
    var pos: String? = nil
    var article: String? = nil
    var plural: String? = nil
    var forms: String? = nil
    var governs: String? = nil
    /// Sentence from the book where the word was met, and its translation.
    var example: String? = nil
    var exampleTranslation: String? = nil
    /// Saved while the model was unavailable: translated later, then it becomes a card.
    var pending: Bool? = nil
    /// The sentence the word came from (for the later translation).
    var context: String? = nil
}

/// The reader's own word list, stored in
/// ~/Library/Application Support/Hintline/vocabulary.json.
@MainActor
final class VocabularyStore: ObservableObject {
    static let shared = VocabularyStore()

    @Published var entries: [VocabEntry] = [] { didSet { revision &+= 1 } }
    /// Changes with every edit of the list (for caches built from it).
    private(set) var revision = 0
    /// Short message shown at the bottom of the reader window ("Добавлено: …").
    @Published var toast: String?

    private let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hintline", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("vocabulary.json")
    }()

    private var toastTask: Task<Void, Never>?

    /// The file exists but could not be read: nothing is written over it until the user decides.
    private(set) var loadFailed = false

    init() {
        guard let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let list = try? decoder.decode([VocabEntry].self, from: data) {
            entries = list
        } else {
            // keep the damaged file aside and never overwrite it silently
            loadFailed = true
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let copy = file.deletingLastPathComponent().appendingPathComponent("vocabulary-unreadable-\(stamp).json")
            try? FileManager.default.copyItem(at: file, to: copy)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self.show(L("words.load_failed", copy.lastPathComponent), icon: "exclamationmark.triangle.fill")
            }
        }
    }

    func save() {
        guard !loadFailed else {
            show(L("words.load_failed_not_saved"), icon: "exclamationmark.triangle.fill")
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(entries) { try? data.write(to: file, options: .atomic) }
    }

    /// Adds a word (or returns the existing one) and makes a flashcard of it.
    @discardableResult
    func add(_ entry: VocabEntry) async -> VocabEntry {
        let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
        let tr = entry.translation.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = entries.first(where: {
            $0.term.caseInsensitiveCompare(term) == .orderedSame
                && $0.translation.caseInsensitiveCompare(tr) == .orderedSame
        }) {
            show(L("words.already_in_word_list", term), icon: "info.circle")
            return existing
        }
        var e = entry
        e.term = term
        e.translation = tr
        entries.insert(e, at: 0)
        save()
        if !(e.pending ?? false) { CardsBridge.add([e]) }
        if e.pending ?? false {
            // with a translation from the page it only waits for its dictionary form
            show(tr.isEmpty ? L("words.saved_pending", term) : L("words.added_looking_up", term),
                 icon: tr.isEmpty ? "clock.badge.exclamationmark" : "text.magnifyingglass", undo: [e.id])
            return e
        }

        let message = L("words.added", term, tr)
        show(message, icon: "checkmark.circle.fill", undo: [e.id])
        return entries.first { $0.id == e.id } ?? e
    }

    /// Words saved without a translation (the model was unavailable).
    var pendingCount: Int { entries.filter { $0.pending ?? false }.count }

    private static var translatingPending = false
    private static var pendingLoopStarted = false

    /// Every 15 minutes (and shortly after launch) tries the words saved without a translation.
    func startPendingLoop() {
        guard !Self.pendingLoopStarted else { return }
        Self.pendingLoopStarted = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            while true {
                translatePending()
                try? await Task.sleep(nanoseconds: 900_000_000_000)
            }
        }
    }

    /// Translates the words saved while the model was unavailable; stops at the first failure.
    func translatePending() {
        guard !Self.translatingPending, pendingCount > 0 else { return }
        Self.translatingPending = true
        Task { @MainActor in
            defer { Self.translatingPending = false }
            let translator = HintTranslator(config: TranslatorConfig.current())
            var done = 0
            for e in entries where e.pending ?? false {
                do {
                    var fresh = try await translator.lookup(e.term, context: e.context ?? "",
                                                            from: Languages.byCode(e.sourceLang.isEmpty ? "de" : e.sourceLang),
                                                            to: Languages.byCode(e.targetLang.isEmpty ? "ru" : e.targetLang))
                    fresh.id = e.id
                    fresh.book = e.book; fresh.page = e.page; fresh.date = e.date
                    fresh.example = e.example; fresh.exampleTranslation = e.exampleTranslation
                    fresh.context = e.context
                    // an explanation from the paragraph is richer than the dictionary's one-line note
                    if !e.note.trimmingCharacters(in: .whitespaces).isEmpty { fresh.note = e.note }
                    fresh.kind = e.kind ?? fresh.kind
                    fresh.priority = e.priority ?? fresh.priority
                    fresh.pending = nil
                    if let i = entries.firstIndex(where: { $0.id == e.id }) { entries[i] = fresh }
                    save()
                    CardsBridge.add([fresh])
                    done += 1
                } catch {
                    break   // still no model: try again later
                }
            }
            if done > 0 { show(L("words.pending_translated", done), icon: "checkmark.circle.fill") }
        }
    }

    /// Words deleted last, with their places in the list: ⌘Z in the word list brings them back.
    @Published private(set) var lastDeleted: [(index: Int, entry: VocabEntry)] = []

    func delete(_ ids: Set<UUID>) {
        lastDeleted = entries.enumerated().filter { ids.contains($0.element.id) }.map { ($0.offset, $0.element) }
        entries.removeAll { ids.contains($0.id) }
        save()
        CardsBridge.remove(ids)
    }

    /// Undo the last deletion: the words return to their places; their cards come back with progress,
    /// sound and picture while the card store still can (a few seconds, as in the cards window).
    func undoDelete() {
        guard !lastDeleted.isEmpty else { return }
        for item in lastDeleted.sorted(by: { $0.index < $1.index }) where !entries.contains(where: { $0.id == item.entry.id }) {
            entries.insert(item.entry, at: min(item.index, entries.count))
        }
        lastDeleted = []
        save()
        if CardsBridge.store.canUndoRemove { CardsBridge.store.undoRemove() }
    }

    /// Icon of the toast (SF Symbol), a spinner while waiting, and the word "Отменить" can remove.
    @Published private(set) var toastIcon: String?
    @Published private(set) var toastBusy = false
    /// What "Отменить" in the toast removes (one word or a whole batch of notes).
    @Published private(set) var toastUndo: [UUID] = []

    func show(_ text: String, icon: String? = nil, busy: Bool = false, undo: [UUID] = []) {
        toast = text
        toastIcon = icon
        toastBusy = busy
        toastUndo = undo
        toastTask?.cancel()
        guard !busy else { return }      // a "waiting…" toast stays until the next message
        scheduleToastHide(seconds: undo.isEmpty ? 6 : 10)   // time to reach "Отменить"
    }

    /// The mouse is over the toast: keep it; it goes a few seconds after the mouse leaves.
    func toastHovered(_ inside: Bool) {
        guard toast != nil, !toastBusy else { return }
        if inside { toastTask?.cancel() } else { scheduleToastHide(seconds: 4) }
    }

    private func scheduleToastHide(seconds: Double) {
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.toast = nil
            self?.toastUndo = []
        }
    }

    /// "Отменить" in the toast: remove the word just added (and its card).
    func undoLastAdd() {
        let ids = Set(toastUndo)
        guard !ids.isEmpty else { return }
        delete(ids)
        let what = ids.count == 1 ? L("words.word_removed_from_the_word") : L("words.removed_from_the_word_list", ids.count)
        show(what, icon: "arrow.uturn.backward.circle")
    }

    /// Already saved (same term, any translation)?
    func contains(term: String) -> Bool {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return entries.contains { $0.term.caseInsensitiveCompare(t) == .orderedSame }
    }

    /// Adds several entries at once (the explanations of a paragraph), skipping what is already saved,
    func addMany(_ list: [VocabEntry]) async {
        var added: [VocabEntry] = []
        var skipped = 0
        for var e in list {
            e.term = e.term.trimmingCharacters(in: .whitespacesAndNewlines)
            e.translation = e.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            if e.term.isEmpty || contains(term: e.term) || added.contains(where: { $0.term.caseInsensitiveCompare(e.term) == .orderedSame }) {
                skipped += 1
                continue
            }
            added.append(e)
        }
        guard !added.isEmpty else {
            show(skipped > 0 ? L("words.all_of_this_is_already") : L("words.nothing_to_add"), icon: "info.circle")
            return
        }
        entries.insert(contentsOf: added, at: 0)
        save()
        // words still waiting for their dictionary form become cards once it is known
        CardsBridge.add(added.filter { !($0.pending ?? false) })
        var message = L("words.added_to_the_word_list", added.count)
        if skipped > 0 { message += L("words.more_were_already_there", skipped) }
        show(message, icon: "checkmark.circle.fill", undo: added.map(\.id))
    }

    // MARK: Quizlet

    /// Quizlet's import format: term, Tab, definition; one card per line.
    func quizletText(_ list: [VocabEntry]) -> String {
        func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "\t", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
        }
        return list.reversed().map { e in
            let definition = e.note.isEmpty ? e.translation : "\(e.translation) · \(e.note)"
            return clean(e.term) + "\t" + clean(definition)
        }.joined(separator: "\n")
    }

    func copyForQuizlet(_ list: [VocabEntry]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(quizletText(list), forType: .string)
        show(L("words.cards_copied_in_quizlet_create", list.count),
             icon: "doc.on.clipboard")
    }

    func saveFile(_ list: [VocabEntry]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = L("words.words_txt_filename")
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? quizletText(list).write(to: url, atomically: true, encoding: .utf8)
        show(L("words.saved", url.lastPathComponent))
    }

    /// Language of the word: the book's language; for "auto" it is recognised from the word itself.
    static func languageName(of e: VocabEntry) -> String {
        var code = e.sourceLang
        if code.isEmpty || code == "auto" {
            code = NLLanguageRecognizer.dominantLanguage(for: e.term)?.rawValue ?? ""
        }
        if let lang = Languages.all.first(where: { $0.code == code }) { return lang.name }
        let ru = Locale(identifier: "ru")
        return code.isEmpty ? L("words.other_languages") : (ru.localizedString(forLanguageCode: code)?.capitalized ?? code)
    }

}

import Foundation
import HintCardsCore
import PDFKit
import AppKit
import SwiftUI

enum ChunkState: Equatable {
    case pending
    case working
    case done(HintChunk)
    case failed(String)
}

enum PageStatus: Equatable {
    case extracting
    case ready(usedOCR: Bool)
    case noText
}

struct PageWork {
    var status: PageStatus = .extracting
    var chunks: [String] = []
    var states: [ChunkState] = []

    var doneCount: Int { states.filter { if case .done = $0 { return true } else { return false } }.count }
}

extension Notification.Name {
    /// Posted by Settings after a key was saved and the connection check succeeded.
    static let hintKeyChanged = Notification.Name("Hintline.keyChanged")
    /// object: a SettingsPage raw value — Settings switches to that page.
    static let hintOpenSettingsPage = Notification.Name("Hintline.openSettingsPage")
}

/// Holds the open document and translates the visible page (and, optionally, the next one).
@MainActor
final class ReaderModel: ObservableObject {
    @Published var document: PDFDocument?
    @Published var fileURL: URL?
    @Published var currentPage: Int = 0
    @Published var pages: [Int: PageWork] = [:]
    @Published var showImporter = false
    @Published var openError: String?
    /// Set while every model is paused by Google's limits; translation resumes by itself.
    @Published var pausedUntil: Date?
    /// "Остановить перевод": nothing is sent to any model; already translated text still shows from the cache.
    @Published private(set) var translationStopped = UserDefaults.standard.bool(forKey: "translationStopped")
    /// For the first seconds after launch in stopped mode the banner is coloured, as a reminder.
    @Published var highlightStopBanner = false
    /// Book title from the PDF's own metadata, else the file name made readable.
    @Published private(set) var bookTitle = "Hintline"
    private var resumeTask: Task<Void, Never>?
    /// The paragraph (or page) on screen is being translated right now — the reader is waiting for it.
    var isWaitingForCurrent: Bool {
        if readingMode == .blocks { return blockStates[currentBlock] == .working }
        return pages[currentPage]?.states.contains(.working) ?? false
    }

    /// No key or a wrong key: one banner above the text instead of an error in every fragment.
    @Published var keyProblem: String?
    private var keyObserver: NSObjectProtocol?

    // MARK: Paragraph ("block") reading — see BlockReading.swift
    @Published var readingMode: ReadingMode =
        ReadingMode(rawValue: UserDefaults.standard.string(forKey: "readingMode") ?? "") ?? .blocks
    @Published var blocks: [TextBlock] = []
    /// Non-nil while the book is being split into paragraphs (0…1).
    @Published var blocksProgress: Double?
    @Published var currentBlock = 0
    @Published var blockStates: [Int: ChunkState] = [:]
    /// Most pages of the PDF have no text layer (scans, pictures): reading by paragraphs skips them.
    @Published var scanNotice: (withText: Int, total: Int)?
    /// Increased when the PDF should scroll to the current block (keyboard, buttons, opening a book).
    @Published var blockScrollRequest = 0
    var pageBlockIndex: [Int: [(range: NSRange, block: Int)]] = [:]
    var blockWorker: Task<Void, Never>?
    var blockWorking: Int?
    var blockDebounce: Task<Void, Never>?
    var blockBuildTask: Task<Void, Never>?
    var blocksTarget = 0

    private var worker: Task<Void, Never>?
    private var workingPage: Int?
    private var debounce: Task<Void, Never>?

    init() {
        // Settings saved a key that works: forget the key error and translate again.
        keyObserver = NotificationCenter.default.addObserver(forName: .hintKeyChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.keyProblem != nil else { return }
                self.keyProblem = nil
                self.retryCurrentPage()
            }
        }
        if translationStopped {
            highlightStopBanner = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                self?.highlightStopBanner = false
            }
        }
        CardsBridge.renameLibraryBooksOnce()
        if let path = UserDefaults.standard.string(forKey: Defaults.lastFile),
           FileManager.default.fileExists(atPath: path) {
            open(URL(fileURLWithPath: path))
        }
    }

    // MARK: Document

    func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let doc = PDFDocument(url: url) else {
            openError = L("reader.could_not_open_the_file", url.lastPathComponent)
            return
        }
        cancelWork()
        cancelBlockWork()
        SpeechController.shared.stop()
        pages = [:]
        blocks = []
        blockStates = [:]
        document = doc
        fileURL = url
        let d = UserDefaults.standard
        d.set(url.path, forKey: Defaults.lastFile)
        bookTitle = Self.title(of: doc, url: url)
        // words and cards saved before kept the raw file name: show the same title everywhere
        CardsBridge.renameBook(from: url.deletingPathExtension().lastPathComponent, to: bookTitle)

        // Each book remembers its page and its languages (an English and a German textbook side by side).
        let library = LibraryStore.shared
        library.opened(url, pageCount: doc.pageCount, title: bookTitle)
        let item = library.item(url.path)
        let legacy = (d.dictionary(forKey: Defaults.lastPages) as? [String: Int])?[url.path] ?? 0
        let saved = item?.lastPage ?? legacy
        currentPage = min(max(saved, 0), max(doc.pageCount - 1, 0))
        if let item, !item.sourceLang.isEmpty {
            d.set(item.sourceLang, forKey: Defaults.sourceLang)
            d.set(item.targetLang, forKey: Defaults.targetLang)
        } else {
            library.update(url.path) { entry in
                entry.sourceLang = d.string(forKey: Defaults.sourceLang) ?? ""
                entry.targetLang = d.string(forKey: Defaults.targetLang) ?? ""
            }
        }
        schedule(currentPage, delay: 0)
        if readingMode == .blocks { buildBlocks() }
    }

    var pageCount: Int { document?.pageCount ?? 0 }

    /// "Название" from the PDF properties if it looks real, otherwise the file name with spaces.
    /// Soft hyphens (U+00AD) and line-break hyphens ("Sicher-\nheits") from PDF metadata out of a title.
    static func cleanTitle(_ t: String) -> String {
        t.replacingOccurrences(of: "\u{00AD}", with: "")
            .replacingOccurrences(of: "-\n", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func title(of doc: PDFDocument, url: URL) -> String {
        if let t = doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String {
            let title = cleanTitle(t)
            let junk = ["untitled", "microsoft word", "unbenannt", L("reader.untitled")]
            if title.count > 2, !junk.contains(where: { title.lowercased().hasPrefix($0) }) {
                if let author = doc.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String,
                   !author.trimmingCharacters(in: .whitespaces).isEmpty {
                    return title + " — " + author.trimmingCharacters(in: .whitespaces)
                }
                return title
            }
        }
        return url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// "Перейти к странице…" (⌥⌘G): asks for a page number and scrolls the PDF there.
    func askGoToPage() {
        guard let doc = document else { return }
        let alert = NSAlert()
        alert.messageText = L("common.go_to_page_2")
        alert.informativeText = L("reader.page_number_in_the_pdf", doc.pageCount)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        field.stringValue = String(currentPage + 1)
        alert.accessoryView = field
        alert.addButton(withTitle: L("reader.go"))
        alert.addButton(withTitle: L("common.cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn,
              let n = Int(field.stringValue.trimmingCharacters(in: .whitespaces)),
              let page = doc.page(at: min(max(n - 1, 0), doc.pageCount - 1)) else { return }
        ReaderPDFView.current?.go(to: page)
    }

    // MARK: Page changes

    func pageChanged(to index: Int) {
        guard index != currentPage else { return }
        currentPage = index
        if let url = fileURL {
            LibraryStore.shared.update(url.path) { $0.lastPage = index }
        }
        // Wait a moment: while the user scrolls quickly, pages flying past are not translated.
        schedule(index, delay: 0.5)
    }

    private func schedule(_ index: Int, delay: Double) {
        debounce?.cancel()
        debounce = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            self?.startWork(on: index, force: false)
        }
    }

    /// Languages, model or chunk size changed: keep extracted text, forget translations.
    func settingsChanged() {
        if let url = fileURL {
            let d = UserDefaults.standard
            LibraryStore.shared.update(url.path) { entry in
                entry.sourceLang = d.string(forKey: Defaults.sourceLang) ?? ""
                entry.targetLang = d.string(forKey: Defaults.targetLang) ?? ""
            }
        }
        cancelWork()
        pages = [:]
        if readingMode == .blocks {
            blockStates = [:]
            if blocksTarget != UserDefaults.standard.integer(forKey: Defaults.chunkSize) {
                buildBlocks()
            } else {
                restartCurrent(force: false)
            }
        } else {
            schedule(currentPage, delay: 0.2)
        }
    }

    /// Model or backend changed: keep everything already translated, retry only what is missing or failed.
    func modelChanged() {
        retryCurrentPage()
    }

    /// Stop or resume all requests to models.
    func setTranslationStopped(_ stopped: Bool) {
        translationStopped = stopped
        UserDefaults.standard.set(stopped, forKey: "translationStopped")
        resumeTask?.cancel()
        pausedUntil = nil
        cancelWork()
        cancelBlockWork()
        // Even when stopped, the page is shown with everything that is already in the cache.
        restartCurrent(force: false)
    }

    func retranslateCurrentPage() {
        restartCurrent(force: true)
    }

    func retryCurrentPage() {
        restartCurrent(force: false)
    }

    /// Translate (again) what the user is looking at: the current paragraph or the current page.
    func restartCurrent(force: Bool) {
        if readingMode == .blocks {
            if force, currentBlock < blocks.count { blockStates[currentBlock] = nil }
            cancelBlockWork()
            startBlockWork(currentBlock, force: force)
        } else {
            cancelWork()
            startWork(on: currentPage, force: force)
        }
    }

    func pause(until: Date) {
        pausedUntil = until
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            let seconds = max(until.timeIntervalSinceNow, 1)
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pausedUntil = nil
            self.restartCurrent(force: false)
        }
    }

    /// "Попробовать сейчас": forget the pauses and translate again.
    func resumeNow() {
        resumeTask?.cancel()
        pausedUntil = nil
        Task { @MainActor in
            await RateLimiter.shared.clearPauses()
            self.retryCurrentPage()
        }
    }

    private func cancelWork() {
        worker?.cancel()
        worker = nil
        workingPage = nil
    }

    private func startWork(on index: Int, force: Bool) {
        guard readingMode == .pages else { return }   // paragraph mode has its own queue
        if !force, workingPage == index { return }   // already busy with this page (e.g. prefetch)
        cancelWork()
        let prefetch = UserDefaults.standard.bool(forKey: Defaults.prefetchNext)
        worker = Task { [weak self] in
            guard let self else { return }
            await self.process(index, force: force)
            if prefetch, !Task.isCancelled, self.pausedUntil == nil, !self.translationStopped,
               index + 1 < self.pageCount {
                await self.process(index + 1, force: false)
            }
            if !Task.isCancelled { self.workingPage = nil }
        }
    }

    // MARK: Translation of one page

    private func process(_ index: Int, force: Bool) async {
        guard let doc = document, let page = doc.page(at: index) else { return }
        workingPage = index

        let d = UserDefaults.standard
        let source = Languages.byCode(d.string(forKey: Defaults.sourceLang) ?? "de")
        let target = Languages.byCode(d.string(forKey: Defaults.targetLang) ?? "ru")
        let chunkSize = d.integer(forKey: Defaults.chunkSize)
        let config = TranslatorConfig.current()
        let translator = HintTranslator(config: config)

        // 1. Text of the page
        if pages[index] == nil || pages[index]?.status == .extracting {
            pages[index] = PageWork()
            let (raw, usedOCR) = await TextExtractor.rawText(of: page, ocrLanguage: source.ocr)
            if Task.isCancelled { pages[index] = nil; return }
            let chunks = TextExtractor.chunks(from: raw, targetLength: chunkSize)
            pages[index] = PageWork(status: chunks.isEmpty ? .noText : .ready(usedOCR: usedOCR),
                                    chunks: chunks,
                                    states: Array(repeating: .pending, count: chunks.count))
        }
        guard let work = pages[index], !work.chunks.isEmpty else { return }

        // 2. Chunks one by one, so the first ones appear quickly
        for i in work.chunks.indices {
            if Task.isCancelled { return }
            // the page was re-split meanwhile (other fragment size): stop, the new run takes over
            guard let now = pages[index], i < now.chunks.count, now.chunks[i] == work.chunks[i] else { return }
            if !force, case .done = now.states[i] { continue }

            let text = work.chunks[i]
            // A chunk translated once (by any model) is shown from the cache from then on;
            // only "Перевести заново" (⌘R) asks a model again.
            let keys = HintTranslator.cacheKeys(text, source: source, target: target)
            let key = keys.current
            let legacyKey = (translationStopped || pausedUntil != nil) ? keys.legacy
                : TranslationCache.key("v1", config.cacheIdentity, source.code, target.code, text)
            if !force {
                if let cached = await TranslationCache.shared.get(key) {
                    setPageChunk(index, i, work.chunks[i], .done(cached))
                    continue
                }
                // Older entry: shown, but not copied under the new key, so detailed notes are still
                // requested once translation runs again.
                if let cached = await TranslationCache.shared.get(legacyKey) {
                    setPageChunk(index, i, work.chunks[i], .done(cached))
                    continue
                }
            }

            // Translation stopped by the user: show only what is cached, send nothing
            // (an explicit "Перевести заново", ⌘R, still goes through).
            if translationStopped && !force { continue }

            setPageChunk(index, i, work.chunks[i], .working)
            do {
                let chunk = try await translator.translate(text, from: source, to: target)
                await TranslationCache.shared.put(key, chunk)
                setPageChunk(index, i, work.chunks[i], .done(chunk))
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    setPageChunk(index, i, work.chunks[i], .pending)
                    return
                }
                if case .allLimited(let until)? = error as? TranslatorError {
                    // Stop here instead of hammering Google; come back when the first model is free again.
                    setPageChunk(index, i, work.chunks[i], .pending)
                    pause(until: until)
                    return
                }
                if let e = error as? TranslatorError, e.isKeyProblem {
                    // the same answer for every fragment: say it once and stop sending
                    keyProblem = e.localizedDescription
                    setPageChunk(index, i, work.chunks[i], .failed(L("reader.waiting_for_key")))
                    return
                }
                setPageChunk(index, i, work.chunks[i], .failed(Self.describe(error, config: config)))
            }
        }
        // Remember fully translated pages for the library ("переведено N").
        if let done = pages[index], done.doneCount == done.chunks.count, let url = fileURL {
            LibraryStore.shared.markTranslated(url.path, page: index)
        }
    }

    // MARK: Word list

    /// The book's name as the library shows it (metadata title or a readable file name), stored with words and cards.
    var bookName: String { fileURL == nil ? "" : bookTitle }

    /// A phrase selected in the PDF: ask the model for its dictionary form and translation, then save it.
    /// Writes a chunk state only if the page still has the same chunk there (it may have been re-split meanwhile).
    private func setPageChunk(_ index: Int, _ i: Int, _ text: String, _ state: ChunkState) {
        guard let w = pages[index], i < w.states.count, i < w.chunks.count, w.chunks[i] == text else { return }
        pages[index]?.states[i] = state
    }

    func addSelectionToVocabulary(_ phrase: String) {
        let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // the model already listed this word for the paragraph: take it, no extra request
        if let match = vocabMatch(for: text) {
            let e = entry(from: match.0, paragraph: match.1)
            Task { @MainActor in _ = await VocabularyStore.shared.add(e) }
            return
        }
        // already saved: no request at all
        if VocabularyStore.shared.isKnown(text) {
            VocabularyStore.shared.show(L("words.already_in_word_list", text), icon: "checkmark.circle")
            return
        }
        let page = currentPage
        let context = pages[page]?.chunks.first { $0.range(of: text, options: .caseInsensitive) != nil } ?? ""
        let d = UserDefaults.standard
        let source = Languages.byCode(d.string(forKey: Defaults.sourceLang) ?? "de")
        let target = Languages.byCode(d.string(forKey: Defaults.targetLang) ?? "ru")
        let translator = HintTranslator(config: TranslatorConfig.current())
        let book = bookName
        let cacheKey = LookupCache.key(text, context, source.code, target.code)
        let example = self.example(for: text, context: context)
        func finish(_ e: VocabEntry) async {
            var entry = e
            entry.id = UUID()
            entry.book = book
            entry.page = page + 1
            entry.date = Date()
            if let ex = example {
                entry.example = ex.text
                entry.exampleTranslation = ex.translation
            }
            await VocabularyStore.shared.add(entry)
        }
        // the model answered this before (e.g. the word was deleted and is added again): reuse
        if let cached = LookupCache.get(cacheKey) {
            Task { @MainActor in await finish(cached) }
            return
        }
        VocabularyStore.shared.show(L("reader.looking_up_a_translation", text), busy: true)
        Task { @MainActor in
            do {
                let entry = try await translator.lookup(text, context: context, from: source, to: target)
                LookupCache.put(cacheKey, entry)
                await finish(entry)
            } catch {
                // no model now (network, limit…): keep the word with its sentence, translate it later
                var e = VocabEntry(term: text, translation: "", note: "", book: book, page: page + 1,
                                   sourceLang: source.code, targetLang: target.code)
                e.pending = true
                e.context = context
                e.example = example?.text
                e.exampleTranslation = example?.translation
                await VocabularyStore.shared.add(e)
            }
        }
    }

    /// A unit or note that is already translated on the page: save it as is.
    func addToVocabulary(term: String, translation: String, note: String = "") {
        let d = UserDefaults.standard
        var entry = VocabEntry(term: term, translation: translation, note: note,
                               book: bookName, page: currentPage + 1,
                               sourceLang: d.string(forKey: Defaults.sourceLang) ?? "",
                               targetLang: d.string(forKey: Defaults.targetLang) ?? "")
        let ex = example(for: term)
        if let ex {
            entry.example = ex.text
            entry.exampleTranslation = ex.translation
        }
        // A word or short phrase as met in the book ("Kassettentüren", "einen schwarzen Ledermantel"):
        // look up its dictionary form first (singular with article, infinitive); the book's form stays in the example.
        let isWord = term.split(whereSeparator: { $0.isWhitespace }).count <= 3
        if isWord {
            entry.pending = true
            entry.context = ex?.text ?? term
        }
        Task { @MainActor in
            await VocabularyStore.shared.add(entry)
            if isWord { VocabularyStore.shared.translatePending() }
        }
    }

    static func describe(_ error: Error, config: TranslatorConfig) -> String {
        if let urlError = error as? URLError,
           urlError.code == .cannotConnectToHost || urlError.code == .networkConnectionLost {
            return config.backend == .ollama
                ? L("reader.no_connection_to_ollama_at", config.baseURL)
                : L("reader.no_connection_to_the_server", config.baseURL)
        }
        return error.localizedDescription
    }
}

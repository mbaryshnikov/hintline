import Foundation
import HintCardsCore
import PDFKit
import NaturalLanguage

/// How the book is read: by paragraphs of the whole text (default) or page by page (needed for scans).
enum ReadingMode: String {
    case blocks
    case pages
}

/// Paragraph mode: the book is one continuous list of paragraphs; the current one is highlighted
/// in the PDF and translated on the right. Page breaks no longer cut paragraphs in two.
extension ReaderModel {

    // MARK: Mode

    func setReadingMode(_ mode: ReadingMode) {
        guard mode != readingMode else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: "readingMode")
        readingMode = mode
        SpeechController.shared.stop()
        if mode == .blocks {
            if blocks.isEmpty { buildBlocks() } else { selectBlock(currentBlock, scroll: true) }
        } else {
            cancelBlockWork()
            restartCurrent(force: false)
        }
    }

    // MARK: Building the paragraph list

    func buildBlocks() {
        guard let doc = document else { return }
        blockBuildTask?.cancel()
        cancelBlockWork()
        blocks = []
        blockStates = [:]
        pageBlockIndex = [:]
        blocksProgress = 0
        let target = max(250, UserDefaults.standard.integer(forKey: Defaults.chunkSize))
        blocksTarget = UserDefaults.standard.integer(forKey: Defaults.chunkSize)
        let path = fileURL?.path
        let startPage = currentPage
        blockBuildTask = Task { @MainActor [weak self] in
            let list = await BlockExtractor.blocks(of: doc, target: target) { [weak self] p in
                self?.blocksProgress = p
            }
            guard let self, !Task.isCancelled, self.document === doc else { return }
            self.blocks = list
            self.blockStates = [:]          // states of the old list must not stick to the new one
            let withText = Set(list.flatMap { $0.parts.map(\.page) }).count
            let total = doc.pageCount
            self.scanNotice = (total >= 3 && !list.isEmpty && Double(withText) < Double(total) * 0.3)
                ? (withText, total) : nil
            self.blocksProgress = nil
            var index: [Int: [(range: NSRange, block: Int)]] = [:]
            for b in list {
                for part in b.parts { index[part.page, default: []].append((part.range, b.id)) }
            }
            self.pageBlockIndex = index
            guard !list.isEmpty else { return }
            // Continue where the reader stopped: the saved paragraph, else the first one on the saved page.
            let saved = path.flatMap { LibraryStore.shared.item($0)?.lastBlock }
            let start = saved.map { min(max($0, 0), list.count - 1) } ?? self.firstBlock(onPage: startPage)
            self.selectBlock(start, scroll: true)
        }
    }

    func firstBlock(onPage page: Int) -> Int {
        if let entries = pageBlockIndex[page], let first = entries.map(\.block).min() { return first }
        return blocks.firstIndex { $0.firstPage >= page } ?? 0
    }

    /// The paragraph at a character of a page (a click in the PDF, or the top of the visible area).
    func block(atPage page: Int, char: Int) -> Int? {
        guard let entries = pageBlockIndex[page], !entries.isEmpty else { return nil }
        if char >= 0, let hit = entries.first(where: { NSLocationInRange(char, $0.range) }) { return hit.block }
        if char >= 0, let after = entries.filter({ $0.range.location >= char }).min(by: { $0.range.location < $1.range.location }) {
            return after.block
        }
        return entries.map(\.block).min()
    }

    // MARK: Moving between paragraphs

    func selectBlock(_ index: Int, scroll: Bool) {
        guard !blocks.isEmpty else { return }
        let i = min(max(index, 0), blocks.count - 1)
        let changed = i != currentBlock
        currentBlock = i
        if scroll { blockScrollRequest += 1 }
        if changed { SpeechController.shared.stop() }
        if let url = fileURL {
            let page = blocks[i].firstPage
            LibraryStore.shared.update(url.path) { $0.lastBlock = i; $0.lastPage = page }
        }
        // A short pause, so stepping quickly through paragraphs does not send a request for each.
        blockDebounce?.cancel()
        blockDebounce = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            self.startBlockWork(i, force: false)
        }
    }

    func nextBlock() { selectBlock(currentBlock + 1, scroll: true) }
    func previousBlock() { selectBlock(currentBlock - 1, scroll: true) }

    /// Click in the PDF text.
    func clickedText(page: Int, char: Int) {
        guard readingMode == .blocks, let b = block(atPage: page, char: char) else { return }
        selectBlock(b, scroll: false)
    }

    /// The highlighted paragraph scrolled out of view: follow to the paragraph at the top of the view.
    func scrolledTo(page: Int, char: Int) {
        guard readingMode == .blocks, let b = block(atPage: page, char: char), b != currentBlock else { return }
        selectBlock(b, scroll: false)
    }

    // MARK: Translation queue

    func cancelBlockWork() {
        blockWorker?.cancel()
        blockWorker = nil
        blockWorking = nil
    }

    func startBlockWork(_ index: Int, force: Bool) {
        guard readingMode == .blocks, index >= 0, index < blocks.count else { return }
        if !force, blockWorking == index { return }
        cancelBlockWork()
        blockWorking = index
        let prefetch = UserDefaults.standard.bool(forKey: Defaults.prefetchNext)
        blockWorker = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.ensureBlock(index, force: force)
            // Have the next two paragraphs ready by the time the reader gets there.
            if prefetch {
                for j in (index + 1)...(index + 2) where j < self.blocks.count {
                    if Task.isCancelled || self.pausedUntil != nil || self.translationStopped || self.keyProblem != nil { break }
                    await self.ensureBlock(j, force: false)
                }
            }
            if !Task.isCancelled { self.blockWorking = nil }
        }
    }

    /// Writes a block's state only if the list still holds the same text at that place
    /// (the book may have been re-split while the request was running).
    private func setBlock(_ i: Int, _ text: String, _ state: ChunkState) {
        guard i >= 0, i < blocks.count, blocks[i].text == text else { return }
        blockStates[i] = state
    }

    func ensureBlock(_ i: Int, force: Bool) async {
        guard i >= 0, i < blocks.count else { return }
        if !force, case .done? = blockStates[i] { return }
        let text = blocks[i].text
        let d = UserDefaults.standard
        let source = Languages.byCode(d.string(forKey: Defaults.sourceLang) ?? "de")
        let target = Languages.byCode(d.string(forKey: Defaults.targetLang) ?? "ru")
        let config = TranslatorConfig.current()
        let keys = HintTranslator.cacheKeys(text, source: source, target: target)
        let key = keys.current

        if !force, let cached = await TranslationCache.shared.get(key) {
            setBlock(i, text, .done(cached))
            return
        }
        // Nothing may be sent right now: an older, shorter translation is better than none.
        if !force, translationStopped || pausedUntil != nil,
           let older = await TranslationCache.shared.get(keys.legacy) {
            setBlock(i, text, .done(older))
            return
        }
        if translationStopped && !force {
            setBlock(i, text, .pending)
            return
        }
        setBlock(i, text, .working)
        do {
            let chunk = try await HintTranslator(config: config).translate(text, from: source, to: target)
            await TranslationCache.shared.put(key, chunk)
            setBlock(i, text, .done(chunk))
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                setBlock(i, text, .pending)
                return
            }
            if case .allLimited(let until)? = error as? TranslatorError {
                setBlock(i, text, .pending)
                pause(until: until)
                return
            }
            if let e = error as? TranslatorError, e.isKeyProblem {
                keyProblem = e.localizedDescription
                setBlock(i, text, .failed(L("reader.waiting_for_key")))
                return
            }
            setBlock(i, text, .failed(Self.describe(error, config: config)))
        }
    }

    // MARK: Reading aloud

    /// Read the current paragraph aloud in the book's language (built-in macOS voices).
    func toggleSpeech() {
        let speech = SpeechController.shared
        if speech.isSpeaking { speech.stop(); return }
        guard readingMode == .blocks, currentBlock < blocks.count else { return }
        let text = blocks[currentBlock].text
        speech.speak(text, language: speechLanguage(for: text))
    }

    /// The book's language for the voice; detected from the paragraph if the source is "auto" or custom.
    func speechLanguage(for paragraph: String) -> String {
        let lang = UserDefaults.standard.string(forKey: Defaults.sourceLang) ?? "de"
        if lang == "auto" || lang.hasPrefix("x-") {
            return NLLanguageRecognizer.dominantLanguage(for: paragraph)?.rawValue ?? "de"
        }
        return lang
    }

    /// 🔊 next to an explained word or idiom: say it in the book's language (again — stop).
    func speakTerm(_ term: String, paragraph: String) {
        let speech = SpeechController.shared
        if speech.currentText == term, speech.isSpeaking { speech.stop(); return }
        speech.speak(term, language: speechLanguage(for: paragraph))
    }
}

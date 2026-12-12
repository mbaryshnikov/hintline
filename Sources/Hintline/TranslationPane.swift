import SwiftUI
import HintCardsCore
import AppKit

/// Right-hand pane: the visible page in interlinear format.
@MainActor
struct TranslationPane: View {
    @EnvironmentObject private var model: ReaderModel
    @AppStorage(Defaults.fontSize) private var fontSize = Defaults.defaultFontSize
    @AppStorage(Defaults.showOriginal) private var showOriginal = true
    @AppStorage(Defaults.showNotes) private var showNotes = true
    @AppStorage(Defaults.selfCheck) private var selfCheck = false
    @AppStorage(Defaults.markKnown) private var markKnown = true
    @AppStorage(Defaults.originalFirst) private var originalFirst = true
    @ObservedObject private var log = RequestLog.shared
    @ObservedObject private var speech = SpeechController.shared
    @AppStorage("speechRate") private var speechRate = 0.9

    /// Comfortable reading width for the text column.
    static let readingWidth: CGFloat = 680

    var body: some View {
        VStack(spacing: 0) {
            if model.readingMode == .blocks { blockHeader } else { header }
            banners
                // VoiceOver users hear the important states, not only see them
                .onChange(of: model.keyProblem) { _, text in if let text { Self.announce(text) } }
                .onChange(of: model.pausedUntil) { _, until in
                    if let until { Self.announce(L("pane.all_models_hit_their_request", Self.when(until))) }
                }
            Divider()
            ScrollView {
                Group {
                    if model.readingMode == .blocks { blockContent } else { content }
                }
                    .frame(maxWidth: Self.readingWidth, alignment: .leading)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // New page or paragraph → scroll back to top.
            .id(model.readingMode == .blocks ? -1 - model.currentBlock : model.currentPage)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .systemTranslationPopover(owner: "pane")
    }

    private var work: PageWork? { model.pages[model.currentPage] }

    // MARK: Header (one row)

    private var header: some View {
        HStack(spacing: 10) {
            if let work, !work.chunks.isEmpty {
                ProgressView(value: Double(work.doneCount), total: Double(work.chunks.count))
                    .frame(width: 120)
                    .help(L("pane.fragments_translated_of", work.doneCount, work.chunks.count))
                    .accessibilityLabel(L("pane.translated_of", work.doneCount, work.chunks.count))
                if work.doneCount < work.chunks.count, work.states.contains(.working) {
                    ProgressView().controlSize(.small)
                }
            }
            if case .ready(usedOCR: true)? = work?.status {
                Label("OCR", systemImage: "text.viewfinder")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(L("pane.the_page_has_no_text"))
            }
            Spacer()
            if model.translationStopped {
                Label(L("pane.stopped"), systemImage: "pause.fill")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    .help(HotKeys.shared.withCurrentKeys(L("pane.translation_stopped_resume_with_the")))
            }   // pausing is in the toolbar (one place for a global state)
            viewMenu
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Paragraph mode

    private var blockHeader: some View {
        HStack(spacing: 10) {
            Button { model.previousBlock() } label: { Image(systemName: "chevron.up").paneIconButton() }
                .buttonStyle(.borderless)
                .disabled(model.currentBlock == 0 || model.blocks.isEmpty)
                .help(HotKeys.shared.withCurrentKeys(L("pane.previous_paragraph")))
                .accessibilityLabel(L("common.previous_paragraph"))
            Text(model.blocks.isEmpty ? L("pane.paragraphs") : L("pane.paragraph_of", model.currentBlock + 1, model.blocks.count))
                .font(.headline)
                .monospacedDigit()
            Button { model.nextBlock() } label: { Image(systemName: "chevron.down").paneIconButton() }
                .buttonStyle(.borderless)
                .disabled(model.currentBlock + 1 >= model.blocks.count)
                .help(HotKeys.shared.withCurrentKeys(L("pane.next_paragraph")))
                .accessibilityLabel(L("common.next_paragraph"))
            Button { model.toggleSpeech() } label: {
                if speech.isLoading {
                    HStack(spacing: 4) { ProgressView().controlSize(.small); Text(speech.loadingText) }
                } else {
                    Label(speech.isSpeaking ? L("pane.stop") : L("pane.listen"),
                          systemImage: speech.isSpeaking ? "stop.circle.fill" : "speaker.wave.2.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(model.blocks.isEmpty)
            .help(HotKeys.shared.withCurrentKeys(L("pane.read_the_paragraph_aloud_in")))
            Spacer()
            if model.translationStopped {
                Label(L("pane.stopped"), systemImage: "pause.fill")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
                    .help(HotKeys.shared.withCurrentKeys(L("pane.translation_stopped_resume_with_the")))
            }   // pausing is in the toolbar
            viewMenu
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var blockContent: some View {
        if let progress = model.blocksProgress {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("pane.collecting_the_books_paragraphs")).foregroundStyle(.secondary)
                ProgressView(value: progress).frame(maxWidth: 260)
            }
        } else if model.blocks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("pane.no_text_for_reading_by"))
                Text(L("pane.if_it_is_a_scan"))
                    .foregroundStyle(.secondary)
                Button(L("common.read_by_page")) { model.setReadingMode(.pages) }
            }
        } else {
            let i = min(model.currentBlock, model.blocks.count - 1)
            if let notice = model.scanNotice {
                // a PDF made of pictures: tell the reader before they wonder where the text went
                VStack(alignment: .leading, spacing: 6) {
                    Label(L("sec.scan_title"), systemImage: "doc.viewfinder")
                        .font(.callout.weight(.semibold))
                    Text(L("sec.scan_text", notice.withText, notice.total))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button(L("common.read_by_page")) { model.setReadingMode(.pages) }
                        Button(L("sec.scan_dismiss")) { model.scanNotice = nil }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }
            VStack(alignment: .leading, spacing: 14) {
                if let heading = model.blocks[i].heading {
                    // technical books: the section this paragraph opens, as a heading (not translated with it)
                    Text(heading)
                        .font(.system(size: fontSize + 2, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                }
                ChunkView(text: model.blocks[i].text, state: model.blockStates[i] ?? .pending,
                          index: i, total: model.blocks.count,
                          fontSize: fontSize, showOriginal: showOriginal, showNotes: showNotes,
                          originalFirst: originalFirst)
                Divider().opacity(0.5)
                HStack {
                    Text(nextStatus(i + 1)).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("common.next_paragraph")) { model.nextBlock() }
                        .disabled(i + 1 >= model.blocks.count)
                }
                Text(L("pane.click_on_text_in_the"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func nextStatus(_ j: Int) -> String {
        guard j < model.blocks.count else { return L("pane.this_is_the_last_paragraph") }
        switch model.blockStates[j] {
        case .done?: return L("pane.the_next_paragraph_is_already")
        case .working?: return L("pane.the_next_paragraph_is_being")
        case .failed?: return L("pane.next_paragraph_translation_error")
        default: return L("pane.the_next_paragraph_will_be")
        }
    }

    /// Font size, original paragraph and notes in one menu.
    private var viewMenu: some View {
        Menu {
            Button(HotKeys.shared.withCurrentKeys(L("pane.larger"))) { ReadingOptions.changeFont(by: 1) }
            Button(HotKeys.shared.withCurrentKeys(L("pane.smaller"))) { ReadingOptions.changeFont(by: -1) }
            Button(HotKeys.shared.withCurrentKeys(L("pane.default_size_0"))) { UserDefaults.standard.set(Defaults.defaultFontSize, forKey: Defaults.fontSize) }
            Divider()
            Toggle(HotKeys.shared.withCurrentKeys(L("pane.show_original_paragraph_o")), isOn: $showOriginal)
            Toggle(HotKeys.shared.withCurrentKeys(L("pane.notes_n")), isOn: $showNotes)
            Toggle(L("selfcheck.menu") + "   " + HotKeys.shared.display(.selfCheck), isOn: $selfCheck)
            Toggle(L("known.menu"), isOn: $markKnown)
            Divider()
            Picker(L("pane.order"), selection: $originalFirst) {
                Text(L("pane.original_first_then_with_explanations")).tag(true)
                Text(L("pane.classic_order_with_explanations")).tag(false)
            }
            Divider()
            Picker(L("pane.reading_mode"), selection: Binding(
                get: { model.readingMode },
                set: { model.setReadingMode($0) })) {
                Text(L("pane.by_paragraph")).tag(ReadingMode.blocks)
                Text(L("pane.by_page")).tag(ReadingMode.pages)
            }
            Picker(L("pane.voice_speed"), selection: $speechRate) {
                Text(L("pane.slow")).tag(0.7)
                Text(L("pane.a_bit_slower")).tag(0.9)
                Text(L("pane.normal")).tag(1.0)
                Text(L("pane.faster")).tag(1.15)
            }
        } label: {
            Label("\(Int(fontSize)) pt", systemImage: "textformat.size")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(L("pane.font_size_original_and_notes"))
        .accessibilityLabel(L("pane.view_and_font_size"))
    }

    // MARK: Banners

    @ViewBuilder
    private var banners: some View {
        if let problem = model.keyProblem, !model.translationStopped {
            banner(icon: "key.fill", tint: .orange, text: problem) {
                OpenSettingsPageButton(title: L("pane.enter_key"), page: .model)
                Link(L("settings.get_google_key"), destination: GoogleKey.getKeyURL)
            }
        }
        if model.translationStopped {
            banner(icon: "pause.circle.fill",
                   tint: model.highlightStopBanner ? .orange : .secondary,
                   text: HotKeys.shared.withCurrentKeys(L("pane.translation_stopped_showing_what_is"))) {
                Button(L("common.resume_translation")) { model.setTranslationStopped(false) }
            }
        } else if let until = model.pausedUntil {
            if until.timeIntervalSinceNow > 3600 {
                banner(icon: "moon.zzz.fill", tint: .orange,
                       text: L("pane.all_models_have_used_up", Self.when(until))) {
                    Button(L("common.stop_translation")) { model.setTranslationStopped(true) }
                }
            } else {
                banner(icon: "hourglass", tint: .orange,
                       text: L("pane.all_models_hit_their_request", Self.when(until))) {
                    Button(L("common.try_now")) { model.resumeNow() }
                }
            }
        }
        // Waiting banners: only one, only when nothing more important is shown, and only while the
        // reader waits for what is on screen (not for the next paragraphs being prepared in the background).
        if !model.translationStopped, model.pausedUntil == nil, model.keyProblem == nil, model.isWaitingForCurrent {
            waitBanner
        }
    }

    @ViewBuilder
    private var waitBanner: some View {
        if let wait = log.waitStatus {
            banner(icon: "hourglass", tint: .blue, text: wait) { EmptyView() }
        } else if !log.active.isEmpty {
            // updated every second: which model we wait for, and how long already
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if let line = Self.activeLine(log.active, now: context.date) {
                    banner(icon: "hourglass", tint: .blue, text: line) {
                        // do not wait any longer: ask the next model in the queue now
                        if let item = Self.longestAnswerWait(log.active) {
                            Button(L("pane.skip_model")) { RequestStatus.skip(item.id) }
                                .help(L("pane.skip_model_help"))
                        }
                    }
                }
            }
        }
    }

    private func banner<Actions: View>(icon: String, tint: Color, text: String,
                                       @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).lineLimit(2)
            Spacer(minLength: 8)
            actions().controlSize(.small)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.12)))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    /// The request whose answer has been awaited longest (the one the waiting line names).
    static func longestAnswerWait(_ items: [RequestStatus.Item]) -> RequestStatus.Item? {
        guard let item = items.min(by: { $0.since < $1.since }), case .answer = item.kind else { return nil }
        return item
    }

    /// The longest wait in flight, once it is long enough to be worth a line (quick answers stay silent).
    static func activeLine(_ items: [RequestStatus.Item], now: Date) -> String? {
        guard let item = items.min(by: { $0.since < $1.since }) else { return nil }
        let waited = Int(now.timeIntervalSince(item.since))
        // "models/gemini-3.6-flash" → "gemini-3.6-flash"
        func short(_ n: String) -> String { n.hasPrefix("models/") ? String(n.dropFirst(7)) : n }
        switch item.kind {
        case .answer(let full):
            let name = short(full)
            guard waited >= 8 else { return nil }
            let limit = Int(item.until.timeIntervalSince(item.since).rounded())
            return L("pane.waiting_for_answer", name, waited, limit)
        case .limit(let full):
            let name = short(full)
            let left = max(0, Int(item.until.timeIntervalSince(now).rounded(.up)))
            return L("pane.waiting_for_rate_limit", name, left)
        }
    }

    static func announce(_ text: String) {
        NSAccessibility.post(element: NSApp.mainWindow as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// "сегодня в 09:00" / "завтра в 09:00" / "28 нояб. в 09:00".
    static func when(_ date: Date) -> String {
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let cal = Calendar.current
        if cal.isDateInToday(date) { return L("pane.today_at") + time.string(from: date) }
        if cal.isDateInTomorrow(date) { return L("pane.tomorrow_at") + time.string(from: date) }
        let day = DateFormatter()
        day.dateFormat = "d MMM"
        return day.string(from: date) + L("pane.at") + time.string(from: date)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch work?.status {
        case nil, .extracting?:
            HStack { ProgressView().controlSize(.small); Text(L("pane.reading_the_page_text")) }
                .foregroundStyle(.secondary)
        case .noText?:
            Text(L("pane.there_is_no_text_on"))
                .foregroundStyle(.secondary)
        case .ready?:
            if let work {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(work.chunks.enumerated()), id: \.offset) { index, text in
                        if index > 0 {
                            Divider().opacity(0.5).padding(.vertical, 15)
                        }
                        ChunkView(text: text, state: work.states[index],
                                  index: index, total: work.chunks.count,
                                  fontSize: fontSize, showOriginal: showOriginal, showNotes: showNotes,
                                  originalFirst: originalFirst)
                    }
                }
            }
        }
    }
}

@MainActor
struct ChunkView: View {
    @EnvironmentObject private var model: ReaderModel
    @ObservedObject private var vocab = VocabularyStore.shared
    @ObservedObject private var speech = SpeechController.shared
    let text: String
    let state: ChunkState
    let index: Int
    let total: Int
    let fontSize: Double
    let showOriginal: Bool
    let showNotes: Bool
    let originalFirst: Bool
    // fonts from Settings → Оформление (stored here so the pane redraws when they change)
    @AppStorage("font.original.family") private var originalFamily = ""
    @AppStorage("font.translation.family") private var translationFamily = ""
    @AppStorage("font.notes.family") private var notesFamily = ""
    @AppStorage("font.original.delta") private var originalDelta = 0.0
    @AppStorage("font.translation.delta") private var translationDelta = 0.0
    @AppStorage("font.notes.delta") private var notesDelta = -2.0
    @AppStorage(Defaults.selfCheck) private var selfCheck = false
    @AppStorage(Defaults.markKnown) private var markKnown = true
    @ObservedObject private var check = SelfCheck.shared

    private var lineSpacing: CGFloat { CGFloat(fontSize * 0.3) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch state {
            case .done(let chunk):
                // Your order: original → with hints → grammar. Classic: with hints → original → grammar.
                if showOriginal && originalFirst {
                    collapsibleOriginal
                }
                HStack(alignment: .top, spacing: 8) {
                    Text(adapted(chunk))
                        .lineSpacing(lineSpacing)
                        .textSelection(.enabled)
                        .accessibilityValue(selfCheck && !check.isOpen(chunkKey)
                                            ? L("selfcheck.ax_hidden", chunk.segments.count) : "")
                        .accessibilityAction(named: L("selfcheck.ax_show_all")) { check.showAll(chunkKey) }
                        .tint(.secondary)
                        .environment(\.openURL, OpenURLAction { url in
                            check.reveal(url)
                            return .handled
                        })
                        .contextMenu {
                            // right click on a selected word: straight into the word list and cards
                            Button(L("pane.ctx_add_selection")) { SelectedText.addToVocabulary(model) }
                            Button(L("translate.ctx_apple")) { SelectedText.translate() }
                            Divider()
                            Button(L("common.copy")) {
                                NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                            }
                        }
                    Spacer(minLength: 0)
                    addMenu(chunk)
                }
                if showOriginal && !originalFirst {
                    collapsibleOriginal
                }
                if selfCheck {
                    selfCheckBar(chunk)
                }
                if showNotes, !chunk.notes.isEmpty, !selfCheck || check.isOpen(chunkKey) {
                    notes(chunk.notes)
                }
            case .working:
                original.foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("pane.translating")).font(.caption).foregroundStyle(.secondary)
                }
            case .pending:
                original.foregroundStyle(.secondary)
            case .failed(let message):
                original.foregroundStyle(.secondary)
                HStack(alignment: .top) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message).font(.callout).textSelection(.enabled)
                    Spacer()
                    // with a key problem a retry changes nothing: the banner above says what to do
                    if model.keyProblem == nil {
                        Button(L("pane.retry")) { model.retryCurrentPage() }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("pane.fragment_of", index + 1, total, stateName))
        .systemTranslationPopover(owner: popoverOwner)
    }

    private var stateName: String {
        switch state {
        case .done: return L("pane.translated")
        case .working: return L("pane.being_translated")
        case .pending: return L("pane.not_translated_yet")
        case .failed: return L("pane.translation_error")
        }
    }

    /// Icon menu in the corner of the chunk: add a unit or a note to the word list, or translate with Apple.
    private func addMenu(_ chunk: HintChunk) -> some View {
        Menu {
            // one place: the word list and the cards are the same thing
            Section(L("pane.to_word_list_and_cards")) {
                if let vocab = chunk.vocab, !vocab.isEmpty {
                    Button(L("pane.paragraph_words", vocab.count)) {
                        VocabPicker.show(vocab: vocab, paragraph: chunk.segments.map(\.src).joined(separator: " "), model: model)
                    }
                } else {
                    Button(L("pane.build_the_paragraphs_word_list")) { model.buildVocab(for: text) }
                }
                let phrases = chunk.segments.filter { !$0.tr.isEmpty && $0.tr != $0.src }
                if phrases.count > 1 {
                    Button(L("pane.choose_phrases", phrases.count)) {
                        PhrasePickerWindow.show(segments: phrases, model: model)
                    }
                    Divider()
                }
                ForEach(Array(chunk.segments.enumerated()), id: \.offset) { _, seg in
                    if !seg.tr.isEmpty, seg.tr != seg.src {
                        Button(menuTitle(seg.src, seg.tr)) {
                            model.addToVocabulary(term: seg.src, translation: seg.tr)
                        }
                    }
                }
            }
            if !chunk.notes.isEmpty {
                Section(L("pane.notes_to_word_list")) {
                    if chunk.notes.count > 1 {
                        Button(L("pane.add_all_notes", NoteKinds.eligible(chunk.notes).count)) {
                            model.addNotesToVocabulary(NoteKinds.eligible(chunk.notes))
                        }
                        Divider()
                    }
                    ForEach(chunk.notes, id: \.self) { note in
                        Button(menuTitle(note.term, note.explanation)) {
                            model.addNotesToVocabulary([note])
                        }
                    }
                }
            }
            if SystemTranslation.isAvailable {
                Section(L("pane.translate_apple_translate")) {
                    Button(L("pane.whole_paragraph")) {
                        SystemTranslation.shared.show(text, owner: popoverOwner)
                    }
                    Menu(L("pane.phrase")) {
                        ForEach(Array(chunk.segments.enumerated()), id: \.offset) { _, seg in
                            Button(seg.src.count > 70 ? String(seg.src.prefix(70)) + "…" : seg.src) {
                                SystemTranslation.shared.show(seg.src, owner: popoverOwner)
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "plus.rectangle.on.rectangle")
                .foregroundStyle(.tertiary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(menuHelp(chunk))
        .accessibilityLabel(L("pane.to_word_list_and_cards"))
        .accessibilityLabel(L("pane.to_word_list_or_translate"))
    }

    private func menuHelp(_ chunk: HintChunk) -> String {
        var s = HotKeys.shared.withCurrentKeys(L("pane.to_word_list_translate_a"))
        if let m = chunk.model {
            s += L("pane.translated_by_the_model") + m + (chunk.seconds.map { String(format: L("pane.in_s"), $0) } ?? "")
        }
        return s
    }

    /// Small coloured label for the kind of a note.
    static func kindLabel(_ kind: String?) -> (text: String, color: Color)? {
        switch kind?.lowercased() {
        case "grammar"?: return (L("common.grammar"), .blue)
        case "idiom"?: return (L("common.idiom"), .purple)
        case "word"?: return (L("common.word"), .teal)
        case "colloquial"?: return (L("common.colloquial"), .orange)
        case "culture"?: return (L("common.culture"), .brown)
        case "humor"?: return (L("common.humour"), .pink)
        default: return nil
        }
    }

    /// Each chunk shows its own translation popover.
    private var popoverOwner: String { "chunk-\(text.hashValue)" }

    private func menuTitle(_ a: String, _ b: String) -> String {
        let s = "\(a) — \(b)"
        return s.count > 80 ? String(s.prefix(80)) + "…" : s
    }

    /// The unchanged paragraph, shown after the adapted one.
    /// Folded by a click (remembered for all paragraphs): the original stays in the PDF on the left;
    /// folded, one greyed line of it is left as a reminder.
    @AppStorage("pane.originalCollapsed") private var originalCollapsed = false

    private var collapsibleOriginal: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { originalCollapsed.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: originalCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(width: 10)
                    Text(L("pane.original_label")).font(.caption.weight(.medium))
                    if originalCollapsed {
                        Text(text.replacingOccurrences(of: "\n", with: " "))
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(originalCollapsed ? L("pane.original_expand") : L("pane.original_collapse"))
            .accessibilityLabel(originalCollapsed ? L("pane.original_expand") : L("pane.original_collapse"))
            if !originalCollapsed {
                original.foregroundStyle(.primary)
            }
        }
    }

    private var original: some View {
        Text(text)
            .font(PaneFont.original.font(base: fontSize))
            .lineSpacing(lineSpacing)
            .textSelection(.enabled)
            .padding(.leading, 10)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.accentColor.opacity(0.35)).frame(width: 2)
            }
    }

    /// The book's words in bold; a word that already has a card gets a small green ✓ after it.
    private func markedSource(_ text: String) -> AttributedString {
        let font = PaneFont.original.font(base: fontSize, weight: .semibold)
        guard markKnown, !vocab.entries.isEmpty else {
            var a = AttributedString(text); a.font = font; return a
        }
        let known = vocab.knownForms
        // a whole saved phrase inside this one: mark after the phrase
        // (searched in `text` itself — indices of a lower-cased copy may not fit the original)
        var marks = Set<String.Index>()
        for p in known.phrases {
            var from = text.startIndex
            while from < text.endIndex,
                  let r = text.range(of: p, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                let before = r.lowerBound == text.startIndex || !text[text.index(before: r.lowerBound)].isLetter
                let after = r.upperBound == text.endIndex || !text[r.upperBound].isLetter
                if before && after { marks.insert(r.upperBound) }   // whole words only
                from = r.upperBound
            }
        }
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { word, range, _, _ in
            if let w = word?.lowercased(), known.words.contains(w) { marks.insert(range.upperBound) }
        }
        guard !marks.isEmpty else { var a = AttributedString(text); a.font = font; return a }
        var out = AttributedString()
        var start = text.startIndex
        for m in marks.sorted() where m > start || m == start {
            var piece = AttributedString(String(text[start..<m])); piece.font = font
            out += piece
            var tick = AttributedString("\u{2713}")
            tick.font = .system(size: max(fontSize * 0.55, 8), weight: .bold)
            tick.foregroundColor = .green
            tick.baselineOffset = fontSize * 0.45
            out += tick
            start = m
        }
        var rest = AttributedString(String(text[start...])); rest.font = font
        out += rest
        return out
    }

    /// Key of this fragment for the self-check state.
    private var chunkKey: String { "\(index)|\(text.hashValue)" }

    /// Self-check: reveal / hide the whole fragment.
    private func selfCheckBar(_ chunk: HintChunk) -> some View {
        let open = check.isOpen(chunkKey)
        let shown = (0..<chunk.segments.count).filter { check.isShown(chunkKey, $0) }.count
        return HStack(spacing: 12) {
            Image(systemName: "eye.slash").foregroundStyle(.secondary)
            Text(L("selfcheck.hint", shown, chunk.segments.count)).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(open ? L("selfcheck.hide_all") : L("selfcheck.show_all")) {
                if open { check.hide(chunkKey) } else { check.showAll(chunkKey) }
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }

    /// **phrase** (translation) **phrase** (translation) …
    /// In self-check mode the translations are hidden: "(···)" is a link that opens one phrase.
    private func adapted(_ chunk: HintChunk) -> AttributedString {
        var out = AttributedString()
        for (i, segment) in chunk.segments.enumerated() {
            out += markedSource(segment.src.trimmingCharacters(in: .whitespacesAndNewlines))

            let tr = segment.tr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tr.isEmpty, tr != segment.src.trimmingCharacters(in: .whitespacesAndNewlines),
               selfCheck, !check.isShown(chunkKey, i) {
                var t = AttributedString(" (\u{00B7}\u{00B7}\u{00B7})")
                t.font = PaneFont.translation.font(base: fontSize)
                t.foregroundColor = Color.secondary
                t.link = SelfCheck.url(chunkKey, i)
                out += t
            } else if !tr.isEmpty, tr != segment.src.trimmingCharacters(in: .whitespacesAndNewlines) {
                var t = AttributedString(" (\(tr))")
                t.font = PaneFont.translation.font(base: fontSize)
                t.foregroundColor = Color.secondary
                out += t
            }
            if i < chunk.segments.count - 1 { out += AttributedString(" ") }
        }
        return out
    }

    /// "Всё в словарь (N)": the chosen kinds of explanations that are not saved yet.
    private func bulkAddButton(_ notes: [HintNote]) -> some View {
        let missing = NoteKinds.eligible(notes).filter { !vocab.contains(term: $0.term) }
        return HStack {
            Text(L("common.explanations")).font(.system(size: max(fontSize - 4, 10), weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            if missing.isEmpty {
                Label(L("pane.all_in_word_list"), systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .help(L("pane.the_chosen_kinds_of_explanations"))
            } else {
                Button {
                    model.addNotesToVocabulary(missing)
                } label: {
                    Label(L("pane.all_to_word_list", missing.count), systemImage: "plus.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L("pane.add_all_explanations_of_the")
                      + NoteKinds.all.filter { NoteKinds.isSelected($0.id) }.map(\.title).joined(separator: ", ")
                      + HotKeys.shared.withCurrentKeys(L("pane.kinds_settings_word_list_d")))
            }
        }
    }

    /// 🔊 before an explained term: hear how it sounds (useful for English spelling vs. pronunciation).
    private func speakButton(_ term: String) -> some View {
        let active = speech.currentText == term && speech.isSpeaking
        return Button {
            model.speakTerm(term, paragraph: text)
        } label: {
            if active && speech.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: active ? "stop.circle" : "speaker.wave.2")
                    .font(.system(size: max(fontSize - 4, 10)))
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
            }
        }
        .buttonStyle(.borderless)
        .help(active ? L("pane.stop_2") : L("pane.listen_to", term))
        .accessibilityLabel(active ? L("pane.stop_2") : L("pane.listen_2", term))
    }

    /// Tags at least 11 pt, black/white text on a coloured background (readable in the dark theme).
    private var tagSize: CGFloat { max(fontSize - 4, 11) }

    static var allKindTitles: [String] {
        ["grammar", "idiom", "word", "colloquial", "culture", "humor"].compactMap { kindLabel($0)?.text }
    }

    static func tagText(_ title: String, size: CGFloat) -> some View {
        Text(title)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
    }

    /// Shown once above the explanations: what ★ and ✓ mean.
    @AppStorage("notesLegendSeen") private var legendSeen = false

    private var legend: some View {
        HStack(spacing: 10) {
            Label(L("pane.legend_star"), systemImage: "star.fill").foregroundStyle(.orange)
            Label(L("pane.legend_check"), systemImage: "checkmark").foregroundStyle(.green)
            Spacer()
            Button(L("pane.legend_ok")) { legendSeen = true }
                .buttonStyle(.borderless)
        }
        .font(.caption)
        .labelStyle(.titleAndIcon)
    }

    private func notes(_ notes: [HintNote]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !legendSeen { legend }
            bulkAddButton(notes)
            ForEach(notes, id: \.self) { note in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    // the kind tag sits in a column of fixed width, so the explanations start at one edge
                    ZStack(alignment: .leading) {
                        // invisible: the longest tag sets the width of the column
                        ForEach(Self.allKindTitles, id: \.self) { Self.tagText($0, size: tagSize).hidden() }
                        if let tag = Self.kindLabel(note.kind) {
                            Self.tagText(tag.text, size: tagSize)
                                .background(Capsule().fill(tag.color.opacity(0.25)))
                        }
                    }
                    .fixedSize()
                    (Text(note.term).fontWeight(.semibold) + Text(" — " + note.explanation))
                        .font(PaneFont.notes.font(base: fontSize))
                        .foregroundStyle(note.priority == 1 ? Color.secondary : Color.primary.opacity(0.85))
                        .help(note.priority == 1 ? L("pane.rare_or_bookish_enough_to") : "")
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    // right column: ★ · 🔊 · ✓/+
                    if note.priority == 3 {
                        Image(systemName: "star.fill")
                            .font(.system(size: max(fontSize - 6, 9)))
                            .foregroundStyle(.orange)
                            .help(L("pane.frequent_worth_learning"))
                            .accessibilityLabel(L("pane.worth_learning"))
                    }
                    speakButton(note.term)
                    if vocab.contains(term: note.term) {
                        Image(systemName: "checkmark")
                            .font(.caption).foregroundStyle(.green)
                            .frame(minWidth: 24)
                            .help(L("pane.already_in_word_list"))
                            .accessibilityLabel(L("pane.already_in_word_list"))
                    } else {
                        Button {
                            model.addNotesToVocabulary([note])
                        } label: {
                            Image(systemName: "plus.circle").foregroundStyle(.secondary).paneIconButton()
                        }
                        .buttonStyle(.borderless)
                        .help(L("common.add_to_word_list", note.term))
                        .accessibilityLabel(L("pane.add_to_word_list", note.term))
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
    }
}


/// Self-check: which hidden translations the reader has opened (per fragment, for this session).
@MainActor
final class SelfCheck: ObservableObject {
    static let shared = SelfCheck()
    @Published private var shown: [String: Set<Int>] = [:]
    @Published private var open: Set<String> = []

    nonisolated static func url(_ key: String, _ index: Int) -> URL? {
        var c = URLComponents()
        c.scheme = "hintcheck"
        c.host = "phrase"
        c.queryItems = [URLQueryItem(name: "k", value: key), URLQueryItem(name: "i", value: String(index))]
        return c.url
    }

    func reveal(_ url: URL) {
        guard url.scheme == "hintcheck",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let key = items.first(where: { $0.name == "k" })?.value,
              let i = items.first(where: { $0.name == "i" })?.value.flatMap(Int.init) else { return }
        shown[key, default: []].insert(i)
    }

    func isShown(_ key: String, _ i: Int) -> Bool { open.contains(key) || shown[key]?.contains(i) == true }
    func isOpen(_ key: String) -> Bool { open.contains(key) }
    func showAll(_ key: String) { open.insert(key) }
    func hide(_ key: String) { open.remove(key); shown[key] = nil }
}


extension View {
    /// Small icon buttons of the pane: an icon of body size and a click area of at least 24×24 pt.
    func paneIconButton() -> some View {
        self.font(.system(size: 15))
            .frame(minWidth: 24, minHeight: 24)
            .contentShape(Rectangle())
    }
}

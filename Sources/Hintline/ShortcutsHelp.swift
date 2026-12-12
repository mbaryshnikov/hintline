import SwiftUI
import HintCardsCore
import AppKit

/// One place that lists every shortcut and gesture of the reader (shown in the "?" menu and the cheat-sheet window).
enum Shortcuts {
    struct Item: Hashable {
        let keys: String
        let action: String
        let hint: String
        /// Shortcuts from Settings → Быстрые клавиши (shown instead of `keys` when set).
        var ids: [HotKeyID] = []

        /// A mouse gesture or a place in the window, not a key combination: shown as text, not as a key cap.
        var isGesture: Bool { ids.isEmpty && !keys.contains(where: { "⌘⌥⌃⇧".contains($0) }) }

        @MainActor var shown: String {
            ids.isEmpty ? keys : ids.map { HotKeys.shared.display($0) }.joined(separator: "  /  ")
        }
    }

    struct Group: Hashable {
        let title: String
        let items: [Item]
    }

    static let groups: [Group] = [
        Group(title: L("common.book_and_windows"), items: [
            Item(keys: "⌘O", action: L("common.open_pdf_2"), hint: L("help.or_drag_a_file_into"), ids: [.openPDF]),
            Item(keys: "⌃⌘S", action: L("help.show_or_hide_the_library"), hint: L("help.clicking_a_book_opens_it"), ids: [.library]),
            Item(keys: "⇧⌘D", action: L("common.word_list"), hint: L("help.saved_words_export_for_quizlet"), ids: [.vocabulary]),
            Item(keys: "⌥⌘K", action: L("common.cards"), hint: L("help.word_review_with_fsrs_the"), ids: [.cards]),
            Item(keys: "⇧⌘L", action: L("common.request_log"), hint: L("help.what_was_sent_to_models"), ids: [.log]),
            Item(keys: "⌘,", action: L("common.settings"), hint: L("help.all_settings_in_one_window")),
            Item(keys: "⇧⌘/", action: L("help.this_cheat_sheet"), hint: "", ids: [.help]),
        ]),
        Group(title: L("common.translation"), items: [
            Item(keys: "⌘.", action: L("common.stop_resume_translation"), hint: L("help.when_stopped_nothing_is_sent"), ids: [.stopTranslation]),
            Item(keys: "⌘R", action: L("common.translate_page_again"), hint: L("help.without_cache_works_even_when"), ids: [.retranslate]),
            Item(keys: L("help.lists_in_the_toolbar"), action: L("help.from_which_language_into_which"), hint: L("help.same_language_simpler_a2_b1")),
        ]),
        Group(title: L("common.words"), items: [
            Item(keys: "⌘D", action: L("common.add_selection_to_word_list"), hint: L("help.select_a_word_in_the"), ids: [.addSelection]),
            Item(keys: "⇧⌘E", action: L("help.paragraph_explanations_word_list_and"), hint: L("help.idioms_grammar_etc_of_the"), ids: [.addParagraphNotes]),
            Item(keys: "⌃⌘T", action: L("common.translate_selection_apple_translate"), hint: L("help.free_no_key_does_not"), ids: [.appleTranslate]),
            Item(keys: L("help.right_click_in_the_pdf"), action: L("help.add_to_word_list_translate"), hint: L("help.select_a_word_or_phrase")),
            Item(keys: L("help.menu_under_a_fragment"), action: L("help.to_word_list_translate"), hint: L("help.the_fragments_ready_phrases_and")),
        ]),
        Group(title: L("common.reading"), items: [
            Item(keys: "⌥↓  /  ⌥↑", action: L("help.next_previous_paragraph"), hint: L("help.the_paragraph_is_highlighted_in"), ids: [.nextBlock, .previousBlock]),
            Item(keys: L("help.click_on_the_text"), action: L("help.choose_a_paragraph_in_the"), hint: L("help.while_scrolling_the_highlight_follows")),
            Item(keys: "⌥⌘P", action: L("common.read_paragraph_aloud_stop"), hint: L("help.a_voice_in_the_books"), ids: [.speak]),
            Item(keys: L("help.pt_menu"), action: L("help.mode_by_paragraph_by_page"), hint: L("help.by_page_is_needed_for")),
            Item(keys: "⌘+  /  ⌘−  /  ⌘0", action: L("help.translation_font_larger_smaller_default"), hint: L("help.also_the_pt_menu_in"), ids: [.fontBigger, .fontSmaller, .fontReset]),
            Item(keys: "⌥⌘G", action: L("common.go_to_page"), hint: L("help.page_number_in_the_pdf"), ids: [.goToPage]),
            Item(keys: "⌥⌘O", action: L("common.show_original_paragraph"), hint: L("help.order_original_first_or_as"), ids: [.showOriginal]),
            Item(keys: "⌥⌘N", action: L("help.show_grammar_notes"), hint: "", ids: [.showNotes]),
            Item(keys: "⌥⌘B", action: L("selfcheck.menu"), hint: L("selfcheck.help_hint"), ids: [.selfCheck]),
            Item(keys: L("help.arrows_space"), action: L("help.scroll_the_pdf"), hint: L("help.the_translation_appears_for_the")),
        ]),
    ]
}

/// Actions behind the shortcuts that change reading options (stored like the toggles in the pane).
enum ReadingOptions {
    static func changeFont(by delta: Double) {
        let d = UserDefaults.standard
        let size = d.double(forKey: Defaults.fontSize)
        d.set(min(max(size + delta, 11), 26), forKey: Defaults.fontSize)
    }

    static func toggle(_ key: String) {
        let d = UserDefaults.standard
        d.set(!d.bool(forKey: key), forKey: key)
    }
}

/// "?" button next to Settings: shortcuts at a glance, each item also runs its command.
@MainActor
struct HelpMenuButton: View {
    @EnvironmentObject private var model: ReaderModel
    @ObservedObject private var keys = HotKeys.shared

    var body: some View {
        Menu {
            Section(L("common.book_and_windows")) {
                Button(L("help.open_pdf", HotKeys.shared.display(.openPDF))) { model.showImporter = true }
                Button(L("help.library", HotKeys.shared.display(.library))) { LibraryLayout.toggle() }
                Button(L("help.word_list", HotKeys.shared.display(.vocabulary))) { VocabularyWindow.show() }
                Button(L("help.request_log", HotKeys.shared.display(.log))) { LogWindow.show() }
            }
            Section(L("common.translation")) {
                Button(model.translationStopped ? L("help.resume_translation", HotKeys.shared.display(.stopTranslation)) : L("help.stop_translation", HotKeys.shared.display(.stopTranslation))) {
                    model.setTranslationStopped(!model.translationStopped)
                }
                Button(L("help.translate_page_again", HotKeys.shared.display(.retranslate))) { model.retranslateCurrentPage() }
                    .disabled(model.document == nil)
            }
            Section(L("help.words_select_in_the_pdf")) {
                Button(L("help.add_to_word_list", HotKeys.shared.display(.addSelection))) { SelectedText.addToVocabulary(model) }
                Button(L("help.paragraph_explanations_word_list", HotKeys.shared.display(.addParagraphNotes))) { model.addCurrentNotesToVocabulary() }
                Button(L("help.translate_apple_translate", HotKeys.shared.display(.appleTranslate))) { SelectedText.translate() }
            }
            Section(L("common.reading")) {
                Button(L("help.larger_font", HotKeys.shared.display(.fontBigger))) { ReadingOptions.changeFont(by: 1) }
                Button(L("help.smaller_font", HotKeys.shared.display(.fontSmaller))) { ReadingOptions.changeFont(by: -1) }
                Button(L("help.original_paragraph", HotKeys.shared.display(.showOriginal))) { ReadingOptions.toggle(Defaults.showOriginal) }
                Button(L("common.order_original_first_as_in")) { ReadingOptions.toggle(Defaults.originalFirst) }
                Button(L("help.notes", HotKeys.shared.display(.showNotes))) { ReadingOptions.toggle(Defaults.showNotes) }
            }
            Divider()
            Button(L("start.menu")) { GettingStarted.show() }
            Button(L("help.all_keyboard_shortcuts_and_tips", HotKeys.shared.display(.help))) { ShortcutsWindow.show() }
        } label: {
            Label(L("help.tips"), systemImage: "questionmark.circle")
        }
        .help(L("help.keyboard_shortcuts_and_tips", HotKeys.shared.display(.help)))
    }
}

/// Cheat-sheet window with every shortcut and a short explanation.
@MainActor
struct ShortcutsView: View {
    @ObservedObject private var keys = HotKeys.shared
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(L("common.keyboard_shortcuts_and_tips")).font(.title2.bold())
                ForEach(Shortcuts.groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.title).font(.headline)
                        ForEach(group.items, id: \.self) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                SwiftUI.Group {
                                    if item.isGesture {
                                        // gestures and places: plain text with a mouse icon, no key cap
                                        Label(item.shown, systemImage: "computermouse")
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text(item.shown)
                                            .font(.system(.body, design: .monospaced).weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)))
                                    }
                                }
                                .frame(width: 170, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.action)
                                    if !item.hint.isEmpty {
                                        Text(item.hint).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 560, minHeight: 480)
    }
}

@MainActor
enum ShortcutsWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ShortcutsView()))
            w.title = L("help.app_cheat_sheet")
            w.setContentSize(NSSize(width: 620, height: 640))
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameUsingName("HintlineShortcutsWindow")
            w.setFrameAutosaveName("HintlineShortcutsWindow")
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Text the user selected: in the translation pane (a selectable SwiftUI text is an NSTextView
/// underneath) or in the PDF. Used by ⌘D and ⌥⌘T so both work in either pane.
@MainActor
enum SelectedText {
    enum Source { case pane, pdf }

    static func current() -> (text: String, source: Source)? {
        let responder = NSApp.keyWindow?.firstResponder
        if let tv = responder as? NSTextView {
            let ns = tv.string as NSString
            let parts = tv.selectedRanges.map { ns.substring(with: $0.rangeValue) }
            let text = clean(parts.joined(separator: " "))
            if !text.isEmpty { return (text, .pane) }
        }
        // the PDF has the keyboard focus: its selection
        if let pdf = ReaderPDFView.current, responder === pdf, let t = pdf.selectedText { return (t, .pdf) }
        // selectable SwiftUI text in the translation pane is not an NSTextView:
        // ask it to copy, read the clipboard and put the old clipboard back
        if let t = copiedSelection().map(clean), !t.isEmpty { return (t, .pane) }
        if let t = ReaderPDFView.current?.selectedText { return (t, .pdf) }
        return nil
    }

    /// Text the focused view copies with ⌘C, without leaving it on the clipboard.
    private static func copiedSelection() -> String? {
        let pb = NSPasteboard.general
        let saved: [[NSPasteboard.PasteboardType: Data]] = (pb.pasteboardItems ?? []).map { item in
            var d: [NSPasteboard.PasteboardType: Data] = [:]
            for t in item.types { if let v = item.data(forType: t) { d[t] = v } }
            return d
        }
        // a password (or other secret) is on the clipboard: do not touch it — its manager must be able to clear it
        if pb.types?.contains(PasteboardMarks.concealed) == true { return nil }
        let before = pb.changeCount
        guard NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil), pb.changeCount != before else { return nil }
        let text = pb.string(forType: .string)
        pb.clearContents()
        let items = saved.map { d -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (t, v) in d { item.setData(v, forType: t) }
            // clipboard history tools: this is the same content coming back, not a new copy
            item.setData(Data(), forType: PasteboardMarks.transient)
            item.setData(Data(), forType: PasteboardMarks.autoGenerated)
            return item
        }
        if !items.isEmpty { pb.writeObjects(items) }
        return text
    }

    /// "Hund✓ (собака) lief" → "Hund lief": the translation in brackets, ticks and "(···)" are not part of the word.
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\\([^()]*\\)", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\u{2713}", with: "")
        // a selection that starts or ends inside brackets
        if let open = t.firstIndex(of: "(") { t = String(t[..<open]) }
        if let close = t.lastIndex(of: ")") { t = String(t[t.index(after: close)...]) }
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:!?«»\"„“")))
    }

    static func addToVocabulary(_ model: ReaderModel) {
        guard let sel = current() else {
            VocabularyStore.shared.show(L("help.select_a_word_in_the_2"), icon: "info.circle")
            return
        }
        model.addSelectionToVocabulary(sel.text)
    }

    static func translate() {
        guard let sel = current() else {
            VocabularyStore.shared.show(L("help.select_a_word_in_the_2"), icon: "info.circle")
            return
        }
        switch sel.source {
        case .pdf: ReaderPDFView.current?.translateSelection()
        case .pane: SystemTranslation.shared.show(sel.text, owner: "pane")
        }
    }
}
